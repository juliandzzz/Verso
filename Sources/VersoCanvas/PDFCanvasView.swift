import AppKit
import PDFKit
import QuartzCore
import VersoEngine
import SkimNotes

public enum PresentationTransitionStyle: String, Sendable { case none, fade, push }

@MainActor
public final class PDFCanvasView: NSView {
    public enum CanvasMode: Sendable { case primary, splitSecondary, snapshot, presentation }

    public let mode: CanvasMode
    public let overlayProvider = PageOverlayProvider()
    public var document: PDFDocument? {
        get { pdfView.document }
        set { setDocument(newValue) }
    }
    public var currentPage: PDFPage? { pdfView.currentPage }
    public var visiblePages: [PDFPage] { pdfView.visiblePages }
    public var displayMode: PDFDisplayMode {
        get { pdfView.displayMode }
        set {
            guard pdfView.displayMode != newValue else { return }
            resizeReader {
                pdfView.displayMode = newValue
                updateReaderTop()
            }
        }
    }
    public var displayBox: PDFDisplayBox {
        get { pdfView.displayBox }
        set { if pdfView.displayBox != newValue { pdfView.displayBox = newValue } }
    }
    public var displaysAsBook: Bool {
        get { pdfView.displaysAsBook }
        set { if pdfView.displaysAsBook != newValue { resizeReader { pdfView.displaysAsBook = newValue } } }
    }
    public var backgroundColor: NSColor {
        get { pdfView.backgroundColor }
        set { pdfView.backgroundColor = newValue }
    }
    public private(set) var zoomMode: ReadingZoomMode = .automatic {
        didSet { if zoomMode != oldValue { updateReaderTop() } }
    }
    public var autoScales: Bool {
        get { pdfView.autoScales }
        set { setZoomMode(newValue ? .automatic : .manual) }
    }
    public var scaleFactor: CGFloat {
        get { pdfView.scaleFactor }
        set { setZoomMode(.manual, scale: newValue) }
    }
    public var minScaleFactor: CGFloat {
        get { pdfView.minScaleFactor }
        set { pdfView.minScaleFactor = newValue }
    }
    public var maxScaleFactor: CGFloat {
        get { pdfView.maxScaleFactor }
        set { pdfView.maxScaleFactor = newValue }
    }
    public var activeTool: CanvasTool = .textSelect {
        didSet { overlayProvider.allowsResize = isEditable && activeTool == .textSelect }
    }
    public var activeColor: NSColor = .systemYellow
    public var activeLineWidth: CGFloat = 2
    public var onPageChanged: ((Int) -> Void)?
    public var onScaleChanged: ((CGFloat, ReadingZoomMode) -> Void)?
    public var onSelectionQuickActions: ((PDFSelection?, CGRect?) -> Void)?
    public var onAnnotationsChanged: (() -> Void)?
    public var onAnnotationSelected: ((PDFAnnotation?) -> Void)?
    public var onInverseSyncRequested: ((Int, CGPoint, String?) -> Void)?
    public var undoManagerProvider: (() -> UndoManager?)?
    public var onSnapshotRequested: ((Int, CGRect) -> Void)?
    public var onUserInteraction: (() -> Void)?
    public var onLiveScrollChanged: ((Bool) -> Void)?

    private let pdfView = NativePDFView(frame: .zero)
    private lazy var fullHeightTop = pdfView.topAnchor.constraint(equalTo: topAnchor)
    private lazy var readingAreaTop = pdfView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor)

    private var toneOverlay: PaperToneOverlayView?
    private weak var observedScrollView: NSScrollView?
    private weak var session: DocumentSession?
    private var lastJumpNonce: Int?
    private var paperTone: PaperTone = .original
    private var updatingViewport = false
    private var reportedPageIndex: Int?
    private var reportedScale: CGFloat = 0
    private var reportedZoomMode: ReadingZoomMode = .automatic
    private var gesture: CanvasGesture?
    private var readingPosition: ReadingPosition?
    private var readingInverted = false
    private weak var annotationUndoManager: UndoManager?
    private var isLiveScrolling = false
    private var searchSelections: [PDFSelection] = []
    private weak var searchSelectionInView: PDFSelection?
    private var lastSearchHits: [SearchHitItem] = []

    public init(mode: CanvasMode = .primary) {
        self.mode = mode
        super.init(frame: .zero)
        wantsLayer = true
        pdfView.canvas = self
        pdfView.disableAutomaticDocumentAnalysis()
        pdfView.displayBox = .cropBox
        pdfView.interpolationQuality = .high
        pdfView.minScaleFactor = 0.15
        pdfView.maxScaleFactor = 8.0
        pdfView.displaysPageBreaks = false
        pdfView.pageShadowsEnabled = false
        pdfView.displayMode = isEditable ? .singlePageContinuous : .singlePage
        pdfView.backgroundColor = PaperToneShader.canvasBackgroundColor(for: .original, presentation: mode == .presentation)
        pdfView.autoScales = true
        pdfView.enableDataDetectors = false
        pdfView.pageOverlayViewProvider = overlayProvider
        overlayProvider.allowsResize = isEditable
        overlayProvider.onAnnotationSelected = { [weak self] in self?.onAnnotationSelected?($0) }
        overlayProvider.onAnnotationResizeCommitted = { [weak self] annotation, from, to in
            self?.commitBoundsEdit(.resize, annotation: annotation, from: from, to: to)
        }
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pdfView)
        NSLayoutConstraint.activate([
            fullHeightTop,
            pdfView.bottomAnchor.constraint(equalTo: bottomAnchor),
            pdfView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(pdfPageChanged), name: .PDFViewPageChanged, object: pdfView)
        nc.addObserver(self, selector: #selector(pdfScaleChanged), name: .PDFViewScaleChanged, object: pdfView)
        nc.addObserver(self, selector: #selector(pdfSelectionChanged), name: .PDFViewSelectionChanged, object: pdfView)
        attachScrollViewObservers()
    }

    public required init?(coder: NSCoder) { nil }

    // PDFKit fits paged content to its entire frame, including any area under the toolbar.
    // Continuous reading keeps the full-height scrolling surface.
    private func updateReaderTop() {
        let paged = displayMode == .singlePage || displayMode == .twoUp
        let inset = isEditable && paged && (zoomMode == .automatic || zoomMode == .page)
        guard readingAreaTop.isActive != inset else { return }
        (inset ? fullHeightTop : readingAreaTop).isActive = false
        (inset ? readingAreaTop : fullHeightTop).isActive = true
    }

    public override func layout() {
        super.layout()
        attachScrollViewObservers()
        if mode == .primary, let scrollView = observedScrollView {
            let top = pdfView.safeAreaInsets.top
            if scrollView.scrollerInsets.top != top {
                scrollView.scrollerInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
            }
        }
        if let toneOverlay, toneOverlay.frame != bounds { toneOverlay.frame = bounds }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, isLiveScrolling { didEndLiveScroll() }
        super.viewWillMove(toWindow: newWindow)
    }

    public func setDocument(_ document: PDFDocument?, sourceURL: URL? = nil, sourceData: Data? = nil) {
        annotationUndoManager?.removeAllActions(withTarget: self)
        annotationUndoManager = nil
        pdfView.layer?.removeAnimation(forKey: "presentation-page")
        gesture = nil
        overlayProvider.clearAll()
        readingPosition = nil
        searchSelectionInView = nil
        searchSelections = []
        lastSearchHits = []
        pdfView.highlightedSelections = nil
        pdfView.clearSelection()
        reportedPageIndex = nil
        let previous = updatingViewport
        updatingViewport = true
        pdfView.document = document
        updatingViewport = previous
        attachScrollViewObservers()
        if let session { applyReadingBar(from: session) }
        publishViewport()
    }

    public func setZoomMode(_ mode: ReadingZoomMode, scale: CGFloat? = nil) {
        let previous = updatingViewport
        updatingViewport = true
        zoomMode = mode
        if pdfView.autoScales != (mode == .automatic) { pdfView.autoScales = mode == .automatic }
        switch mode {
        case .automatic: break
        case .manual:
            if let scale { applyScale(scale) }
        case .width, .page: refit()
        }
        updatingViewport = previous
        publishViewport()
    }

    private func applyScale(_ scale: CGFloat) {
        let target = min(max(minScaleFactor, scale), maxScaleFactor)
        if abs(scaleFactor - target) > 0.0001 { pdfView.scaleFactor = target }
    }

    private func refit() {
        guard zoomMode == .width || zoomMode == .page,
              let target = fittingScale(widthOnly: zoomMode == .width) else { return }
        applyScale(target)
    }

    private struct ReadingAnchor {
        let page: PDFPage
        let point: CGPoint
        let offset: CGPoint
    }

    private func readingAnchor() -> ReadingAnchor? {
        let area = pdfView.safeAreaRect
        guard !area.isEmpty else { return nil }
        let target = CGPoint(x: area.midX, y: area.maxY - area.height / 3)
        func anchor(_ page: PDFPage, _ point: CGPoint) -> ReadingAnchor {
            let position = pdfView.convert(point, from: page)
            return ReadingAnchor(page: page, point: point,
                                 offset: CGPoint(x: position.x - area.midX, y: area.maxY - position.y))
        }
        func visible(_ page: PDFPage, _ rect: CGRect) -> ReadingAnchor? {
            let intersection = pdfView.convert(rect, from: page).intersection(area)
            guard !intersection.isEmpty else { return nil }
            let middle = CGPoint(x: intersection.midX, y: intersection.midY)
            return anchor(page, pdfView.convert(middle, to: page))
        }
        if let note = overlayProvider.selectedAnnotation, let page = note.page,
           let selected = visible(page, note.bounds) { return selected }
        if let selection = pdfView.currentSelection {
            for page in visiblePages where selection.pages.contains(page) {
                if let selected = visible(page, selection.bounds(for: page)) { return selected }
            }
        }
        if let bar = readingPosition, let page = document?.page(at: bar.pageIndex),
           let line = visible(page, bar.line) { return line }
        guard let page = pdfView.page(for: target, nearest: true) else { return nil }
        return anchor(page, pdfView.convert(target, to: page))
    }

    private func restoreReadingAnchor(_ anchor: ReadingAnchor) {
        guard let scroll = observedScrollView else { return }
        let clip = scroll.contentView
        let area = pdfView.safeAreaRect
        let desired = CGPoint(x: area.midX + anchor.offset.x, y: area.maxY - anchor.offset.y)
        let actual = pdfView.convert(anchor.point, from: anchor.page)
        let from = clip.convert(actual, from: pdfView)
        let to = clip.convert(desired, from: pdfView)
        let proposed = clip.bounds.offsetBy(dx: from.x - to.x, dy: from.y - to.y)
        let origin = clip.constrainBoundsRect(proposed).origin
        guard origin != clip.bounds.origin else { return }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    fileprivate func resizeReader(_ resize: () -> Void) {
        guard isEditable, !updatingViewport, document != nil else { resize(); return }
        preserveReadingAnchor(during: resize)
        publishViewport()
    }

    private func preserveReadingAnchor(during resize: () -> Void = {}) {
        let anchor = readingAnchor()
        updatingViewport = true
        resize()
        refit()
        if let anchor { restoreReadingAnchor(anchor) }
        updatingViewport = false
    }

    public func fittingScale(widthOnly: Bool) -> CGFloat? {
        guard let page = currentPage, let document else { return nil }
        let viewport = safeAreaRect.intersection(pdfView.frame)
        var spread = pdfView.convert(pageBounds(on: page), from: page)
        if displayMode == .twoUp || displayMode == .twoUpContinuous {
            let index = document.index(for: page)
            let firstInPair = index % 2 == (displaysAsBook ? 1 : 0)
            let neighbor = index + (firstInPair ? 1 : -1)
            if (0..<document.pageCount).contains(neighbor), let other = document.page(at: neighbor) {
                spread = spread.union(pdfView.convert(pageBounds(on: other), from: other))
            }
        }
        guard !spread.isEmpty, !viewport.isEmpty else { return nil }
        let widthRatio = viewport.width / spread.width
        return scaleFactor * (widthOnly ? widthRatio : min(widthRatio, viewport.height / spread.height))
    }

    public func apply(session: DocumentSession) {
        let previous = updatingViewport
        updatingViewport = true
        defer {
            updatingViewport = previous
            publishViewport()
        }
        activeTool = session.activeTool
        activeColor = session.activeColor
        activeLineWidth = session.activeLineWidth
        applyPaperTone(session.paperTone)
        if isEditable {
            displayMode = session.layoutMode.pdfDisplayMode
            displaysAsBook = session.displaysAsBook
        }
        guard mode == .primary else { return }
        updateSearchHits(session.searchHits)
        if self.session !== session {
            self.session = session
            lastJumpNonce = nil
            if session.pendingPageJump == nil, currentPageIndex != session.currentPageIndex {
                jumpToPage(session.currentPageIndex, animated: false)
            }
        }
        setZoomMode(session.zoomMode, scale: session.scaleFactor)
        if let jump = session.pendingPageJump, jump.nonce != lastJumpNonce, document?.page(at: jump.pageIndex) != nil {
            lastJumpNonce = jump.nonce
            jumpToPage(jump.pageIndex, animated: false)
        }
        applyReadingBar(from: session)
    }

    public func applyPaperTone(_ tone: PaperTone) {
        guard paperTone != tone else { return }
        paperTone = tone
        overlayProvider.usesInvertedPaper = tone == .darkInvert || tone == .darkSepia
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = PaperToneShader.canvasBackgroundColor(for: tone, presentation: mode == .presentation)
        toneOverlay?.removeFromSuperview()
        toneOverlay = nil
        if tone != .original {
            let overlay = PaperToneOverlayView(frame: bounds, tone: tone)
            overlay.autoresizingMask = [.width, .height]
            addSubview(overlay)
            overlay.needsDisplay = true
            overlay.layer?.setNeedsDisplay()
            toneOverlay = overlay
        }
        needsDisplay = true
        layer?.setNeedsDisplay()
        updateScrollerContrast()
        CATransaction.commit()
        CATransaction.flush()
    }

    @discardableResult
    public func createMarkup(_ kind: CanvasTool, color: NSColor, from selection: PDFSelection?) -> PDFAnnotation? {
        guard isEditable, let subtype = kind.textMarkupSubtype, let selection, let document else { return nil }
        let lines = selection.selectionsByLine()
        var entries: [PageAnnotation] = []
        for page in selection.pages where page.document === document {
            let rects = lines.filter { $0.pages.contains(page) }.map { $0.bounds(for: page) }.filter { !$0.isEmpty }
            let bounds = rects.reduce(CGRect.null) { $0.union($1) }
            guard !bounds.isEmpty else { continue }
            let annotation = makeAnnotation(subtype, bounds: bounds, color: color)
            annotation.quadrilateralPoints = rects.flatMap { markupQuad(for: $0, in: bounds) }
            entries.append((annotation, page))
        }
        guard !entries.isEmpty else { return nil }
        changeAnnotationPresence(entries, present: true, edit: .add, manager: undoManagerProvider?())
        for (annotation, page) in entries { overlayProvider.showMarkupReveal(for: annotation, on: page) }
        pdfView.clearSelection()
        onSelectionQuickActions?(nil, nil)
        return entries.first?.annotation
    }

    public func deleteAnnotation(_ annotation: PDFAnnotation) {
        guard isEditable, let page = annotation.page else { return }
        changeAnnotationPresence([(annotation, page)], present: false, edit: .delete, manager: undoManagerProvider?())
    }

    public func restoreAnnotation(_ annotation: PDFAnnotation, on page: PDFPage) {
        guard isEditable else { return }
        updateAnnotationPresence([(annotation, page)], present: true)
    }

    public func annotationsChanged(on page: PDFPage) {
        overlayProvider.refreshSelection(on: page)
        pdfView.needsDisplay = true
    }

    public func jumpToPage(_ index: Int, animated: Bool) {
        guard let document, document.pageCount > 0 else { return }
        let clamped = min(max(index, 0), document.pageCount - 1)
        guard let page = document.page(at: clamped) else { return }
        pdfView.go(to: page)
        publishViewport()
    }

    public func goToPresentationPage(_ index: Int, transition style: PresentationTransitionStyle) {
        guard let document, document.pageCount > 0 else { return }
        let target = min(max(index, 0), document.pageCount - 1)
        let current = currentPageIndex
        if style != .none, target != current {
            let transition = CATransition()
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || SKMotion.reduceMotion
            if style == .push && !reduceMotion {
                transition.type = .push
                transition.subtype = target > current ? .fromRight : .fromLeft
                transition.duration = 0.26
            } else {
                transition.type = .fade
                transition.duration = reduceMotion ? 0.10 : 0.22
            }
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pdfView.layer?.add(transition, forKey: "presentation-page")
        } else {
            pdfView.layer?.removeAnimation(forKey: "presentation-page")
        }
        jumpToPage(target, animated: false)
    }

    public func jumpToSyncLocation(pageIndex: Int, point: CGPoint) {
        guard let page = document?.page(at: pageIndex) else { return }
        pdfView.go(to: CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24), on: page)
        overlayProvider.showSyncPulse(at: point, on: page)
    }

    public func go(to rect: CGRect, on page: PDFPage) {
        pdfView.go(to: rect, on: page)
    }

    public func clearSearchHighlights() {
        if let searchSelectionInView, pdfView.currentSelection === searchSelectionInView { pdfView.clearSelection() }
        searchSelectionInView = nil
        updateSearchHits([])
    }

    public func highlightSearchHit(_ hit: SearchHitItem) {
        guard let page = document?.page(at: hit.pageIndex), let selection = searchSelection(hit, on: page) else { return }
        if let session { updateSearchHits(session.searchHits) }
        selection.color = NSColor.systemOrange.withAlphaComponent(0.55)
        var highlighted = searchSelections
        highlighted.append(selection)
        pdfView.highlightedSelections = highlighted
        pdfView.setCurrentSelection(selection, animate: true)
        searchSelectionInView = pdfView.currentSelection
        pdfView.go(to: selection)
    }

    public func captureViewportSnapshot() -> HotReloadViewportSnapshot {
        let page = pdfView.currentPage
        let index = page.flatMap { document?.index(for: $0) } ?? 0
        var point = CGPoint.zero
        if let page {
            let topLeft = CGPoint(x: pdfView.bounds.minX, y: pdfView.bounds.maxY)
            point = pdfView.convert(topLeft, to: page)
        }
        return HotReloadViewportSnapshot(pageIndex: index, pagePoint: point, scaleFactor: scaleFactor, zoomMode: zoomMode)
    }

    public func restoreViewportSnapshot(_ snapshot: HotReloadViewportSnapshot) {
        guard let document, document.pageCount > 0 else { return }
        let previous = updatingViewport
        updatingViewport = true
        let clamped = min(max(snapshot.pageIndex, 0), document.pageCount - 1)
        setZoomMode(snapshot.zoomMode, scale: snapshot.scaleFactor)
        if let page = document.page(at: clamped) {
            pdfView.go(to: PDFDestination(page: page, at: snapshot.pagePoint))
        }
        updatingViewport = previous
        publishViewport()
    }

    public func moveReadingBar(deltaLines: Int) {
        guard let document, var position = readingPosition, deltaLines != 0 else { return }
        var remaining = deltaLines.magnitude
        let direction = deltaLines > 0 ? 1 : -1
        while remaining != 0 {
            let available = direction > 0 ? position.lines.count - 1 - position.lineIndex : position.lineIndex
            let steps = Int(min(remaining, UInt(available)))
            position.lineIndex += steps * direction
            remaining -= UInt(steps)
            guard remaining != 0, let next = nextReadingPosition(
                startingAt: position.pageIndex + direction, direction: direction, in: document
            ) else { break }
            position = next
            remaining -= 1
        }
        setReadingPosition(position, reveal: true, updateSession: true)
    }

    public func toggleReadingBar(active: Bool, inverted: Bool) {
        readingInverted = inverted
        if !active {
            setReadingPosition(nil, reveal: false, updateSession: true)
            return
        }
        setReadingPosition(readingPosition ?? initialReadingPosition(), reveal: true, updateSession: true)
    }

    public func layoutDocumentView() {
        pdfView.layoutDocumentView()
    }

    public func forwardScrollWheel(with event: NSEvent) {
        if let scrollView = observedScrollView ?? Self.findScrollView(in: pdfView) {
            scrollView.scrollWheel(with: event)
        } else {
            pdfView.scrollWheel(with: event)
        }
    }

    public func forwardMagnify(with event: NSEvent) {
        if let scrollView = observedScrollView ?? Self.findScrollView(in: pdfView) {
            scrollView.magnify(with: event)
        } else {
            pdfView.magnify(with: event)
        }
    }

    public func forwardSmartMagnify(with event: NSEvent) {
        if let scrollView = observedScrollView ?? Self.findScrollView(in: pdfView) {
            scrollView.smartMagnify(with: event)
        } else {
            pdfView.smartMagnify(with: event)
        }
    }

    @objc public func copy(_ sender: Any?) {
        pdfView.copy(sender)
    }

    private var isEditable: Bool { mode == .primary || mode == .splitSecondary }
    private var currentPageIndex: Int {
        guard let page = pdfView.currentPage, let document else { return 0 }
        return max(0, document.index(for: page))
    }

    private func attachScrollViewObservers() {
        guard let scrollView = Self.findScrollView(in: pdfView),
              scrollView !== observedScrollView else { return }
        let nc = NotificationCenter.default
        if let previous = observedScrollView {
            nc.removeObserver(self, name: NSScrollView.willStartLiveScrollNotification, object: previous)
            nc.removeObserver(self, name: NSScrollView.didEndLiveScrollNotification, object: previous)
        }
        observedScrollView = scrollView
        if mode == .primary {
            scrollView.automaticallyAdjustsContentInsets = false
            scrollView.contentInsets = NSEdgeInsets()
            scrollView.scrollerInsets = NSEdgeInsets(top: pdfView.safeAreaInsets.top, left: 0, bottom: 0, right: 0)
        }
        nc.addObserver(self, selector: #selector(willStartLiveScroll), name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
        nc.addObserver(self, selector: #selector(didEndLiveScroll), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
    }

    private func updateScrollerContrast() {
        guard isEditable, let scroll = observedScrollView, let bar = scroll.verticalScroller else { return }
        // The paper-tone overlay blends the scroller along with the page. Before
        // blending, only the original window gutter follows the system appearance.
        let edge = CGPoint(x: pdfView.bounds.maxX - bar.bounds.width / 2, y: pdfView.safeAreaRect.midY)
        let overPaper = paperTone != .original || pdfView.page(for: edge, nearest: false) != nil
        let style: NSScroller.KnobStyle = overPaper ? .dark : .default
        if scroll.scrollerKnobStyle != style { scroll.scrollerKnobStyle = style }
    }

    @objc private func willStartLiveScroll() {
        isLiveScrolling = true
        updateScrollerContrast()
        onLiveScrollChanged?(true)
    }

    @objc private func didEndLiveScroll() {
        isLiveScrolling = false
        publishViewport()
        onLiveScrollChanged?(false)
    }

    @objc private func pdfPageChanged() {
        guard !isLiveScrolling else { return }
        publishViewport()
    }
    @objc private func pdfScaleChanged() {
        guard !updatingViewport else { return }
        if !pdfView.autoScales && abs(scaleFactor - reportedScale) > 0.0001 { zoomMode = .manual }
        publishViewport()
    }
    @objc private func pdfSelectionChanged() {
        if pdfView.currentSelection == nil { onSelectionQuickActions?(nil, nil) }
    }

    private func publishViewport() {
        guard !updatingViewport else { return }
        if reportedPageIndex != currentPageIndex, zoomMode == .width || zoomMode == .page {
            preserveReadingAnchor()
        }
        if let document, document.pageCount > 0 {
            let index = currentPageIndex
            if reportedPageIndex != index {
                reportedPageIndex = index
                onPageChanged?(index)
            }
        }
        updateScrollerContrast()
        let scale = pdfView.scaleFactor
        if abs(reportedScale - scale) > 1e-4 || reportedZoomMode != zoomMode {
            reportedScale = scale
            reportedZoomMode = zoomMode
            onScaleChanged?(scale, zoomMode)
        }
    }

    private func updateSearchHits(_ hits: [SearchHitItem]) {
        guard hits != lastSearchHits else { return }
        lastSearchHits = hits
        guard let document else { searchSelections = []; pdfView.highlightedSelections = nil; return }
        var selections: [PDFSelection] = []
        selections.reserveCapacity(hits.count)
        for hit in hits {
            guard let page = document.page(at: hit.pageIndex), let sel = searchSelection(hit, on: page) else { continue }
            sel.color = NSColor.systemYellow.withAlphaComponent(0.35)
            selections.append(sel)
        }
        searchSelections = selections
        pdfView.highlightedSelections = selections.isEmpty ? nil : selections
    }

    private func searchSelection(_ hit: SearchHitItem, on page: PDFPage) -> PDFSelection? {
        let range = NSRange(location: hit.utf16Offset, length: hit.utf16Length)
        guard range.length > 0, let text = page.string, range.location + range.length <= text.utf16.count else { return nil }
        return page.selection(for: range)
    }

    private static func findScrollView(in root: NSView) -> NSScrollView? {
        for subview in root.subviews {
            if let scrollView = subview as? NSScrollView { return scrollView }
            if let nested = findScrollView(in: subview) { return nested }
        }
        return nil
    }

    // MARK: - Pointer & Keyboard Interaction (delegated from NativePDFView)

    fileprivate func handleMouseDown(_ event: NSEvent) -> Bool {
        onUserInteraction?()
        gesture = nil
        let viewPoint = pdfView.convert(event.locationInWindow, from: nil)
        let hitPage = pdfView.page(for: viewPoint, nearest: false)
        let hitPoint = hitPage.map { pdfView.convert(viewPoint, to: $0) }

        if event.modifierFlags.contains([.command, .shift]),
           let page = hitPage, let point = hitPoint, let index = document?.index(for: page),
           let onInverseSyncRequested {
            onInverseSyncRequested(index, point, page.selectionForLine(at: point)?.string)
            return true
        }
        if activeTool == .hand {
            if let clip = observedScrollView?.contentView {
                gesture = .pan(start: event.locationInWindow, origin: clip.bounds.origin)
                NSCursor.closedHand.set()
                return true
            }
            return false
        }
        guard isEditable else { return false }
        if activeTool == .snapshot, let page = hitPage, let point = hitPoint {
            gesture = .snapshot(page, start: clamped(point, on: page))
            return true
        }
        if activeTool == .textSelect, let page = hitPage, let point = hitPoint {
            if let resize = overlayProvider.beginResize(at: point, on: page) {
                gesture = .resize(resize)
                return true
            }
            if let annotation = page.annotation(at: point), annotation.isSkimNote {
                overlayProvider.setSelectedAnnotation(annotation)
                gesture = .move(annotation, start: point, original: annotation.bounds)
                return true
            }
            overlayProvider.setSelectedAnnotation(nil)
            return false
        }
        if let kind = DrawingKind(tool: activeTool), let page = hitPage, let point = hitPoint {
            overlayProvider.setSelectedAnnotation(nil)
            let drawing = AnnotationDrawing(kind: kind, page: page, point: clamped(point, on: page), color: activeColor, width: activeLineWidth)
            gesture = .draw(drawing)
            overlayProvider.setDrawingPreview(path: drawing.path, color: drawing.color, width: drawing.width, on: page)
            return true
        }
        if activeTool.textMarkupSubtype != nil {
            overlayProvider.setSelectedAnnotation(nil)
            return false
        }
        return false
    }

    fileprivate func handleMouseDragged(_ event: NSEvent) -> Bool {
        guard let gesture else { return false }
        let viewPoint = pdfView.convert(event.locationInWindow, from: nil)
        switch gesture {
        case .pan(let start, let origin):
            if let scrollView = observedScrollView {
                let clip = scrollView.contentView
                let dx = event.locationInWindow.x - start.x
                let dy = event.locationInWindow.y - start.y
                let maxX = max(0, (scrollView.documentView?.frame.width ?? 0) - clip.bounds.width)
                let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
                let target = CGPoint(x: min(max(0, origin.x - dx), maxX),
                                     y: min(max(0, origin.y + (clip.isFlipped ? dy : -dy)), maxY))
                clip.scroll(to: target)
                scrollView.reflectScrolledClipView(clip)
            }
            return true
        case .move(let annotation, let start, let original):
            guard let page = annotation.page else { return true }
            let point = pdfView.convert(viewPoint, to: page)
            let moved = original.offsetBy(dx: point.x - start.x, dy: point.y - start.y)
            AnnotationGeometry(annotation).apply(to: annotation, withBounds: moved)
            annotationsChanged(on: page)
            return true
        case .resize(let resize):
            guard let page = resize.annotation.page else { return true }
            if resize.update(to: pdfView.convert(viewPoint, to: page)) { annotationsChanged(on: page) }
            return true
        case .draw(var drawing):
            drawing.update(to: clamped(pdfView.convert(viewPoint, to: drawing.page), on: drawing.page))
            self.gesture = .draw(drawing)
            overlayProvider.setDrawingPreview(path: drawing.path, color: drawing.color, width: drawing.width, on: drawing.page)
            return true
        case .snapshot(let page, let start):
            let current = clamped(pdfView.convert(viewPoint, to: page), on: page)
            let rect = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                              width: abs(current.x - start.x), height: abs(current.y - start.y))
            overlayProvider.setSnapshotMarquee(rect: rect, on: page)
            return true
        }
    }

    fileprivate func handleMouseUp(_ event: NSEvent) -> Bool {
        if let gesture {
            self.gesture = nil
            switch gesture {
            case .pan:
                NSCursor.openHand.set()
            case .move(let annotation, _, let original):
                if annotation.bounds != original {
                    commitBoundsEdit(.move, annotation: annotation, from: original, to: annotation.bounds)
                }
            case .resize(let resize):
                if resize.annotation.bounds != resize.original.bounds {
                    commitBoundsEdit(.resize, annotation: resize.annotation, from: resize.original.bounds, to: resize.annotation.bounds)
                }
            case .draw(let drawing):
                overlayProvider.setDrawingPreview(path: nil, color: .clear, width: 0, on: drawing.page)
                finish(drawing)
            case .snapshot(let page, let start):
                overlayProvider.setSnapshotMarquee(rect: nil, on: page)
                let viewPoint = pdfView.convert(event.locationInWindow, from: nil)
                let end = clamped(pdfView.convert(viewPoint, to: page), on: page)
                let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                  width: abs(end.x - start.x), height: abs(end.y - start.y))
                if rect.width >= 8, rect.height >= 8, let index = document?.index(for: page) {
                    onSnapshotRequested?(index, rect)
                }
            }
            return true
        }
        return false
    }

    fileprivate func finishNativeMouseUp() {
        guard isEditable, let selection = pdfView.currentSelection, let text = selection.string, !text.isEmpty else {
            onSelectionQuickActions?(nil, nil)
            return
        }
        if activeTool.textMarkupSubtype != nil {
            createMarkup(activeTool, color: activeColor, from: selection)
            return
        }
        if activeTool == .textSelect, let page = selection.pages.first {
            let pageRect = selection.bounds(for: page)
            let rectInSelf = convert(pdfView.convert(pageRect, from: page), from: pdfView)
            onSelectionQuickActions?(selection, rectInSelf)
        }
    }

    fileprivate func handleKeyDown(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53, case .snapshot(let page, _) = gesture {
            gesture = nil
            overlayProvider.setSnapshotMarquee(rect: nil, on: page)
            return true
        }
        if isEditable, (event.keyCode == 51 || event.keyCode == 117), modifiers.isEmpty,
           let selected = overlayProvider.selectedAnnotation {
            deleteAnnotation(selected)
            return true
        }
        if readingPosition != nil, modifiers.isEmpty {
            if event.keyCode == 125 { moveReadingBar(deltaLines: 1); return true }
            if event.keyCode == 126 { moveReadingBar(deltaLines: -1); return true }
        }
        return false
    }

    // MARK: - Annotation Creation & Undo

    private func makeAnnotation(_ type: PDFAnnotationSubtype, bounds: CGRect, color: NSColor) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
        annotation.color = color
        annotation.isSkimNote = true
        annotation.modificationDate = Date()
        annotation.userName = NSFullUserName()
        return annotation
    }

    private func changeAnnotationPresence(_ entries: [PageAnnotation], present: Bool, edit: AnnotationPresenceEdit, manager: UndoManager?) {
        guard canChangePresence(of: entries, to: present) else { return }
        updateAnnotationPresence(entries, present: present)
        registerAnnotationUndo(with: manager, named: edit.actionName) { canvas, undo in
            canvas.changeAnnotationPresence(entries, present: !present, edit: edit, manager: undo)
        }
    }

    private func canChangePresence(of entries: [PageAnnotation], to present: Bool) -> Bool {
        !entries.isEmpty && entries.allSatisfy { annotation, page in
            guard let document, page.document === document else { return false }
            let exists = page.annotations.contains { $0 === annotation }
            return present ? !exists : exists
        }
    }

    private func updateAnnotationPresence(_ entries: [PageAnnotation], present: Bool) {
        var pages: [ObjectIdentifier: PDFPage] = [:]
        for (annotation, page) in entries {
            if present { page.addAnnotation(annotation) }
            else {
                page.removeAnnotation(annotation)
                if overlayProvider.selectedAnnotation === annotation { overlayProvider.setSelectedAnnotation(nil) }
            }
            pages[ObjectIdentifier(page)] = page
        }
        for page in pages.values { annotationsChanged(on: page) }
        onAnnotationsChanged?()
        if present, entries.count == 1 { overlayProvider.setSelectedAnnotation(entries[0].annotation) }
    }

    private func commitBoundsEdit(_ edit: AnnotationBoundsEdit, annotation: PDFAnnotation, from: CGRect, to: CGRect) {
        guard from != to, let page = annotation.page else { return }
        annotationsChanged(on: page)
        onAnnotationsChanged?()
        registerBoundsUndo(edit, annotation: annotation, from: from, to: to, manager: undoManagerProvider?())
    }

    private func registerBoundsUndo(_ edit: AnnotationBoundsEdit, annotation: PDFAnnotation, from: CGRect, to: CGRect, manager: UndoManager?) {
        registerAnnotationUndo(with: manager, named: edit.actionName) { canvas, undo in
            guard let document = canvas.document, let page = annotation.page, page.document === document,
                  page.annotations.contains(where: { $0 === annotation }) else { return }
            let current = annotation.bounds
            guard current != from else { return }
            AnnotationGeometry(annotation).apply(to: annotation, withBounds: from)
            canvas.annotationsChanged(on: page)
            canvas.onAnnotationsChanged?()
            canvas.registerBoundsUndo(edit, annotation: annotation, from: current, to: from, manager: undo)
        }
    }

    private func registerAnnotationUndo(with manager: UndoManager?, named name: String,
                                        _ inverse: @escaping (PDFCanvasView, UndoManager) -> Void) {
        guard let manager else { return }
        annotationUndoManager = manager
        manager.registerUndo(withTarget: self) { canvas in inverse(canvas, manager) }
        if !manager.isUndoing && !manager.isRedoing { manager.setActionName(name) }
    }

    private func markupQuad(for rect: CGRect, in bounds: CGRect) -> [NSValue] {
        let x0 = rect.minX - bounds.minX, x1 = rect.maxX - bounds.minX
        let y0 = rect.minY - bounds.minY, y1 = rect.maxY - bounds.minY
        return [CGPoint(x: x0, y: y1), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0)].map(NSValue.init(point:))
    }

    private func finish(_ drawing: AnnotationDrawing) {
        let border = PDFBorder()
        border.lineWidth = drawing.width
        let annotation: PDFAnnotation
        switch drawing.kind {
        case .freeText:
            let bounds = drawing.didDrag && drawing.rect.width >= 16 && drawing.rect.height >= 12
                ? drawing.rect : fittingRect(at: drawing.start, size: CGSize(width: 180, height: 34), on: drawing.page)
            annotation = makeAnnotation(.freeText, bounds: bounds, color: drawing.color.withAlphaComponent(0.24))
            annotation.font = .systemFont(ofSize: 13)
            annotation.fontColor = .labelColor
            annotation.contents = "Note"
        case .rectangle, .circle:
            let bounds = drawing.didDrag && drawing.rect.width >= 6 && drawing.rect.height >= 6
                ? drawing.rect : fittingRect(at: drawing.start, size: CGSize(width: 96, height: 64), on: drawing.page)
            annotation = makeAnnotation(drawing.kind.subtype, bounds: bounds, color: drawing.color)
            annotation.border = border
        case .line:
            let end = drawing.didDrag ? drawing.end : clamped(CGPoint(x: drawing.start.x + 84, y: drawing.start.y), on: drawing.page)
            let pad = max(4, drawing.width * 2)
            let bounds = CGRect(x: min(drawing.start.x, end.x), y: min(drawing.start.y, end.y),
                                width: abs(end.x - drawing.start.x), height: abs(end.y - drawing.start.y)).insetBy(dx: -pad, dy: -pad)
            annotation = makeAnnotation(.line, bounds: bounds, color: drawing.color)
            annotation.border = border
            annotation.startPoint = CGPoint(x: drawing.start.x - bounds.minX, y: drawing.start.y - bounds.minY)
            annotation.endPoint = CGPoint(x: end.x - bounds.minX, y: end.y - bounds.minY)
        case .ink:
            let raw = drawing.path.boundingBoxOfPath
            guard !raw.isNull else { return }
            let bounds = raw.insetBy(dx: -max(4, drawing.width * 2), dy: -max(4, drawing.width * 2))
            var shift = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
            guard let shifted = drawing.path.copy(using: &shift) else { return }
            annotation = makeAnnotation(.ink, bounds: bounds, color: drawing.color)
            annotation.border = border
            let bezier = NSBezierPath(cgPath: shifted)
            bezier.lineWidth = drawing.width
            annotation.add(bezier)
        }
        changeAnnotationPresence([(annotation, drawing.page)], present: true, edit: .add, manager: undoManagerProvider?())
    }

    private func pageBounds(on page: PDFPage) -> CGRect { page.bounds(for: displayBox) }

    private func fittingRect(at point: CGPoint, size: CGSize, on page: PDFPage) -> CGRect {
        let limit = pageBounds(on: page)
        let width = min(size.width, limit.width)
        let height = min(size.height, limit.height)
        let x = min(max(limit.minX, point.x - width / 2), limit.maxX - width)
        let y = min(max(limit.minY, point.y - height / 2), limit.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func clamped(_ point: CGPoint, on page: PDFPage) -> CGPoint {
        let limit = pageBounds(on: page)
        return CGPoint(x: min(max(limit.minX, point.x), limit.maxX), y: min(max(limit.minY, point.y), limit.maxY))
    }

    // MARK: - Reading Bar

    private func applyReadingBar(from session: DocumentSession) {
        readingInverted = ReadingSettings.shared.showReadingBarInverted
        guard session.isReadingBarActive else {
            if readingPosition != nil { setReadingPosition(nil, reveal: false, updateSession: false) }
            return
        }
        let rect = session.readingBarRect
        if !rect.isEmpty, let page = document?.page(at: session.readingBarPageIndex) {
            let lines = readingLines(on: page)
            let lineIndex = lines.indices.min { abs(lines[$0].midY - rect.midY) < abs(lines[$1].midY - rect.midY) } ?? 0
            let position = lines.isEmpty ? ReadingPosition(pageIndex: session.readingBarPageIndex, lines: [rect], lineIndex: 0)
                                         : ReadingPosition(pageIndex: session.readingBarPageIndex, lines: lines, lineIndex: lineIndex)
            setReadingPosition(position, reveal: false, updateSession: false)
        } else if readingPosition == nil {
            setReadingPosition(initialReadingPosition(), reveal: false, updateSession: true)
        } else if let readingPosition, let page = document?.page(at: readingPosition.pageIndex) {
            overlayProvider.setReadingBar(rect: readingPosition.line, on: page, inverted: readingInverted)
        }
    }

    private func setReadingPosition(_ position: ReadingPosition?, reveal shouldReveal: Bool, updateSession: Bool) {
        readingPosition = position
        guard let position, let page = document?.page(at: position.pageIndex) else {
            overlayProvider.setReadingBar(rect: nil, on: nil, inverted: readingInverted)
            if updateSession {
                session?.isReadingBarActive = false
                session?.readingBarRect = .zero
            }
            return
        }
        overlayProvider.setReadingBar(rect: position.line, on: page, inverted: readingInverted)
        if updateSession {
            session?.isReadingBarActive = true
            session?.readingBarPageIndex = position.pageIndex
            session?.readingBarRect = position.line
        }
        if shouldReveal { pdfView.go(to: position.line, on: page) }
    }

    private func initialReadingPosition() -> ReadingPosition? {
        guard let document, document.pageCount > 0 else { return nil }
        let start = currentPageIndex
        return nextReadingPosition(startingAt: start, direction: 1, in: document)
            ?? nextReadingPosition(startingAt: start - 1, direction: -1, in: document)
    }

    private func nextReadingPosition(startingAt index: Int, direction: Int, in document: PDFDocument) -> ReadingPosition? {
        var current = index
        while current >= 0 && current < document.pageCount {
            if let page = document.page(at: current) {
                let lines = readingLines(on: page)
                if !lines.isEmpty {
                    return ReadingPosition(pageIndex: current, lines: lines, lineIndex: direction > 0 ? 0 : lines.count - 1)
                }
            }
            current += direction
        }
        return nil
    }

    private func readingLines(on page: PDFPage) -> [CGRect] {
        let limit = pageBounds(on: page)
        let lines = (page.selection(for: limit)?.selectionsByLine() ?? [])
            .map { $0.bounds(for: page) }
            .filter { !$0.isEmpty }
            .sorted { $0.midY > $1.midY }
        return lines.isEmpty ? [CGRect(x: limit.minX, y: limit.maxY - min(24, limit.height), width: limit.width, height: min(24, limit.height))] : lines
    }
}

@MainActor
private final class NativePDFView: PDFView {
    weak var canvas: PDFCanvasView?

    override func setFrameSize(_ newSize: NSSize) {
        guard let canvas, newSize != frame.size else { super.setFrameSize(newSize); return }
        canvas.resizeReader { super.setFrameSize(newSize) }
    }

    override func copy(_ sender: Any?) {
        guard document?.allowsCopying == true, let selection = currentSelection,
              let text = ReadingSelection.text(selection) else {
            super.copy(sender)
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    override func mouseDown(with event: NSEvent) {
        if canvas?.handleMouseDown(event) == true { return }
        super.mouseDown(with: event)
        // PDFKit can consume mouseUp in its own tracking loop.
        if NSApp.currentEvent?.type == .leftMouseUp { finishSelection(event) }
    }

    override func mouseDragged(with event: NSEvent) {
        if canvas?.handleMouseDragged(event) == true { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if canvas?.handleMouseUp(event) == true { return }
        super.mouseUp(with: event)
        finishSelection(event)
    }

    private func finishSelection(_ event: NSEvent) {
        if event.clickCount == 1, event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
           let selection = currentSelection, let corrected = ReadingSelection.sameColumn(selection) {
            setCurrentSelection(corrected, animate: false)
        }
        canvas?.finishNativeMouseUp()
    }

    override func keyDown(with event: NSEvent) {
        if canvas?.handleKeyDown(event) == true { return }
        super.keyDown(with: event)
    }

}

private extension CanvasTool {
    var textMarkupSubtype: PDFAnnotationSubtype? {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        default: nil
        }
    }
}

private enum DrawingKind {
    case freeText, rectangle, circle, line, ink

    init?(tool: CanvasTool) {
        switch tool {
        case .freeText: self = .freeText
        case .rectangle: self = .rectangle
        case .circle: self = .circle
        case .line: self = .line
        case .ink: self = .ink
        default: return nil
        }
    }

    var subtype: PDFAnnotationSubtype {
        switch self {
        case .freeText: .freeText
        case .rectangle: .square
        case .circle: .circle
        case .line: .line
        case .ink: .ink
        }
    }
}

@MainActor
private struct AnnotationDrawing {
    let kind: DrawingKind
    let page: PDFPage
    let start: CGPoint
    let color: NSColor
    let width: CGFloat
    private(set) var end: CGPoint
    private(set) var didDrag = false
    private let ink = CGMutablePath()

    init(kind: DrawingKind, page: PDFPage, point: CGPoint, color: NSColor, width: CGFloat) {
        self.kind = kind
        self.page = page
        start = point
        end = point
        self.color = color
        self.width = max(width, 0.5)
        if kind == .ink { ink.move(to: point) }
    }

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    var path: CGPath {
        switch kind {
        case .ink: return ink
        case .line:
            let line = CGMutablePath()
            line.move(to: start)
            line.addLine(to: end)
            return line
        case .circle: return CGPath(ellipseIn: rect, transform: nil)
        case .freeText, .rectangle: return CGPath(rect: rect, transform: nil)
        }
    }

    mutating func update(to point: CGPoint) {
        guard point != end else { return }
        didDrag = true
        end = point
        if kind == .ink { ink.addLine(to: point) }
    }
}

private typealias PageAnnotation = (annotation: PDFAnnotation, page: PDFPage)

private enum AnnotationPresenceEdit {
    case add, delete
    var actionName: String {
        switch self {
        case .add: String(localized: "Add Annotation")
        case .delete: String(localized: "Delete Annotation")
        }
    }
}

private enum AnnotationBoundsEdit {
    case move, resize
    var actionName: String {
        switch self {
        case .move: String(localized: "Move Annotation")
        case .resize: String(localized: "Resize Annotation")
        }
    }
}

private enum CanvasGesture {
    case pan(start: CGPoint, origin: CGPoint)
    case move(PDFAnnotation, start: CGPoint, original: CGRect)
    case resize(AnnotationResize)
    case draw(AnnotationDrawing)
    case snapshot(PDFPage, start: CGPoint)
}

private struct ReadingPosition {
    let pageIndex: Int
    let lines: [CGRect]
    var lineIndex: Int
    var line: CGRect { lines[lineIndex] }
}
