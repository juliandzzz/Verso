import AppKit
import Darwin
import Observation
import PDFKit
import VersoCanvas
import VersoEngine
import SwiftUI

@MainActor
final class DocumentWindowController: NSWindowController, NSMenuItemValidation {
    typealias Viewports = (primary: HotReloadViewportSnapshot, secondary: HotReloadViewportSnapshot?)

    private unowned let pdfDocument: VersoPDFDocument
    private var session: DocumentSession { pdfDocument.session }
    private let split = NSSplitViewController()
    private let canvas = PDFCanvasView()
    private var readerSplit: NSSplitView?
    private let center = NSViewController()
    private let centerView = ReaderTrackingView()
    private let pageEditor = PageJumpEditor()
    private lazy var left = LeftSidebarViewController(session: session, search: pdfDocument.search, pipeline: pdfDocument.thumbnails)
    private lazy var right = RightInspectorViewController(document: pdfDocument)
    private lazy var overview = PageThumbnailGrid(pipeline: pdfDocument.thumbnails, mode: .overview)
    private lazy var leftItem = NSSplitViewItem(sidebarWithViewController: left)
    private lazy var rightItem = NSSplitViewItem(inspectorWithViewController: right)
    private let readerToolbar = ReaderToolbar()
    private var secondary: PDFCanvasView?
    private var secondaryViewport: HotReloadViewportSnapshot?
    private var visibleSecondary: PDFCanvasView? { session.isSplitPDFVisible ? secondary : nil }
    private var presentation: PresentationController?
    private var markup: FloatingGlassView?
    private var quickActions: FloatingGlassView?
    private var status: FloatingGlassView?
    private var statusHideTask: Task<Void, Never>?
    private var statusVisible = true
    private var statusHovered = false
    private var replacingPDF = false
    private var isLiveScrolling = false
    private var isResizingSplit = false
    private var splitSettleTask: Task<Void, Never>?
    private var scrollSettleTask: Task<Void, Never>?
    private var isObservingSettings = false
    private var pendingLiveScrollPage: Int?
    private var lastStatusWake: ContinuousClock.Instant?
    private var snapshots: [SnapshotWindowController] = []
    private var nextSnapshotTopLeft: CGPoint?
    private let bookmarkPopover = NSPopover()

    init(pdfDocument: VersoPDFDocument) {
        self.pdfDocument = pdfDocument
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let defaultSize = Self.defaultWindowSize()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: defaultSize), styleMask: style,
                              backing: .buffered, defer: false)
        super.init(window: window)
        shouldCascadeWindows = true
        let settings = ReadingSettings.shared
        session.paperTone = settings.paperTone
        session.activeSidebarTab = settings.preferredSidebarTab
        session.layoutMode = settings.preferredLayoutMode
        session.displaysAsBook = settings.preferredDisplaysAsBook
        session.activeColor = settings.defaultAnnotationColor
        session.activeLineWidth = CGFloat(settings.defaultAnnotationLineWidth)
        window.isRestorable = true
        configureSplit(initialSize: defaultSize)
        window.contentViewController = split
        window.toolbar = readerToolbar.toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.titleVisibility = .visible
        window.minSize = NSSize(width: 760, height: 500)
        if !window.setFrameUsingName("DocumentWindow") {
            window.setContentSize(defaultSize)
            window.center()
        }
        window.setFrameAutosaveName("DocumentWindow")
        replacePDF(pdfDocument.pdf, restoring: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSplitDidResize(_:)),
                                               name: NSSplitView.didResizeSubviewsNotification, object: split.splitView)
        observeReadingSettings()
        NotificationCenter.default.addObserver(self, selector: #selector(readerResignedKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: window)
        refreshThumbnails()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func captureViewports() -> Viewports { (canvas.captureViewportSnapshot(), visibleSecondary?.captureViewportSnapshot()) }

    func replacePDF(_ document: PDFKit.PDFDocument, restoring viewports: Viewports?) {
        dismissQuickActions()
        replacingPDF = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            canvas.setDocument(document)
            canvas.apply(session: session)
            if let viewports { canvas.restoreViewportSnapshot(viewports.primary) }
            else { canvas.jumpToPage(session.currentPageIndex, animated: false) }
            if let secondary {
                secondary.setDocument(document)
                secondary.apply(session: session)
                if let viewport = viewports?.secondary ?? secondaryViewport { secondary.restoreViewportSnapshot(viewport) }
                else { secondary.jumpToPage(session.currentPageIndex, animated: false) }
            }
            presentation?.replacePDF(document)
            replacingPDF = false
            updateCurrentPage(canvas.currentPage.map(document.index(for:)) ?? session.currentPageIndex)
            updateScale(canvas.scaleFactor, auto: canvas.autoScales)
        }
        wakeStatus()
        snapshots.forEach { $0.replacePDF(document) }
        left.reloadDocument()
        overview.setPages(0, generation: session.documentGeneration)
        right.refresh()
    }

    func closeAuxiliaryWindows() {
        statusHideTask?.cancel()
        splitSettleTask?.cancel()
        scrollSettleTask?.cancel()
        scrollSettleTask = nil
        isObservingSettings = false
        bookmarkPopover.close()
        presentation?.close()
        for snapshot in snapshots { snapshot.close() }
    }

    func refreshAnnotationDisplay(on page: PDFPage, record: AnnotationRecord) {
        canvas.annotationsChanged(on: page)
        visibleSecondary?.annotationsChanged(on: page)
        right.refresh(record)
    }

    func refreshThumbnails() {
        left.refreshThumbnails()
        overview.setPages(session.pageCount, generation: session.documentGeneration)
    }

    func refreshSearch() {
        left.refreshSearch()
    }

    func jumpToSyncLocation(pageIndex: Int, point: CGPoint) {
        if session.isOverviewVisible { toggleOverview(nil) }
        canvas.jumpToSyncLocation(pageIndex: pageIndex, point: point)
    }

    @objc func findText(_ sender: Any?) {
        if leftItem.isCollapsed { leftItem.isCollapsed = false }
        left.focusSearch()
    }
    @objc func findNext(_ sender: Any?) { showMatch(backward: false) }
    @objc func findPrevious(_ sender: Any?) { showMatch(backward: true) }

    private func showMatch(backward: Bool) {
        if leftItem.isCollapsed { leftItem.isCollapsed = false }
        left.moveToMatch(backward: backward)
    }

    @objc func toggleLeftSidebar(_ sender: Any?) { split.toggleSidebar(sender) }
    @objc func toggleRightInspector(_ sender: Any?) { split.toggleInspector(sender) }
    @objc func focusPageJump(_ sender: Any?) {
        guard session.pageCount > 0 else { return }
        wakeStatus()
        pageEditor.show()
    }
    @objc func nextPage(_ sender: Any?) { jump(session.currentPageIndex + 1) }
    @objc func previousPage(_ sender: Any?) { jump(session.currentPageIndex - 1) }
    @objc func zoomIn(_ sender: Any?) { setScale(canvas.scaleFactor * 1.2) }
    @objc func zoomOut(_ sender: Any?) { setScale(canvas.scaleFactor / 1.2) }
    @objc func actualSize(_ sender: Any?) { zoom(.scale(1)) }
    @objc func fitPage(_ sender: Any?) { zoom(.page) }
    @objc func fitWidth(_ sender: Any?) { zoom(.width) }
    @objc func automaticZoom(_ sender: Any?) { zoom(.automatic) }

    private func zoom(_ action: ReaderZoom) {
        switch action {
        case .automatic:
            canvas.autoScales = true
            updateScale(canvas.scaleFactor, auto: true)
        case .page, .width:
            if let scale = canvas.fittingScale(widthOnly: action == .width) { setScale(scale) }
        case .scale(let scale):
            setScale(scale)
        }
    }

    @objc func undoAnnotationEdit(_ sender: Any?) { pdfDocument.undoManager?.undo() }
    @objc func redoAnnotationEdit(_ sender: Any?) { pdfDocument.undoManager?.redo() }

    @objc func exportEmbeddedPDF(_ sender: Any?) {
        if let window { pdfDocument.exportEmbeddedPDF(from: window) }
    }

    @objc func takeSnapshot(_ sender: Any?) {
        guard session.pageCount > 0 else { return }
        if session.isOverviewVisible { toggleOverview(nil) }
        if !session.isMarkupBarVisible { toggleMarkup(nil) }
        session.activeTool = .snapshot
        applyTool()
    }

    @objc func addBookmark(_ sender: Any?) {
        guard let url = pdfDocument.fileURL, session.pageCount > 0 else { return }
        let page = session.currentPageIndex
        let title = "\(session.displayTitle) · Page \(page + 1)"
        BookmarkStore.shared.addBookmark(title: title, fileURL: url, pageIndex: page)
    }

    @objc func toggleBookmarksPopover(_ sender: Any?) {
        if bookmarkPopover.isShown { bookmarkPopover.close(); return }
        guard let surface = window?.contentView else { return }
        bookmarkPopover.behavior = .transient
        bookmarkPopover.contentViewController = NSHostingController(rootView: BookmarksPopoverView(store: .shared) { [weak self] in
            self?.openBookmark($0)
        })
        if let item = (sender as? NSToolbarItem) ?? readerToolbar.bookmarksItem, item.toolbar === window?.toolbar {
            bookmarkPopover.show(relativeTo: item)
        } else {
            let rect = CGRect(x: surface.bounds.maxX - 20, y: surface.bounds.maxY - 18, width: 1, height: 1)
            bookmarkPopover.show(relativeTo: rect, of: surface, preferredEdge: .minY)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoAnnotationEdit(_:)):
            item.title = pdfDocument.undoManager?.undoMenuItemTitle ?? "Undo"
            return pdfDocument.undoManager?.canUndo == true
        case #selector(redoAnnotationEdit(_:)):
            item.title = pdfDocument.undoManager?.redoMenuItemTitle ?? "Redo"
            return pdfDocument.undoManager?.canRedo == true
        case #selector(addBookmark(_:)), #selector(takeSnapshot(_:)), #selector(exportEmbeddedPDF(_:)):
            return session.pageCount > 0 && !session.isLocked
        case #selector(findNext(_:)), #selector(findPrevious(_:)):
            return !session.searchHits.isEmpty
        case #selector(toggleLeftSidebar(_:)):
            item.title = leftItem.isCollapsed ? "Show Sidebar" : "Hide Sidebar"
        case #selector(toggleRightInspector(_:)):
            item.title = rightItem.isCollapsed ? "Show Inspector" : "Hide Inspector"
        case #selector(toggleMarkup(_:)):
            item.title = session.isMarkupBarVisible ? "Hide Markup Toolbar" : "Show Markup Toolbar"
        case #selector(toggleSplitPDF(_:)):
            item.title = session.isSplitPDFVisible ? "Close Split View" : "Split PDF"
        case #selector(toggleOverview(_:)):
            item.title = session.isOverviewVisible ? "Hide Overview" : "Show Overview"
        case #selector(toggleReadingBar(_:)):
            item.title = session.isReadingBarActive ? "Hide Reading Bar" : "Show Reading Bar"
        case #selector(selectPaperTone(_:)):
            item.state = item.representedObject as? PaperTone == session.paperTone ? .on : .off
        case #selector(toggleBookLayout(_:)):
            item.state = session.displaysAsBook ? .on : .off
        case #selector(selectLayout(_:)):
            item.state = item.representedObject as? PageLayoutMode == session.layoutMode ? .on : .off
        default: break
        }
        return true
    }

    @objc func exportNotes(_ sender: NSMenuItem) {
        guard let format = sender.representedObject as? NotesExportFormat, let window else { return }
        pdfDocument.exportNotes(as: format, from: window)
    }

    @objc func selectPaperTone(_ sender: NSMenuItem) {
        guard let tone = sender.representedObject as? PaperTone else { return }
        applyPaperTone(tone, persist: true)
    }

    private func applyPaperTone(_ tone: PaperTone, persist: Bool) {
        if persist, ReadingSettings.shared.paperTone != tone {
            ReadingSettings.shared.paperTone = tone
        }
        if session.paperTone != tone { session.paperTone = tone }
        canvas.applyPaperTone(tone)
        secondary?.applyPaperTone(tone)
        snapshots.forEach { $0.applyPaperTone(tone) }
    }

    @objc func selectLayout(_ sender: NSMenuItem) {
        guard let layout = sender.representedObject as? PageLayoutMode else { return }
        session.layoutMode = layout
        canvas.displayMode = layout.pdfDisplayMode
        ReadingSettings.shared.preferredLayoutModeRaw = layout.rawValue
        secondary?.displayMode = layout.pdfDisplayMode
    }

    @objc func toggleBookLayout(_ sender: Any?) {
        session.displaysAsBook.toggle()
        ReadingSettings.shared.preferredDisplaysAsBook = session.displaysAsBook
        canvas.displaysAsBook = session.displaysAsBook
        secondary?.displaysAsBook = session.displaysAsBook
    }

    @objc func toggleOverview(_ sender: Any?) {
        session.isOverviewVisible.toggle()
        dismissQuickActions()
        let shown = session.isOverviewVisible
        left.setThumbnailRenderingEnabled(!shown && !leftItem.isCollapsed)
        overview.setActive(shown)
        animateChrome(overview.view, shown: shown, motion: .overview) { [weak self] in
            guard let self else { return }
            if !session.isOverviewVisible {
                overview.view.isHidden = true
                trimThumbnailsIfIdle()
            }
        }
    }

    @objc func toggleMarkup(_ sender: Any?) {
        session.isMarkupBarVisible.toggle()
        let shown = session.isMarkupBarVisible
        if let markup {
            animateChrome(markup, shown: shown, motion: .slide(12)) { [weak self, weak markup] in
                if self?.session.isMarkupBarVisible == false { markup?.isHidden = true }
            }
        }
        if !shown { session.activeTool = .textSelect; applyTool() }
    }

    @objc func toggleReadingBar(_ sender: Any?) {
        session.isReadingBarActive.toggle()
        let inverted = ReadingSettings.shared.showReadingBarInverted
        canvas.toggleReadingBar(active: session.isReadingBarActive, inverted: inverted)
        secondary?.toggleReadingBar(active: session.isReadingBarActive, inverted: inverted)
    }

    @objc func toggleSplitPDF(_ sender: Any?) {
        dismissQuickActions()
        if let detail = visibleSecondary {
            secondaryViewport = detail.captureViewportSnapshot()
            let primaryViewport = canvas.captureViewportSnapshot()
            if let readerSplit {
                readerSplit.removeArrangedSubview(detail)
                readerSplit.removeArrangedSubview(canvas)
                readerSplit.removeFromSuperview()
                self.readerSplit = nil
            }
            detail.removeFromSuperview()
            canvas.removeFromSuperview()
            mountPrimaryReaderView(canvas)
            canvas.restoreViewportSnapshot(primaryViewport)
            session.isSplitPDFVisible = false
            return
        }
        let detail: PDFCanvasView
        if let secondary {
            detail = secondary
        } else {
            detail = PDFCanvasView(mode: .splitSecondary)
            connect(detail)
            detail.setDocument(pdfDocument.pdf)
            secondary = detail
        }
        let primaryViewport = canvas.captureViewportSnapshot()
        canvas.removeFromSuperview()
        let paneSplit = NSSplitView()
        paneSplit.wantsLayer = true
        paneSplit.isVertical = false
        paneSplit.dividerStyle = .thin
        paneSplit.addArrangedSubview(canvas)
        paneSplit.addArrangedSubview(detail)
        mountPrimaryReaderView(paneSplit)
        readerSplit = paneSplit
        center.view.layoutSubtreeIfNeeded()
        paneSplit.adjustSubviews()
        paneSplit.setPosition(paneSplit.bounds.height * 0.53, ofDividerAt: 0)
        canvas.restoreViewportSnapshot(primaryViewport)
        detail.apply(session: session)
        if let secondaryViewport { detail.restoreViewportSnapshot(secondaryViewport) }
        else { detail.jumpToPage(session.currentPageIndex, animated: false) }
        detail.toggleReadingBar(active: session.isReadingBarActive, inverted: ReadingSettings.shared.showReadingBarInverted)
        session.isSplitPDFVisible = true
    }

    private func mountPrimaryReaderView(_ readerView: NSView) {
        readerView.translatesAutoresizingMaskIntoConstraints = false
        if overview.view.superview === center.view {
            center.view.addSubview(readerView, positioned: .below, relativeTo: overview.view)
        } else {
            center.view.addSubview(readerView)
        }
        NSLayoutConstraint.activate([
            readerView.topAnchor.constraint(equalTo: center.view.topAnchor),
            readerView.bottomAnchor.constraint(equalTo: center.view.bottomAnchor),
            readerView.leadingAnchor.constraint(equalTo: center.view.leadingAnchor),
            readerView.trailingAnchor.constraint(equalTo: center.view.trailingAnchor),
        ])
    }

    @objc func presentPDF(_ sender: Any?) {
        guard presentation == nil, session.pageCount > 0, let screen = window?.screen ?? NSScreen.main else { return }
        let controller = PresentationController(screen: screen, pdf: pdfDocument.pdf, page: session.currentPageIndex, tone: session.paperTone)
        controller.onExit = { [weak self] page in
            guard let self else { return }
            presentation?.close()
            presentation = nil
            session.isPresentationMode = false
            jump(page)
            window?.makeKeyAndOrderFront(nil)
        }
        session.isPresentationMode = true
        presentation = controller
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func openBookmark(_ entry: BookmarkEntry) {
        bookmarkPopover.performClose(nil)
        if entry.fileURL.standardizedFileURL == pdfDocument.fileURL?.standardizedFileURL {
            jump(entry.pageIndex)
            return
        }
        Task {
            do {
                let (document, _) = try await NSDocumentController.shared.openDocument(withContentsOf: entry.fileURL, display: true)
                (document.windowControllers.first as? DocumentWindowController)?.jump(entry.pageIndex, animated: false)
            } catch { NSApp.presentError(error) }
        }
    }

    private func openSnapshot(pageIndex: Int, region: CGRect) {
        guard let window, !region.isEmpty, region.width.isFinite, region.height.isFinite,
              (0..<session.pageCount).contains(pageIndex) else { return }
        let screen = window.screen ?? NSScreen.main
        let controller = SnapshotWindowController(pdf: pdfDocument.pdf, pageIndex: pageIndex,
                                                  region: region, tone: session.paperTone, screen: screen)
        guard let panel = controller.window else { return }
        controller.onClose = { [weak self, weak controller] in
            guard let self else { return }
            snapshots.removeAll { $0 === controller }
            if snapshots.isEmpty { nextSnapshotTopLeft = nil }
        }
        snapshots.append(controller)
        let frame = window.frame
        let start = CGPoint(x: frame.minX + 30, y: frame.maxY - 62)
        nextSnapshotTopLeft = panel.cascadeTopLeft(from: nextSnapshotTopLeft ?? start)
        panel.setFrame(panel.constrainFrameRect(panel.frame, to: screen), display: false)
        panel.orderFront(nil)
    }

    private static func defaultWindowSize() -> NSSize {
        guard let visible = NSScreen.main?.visibleFrame else { return NSSize(width: 1180, height: 840) }
        let width = min(1240, max(900, floor(visible.width * 0.78)))
        let height = min(900, max(660, floor(visible.height * 0.86)))
        return NSSize(width: width, height: height)
    }

    private func configureSplit(initialSize: NSSize) {
        split.view.frame = NSRect(origin: .zero, size: initialSize)
        leftItem.allowsFullHeightLayout = true
        leftItem.minimumThickness = 185
        leftItem.maximumThickness = 330
        leftItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        rightItem.allowsFullHeightLayout = true
        rightItem.minimumThickness = 240
        rightItem.maximumThickness = 360
        rightItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        let settings = ReadingSettings.shared
        leftItem.isCollapsed = settings.leftSidebarCollapsed
        rightItem.isCollapsed = settings.rightInspectorCollapsed
        centerView.frame = NSRect(x: 0, y: 0, width: max(600, initialSize.width - 220), height: initialSize.height)
        centerView.wantsLayer = true
        center.view = centerView
        let centerItem = NSSplitViewItem(viewController: center)
        centerItem.minimumThickness = 460
        split.addSplitViewItem(leftItem)
        split.addSplitViewItem(centerItem)
        split.addSplitViewItem(rightItem)
        split.splitView.autosaveName = "MainSplitView"
        mountPrimaryReaderView(canvas)
        connect(canvas)
        canvas.onPageChanged = { [weak self] in self?.updateCurrentPage($0) }
        canvas.onScaleChanged = { [weak self] in self?.updateScale($0, auto: $1) }
        canvas.onLiveScrollChanged = { [weak self] in self?.handleLiveScroll($0) }
        connectPanes()
        installChrome()
    }

    private func connectPanes() {
        center.addChild(overview)
        pin(overview.view, inside: center.view)
        overview.view.isHidden = true
        overview.view.alphaValue = 0
        overview.setActive(false)
        overview.onPick = { [weak self] page in self?.toggleOverview(nil); self?.jump(page) }
        left.onJump = { [weak self] page in self?.jump(page) }
        left.onClearSearch = { [weak self] in self?.canvas.clearSearchHighlights() }
        left.onSearchHit = { [weak self] hit in
            guard let self else { return }
            if session.isOverviewVisible { toggleOverview(nil) }
            canvas.highlightSearchHit(hit)
        }
        right.onJump = { [weak self] note in
            guard let self, let page = pdfDocument.pdf.page(at: note.pageIndex) else { return }
            if session.isOverviewVisible { toggleOverview(nil) }
            canvas.go(to: note.bounds, on: page)
        }
        right.onDelete = { [weak self] annotation in self?.canvas.deleteAnnotation(annotation) }
    }

    private func connect(_ view: PDFCanvasView) {
        view.undoManagerProvider = { [weak self] in self?.pdfDocument.undoManager }
        view.onAnnotationsChanged = { [weak self, weak view] in
            guard let self, let view else { return }
            pdfDocument.annotationsChanged(registeredUndo: pdfDocument.undoManager != nil)
            let peer = view === canvas ? visibleSecondary : canvas
            if let peer { peer.visiblePages.forEach { peer.annotationsChanged(on: $0) } }
            right.refresh()
        }
        view.onSnapshotRequested = { [weak self] in self?.openSnapshot(pageIndex: $0, region: $1) }
        view.onUserInteraction = { [weak self] in self?.wakeStatus() }
        view.onAnnotationSelected = { [weak self] note in
            guard let self else { return }
            session.selectedAnnotationID = note.flatMap(pdfDocument.annotationID(for:))
            if note != nil { if rightItem.isCollapsed { rightItem.isCollapsed = false } }
            if !rightItem.isCollapsed { right.reflectSelection() }
        }
        view.onInverseSyncRequested = { [weak self] index, point, text in
            self?.pdfDocument.inverseSearch(pageIndex: index, point: point, text: text)
        }
        view.onSelectionQuickActions = { [weak self, weak view] selection, bounds in
            guard let self, let view else { return }
            showQuickActions(selection, bounds: bounds, in: view)
        }
    }

    private func installChrome() {
        let status = glassIsland(PageStatusCapsule(
            session: session, editor: pageEditor, jump: { [weak self] in self?.jump($0) },
            zoom: { [weak self] in self?.zoom($0) }
        ), interactive: false)
        let markup = glassIsland(MarkupCapsule(session: session, applyTool: { [weak self] in self?.applyTool() }))
        center.view.addSubview(status)
        center.view.addSubview(markup)
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: center.view.centerXAnchor),
            status.bottomAnchor.constraint(equalTo: center.view.safeAreaLayoutGuide.bottomAnchor, constant: -17),
            markup.centerXAnchor.constraint(equalTo: center.view.centerXAnchor),
            markup.topAnchor.constraint(equalTo: center.view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
        markup.isHidden = !session.isMarkupBarVisible
        markup.alphaValue = session.isMarkupBarVisible ? 1 : 0
        attachScrollPassthrough(to: status)
        attachScrollPassthrough(to: markup)
        self.markup = markup
        self.status = status
        centerView.onPointerMoved = { [weak self] in self?.trackStatusHover(at: $0) }
        pageEditor.onEditingChanged = { [weak self] in self?.wakeStatus(force: true) }
    }

    private func showQuickActions(_ selection: PDFSelection?, bounds: CGRect?, in view: PDFCanvasView) {
        dismissQuickActions()
        guard let selection, let bounds, !bounds.isEmpty, !session.isOverviewVisible else { return }
        let bubble = glassIsland(SelectionCapsule(apply: { [weak self, weak view] tool in
            guard let self else { return }
            view?.createMarkup(tool, color: session.activeColor, from: selection)
            dismissQuickActions()
        }, copy: { [weak self, weak view] in view?.copy(nil); self?.dismissQuickActions() }))
        let spot = center.view.convert(bounds, from: view)
        let safe = center.view.safeAreaRect
        let x = min(max(safe.minX + 80, spot.midX), safe.maxX - 80)
        let y = spot.maxY + 27 < safe.maxY ? spot.maxY + 23 : max(safe.minY + 48, spot.minY - 23)
        center.view.addSubview(bubble)
        NSLayoutConstraint.activate([
            bubble.centerXAnchor.constraint(equalTo: center.view.leadingAnchor, constant: x),
            bubble.centerYAnchor.constraint(equalTo: center.view.bottomAnchor, constant: y),
        ])
        quickActions = bubble
        attachScrollPassthrough(to: bubble)
        bubble.alphaValue = 0
        animateChrome(bubble, shown: true, motion: .slide(-6))
    }

    private func dismissQuickActions() {
        guard let bubble = quickActions else { return }
        quickActions = nil
        animateChrome(bubble, shown: false, motion: .slide(-6)) { [weak bubble] in bubble?.removeFromSuperview() }
    }

    private func trackStatusHover(at point: CGPoint?) {
        guard !isLiveScrolling, scrollSettleTask == nil, let status else { return }
        let wasHovered = statusHovered
        statusHovered = statusVisible && point.map(status.frame.contains) == true
        if wasHovered || statusHovered || point.map({ $0.y <= centerView.bounds.minY + 96 }) == true { wakeStatus() }
    }

    private func wakeStatus(force: Bool = false) {
        guard !isLiveScrolling, !isResizingSplit, let status else { return }
        let now = ContinuousClock.now
        if !force, statusVisible, let last = lastStatusWake, now - last < .milliseconds(400) {
            return
        }
        lastStatusWake = now
        if !statusVisible {
            statusVisible = true
            animateChrome(status, shown: true, motion: .status)
        }
        statusHideTask?.cancel()
        statusHovered = mouseOverStatus(status)
        guard !pageEditor.isEditing, !statusHovered else { return }
        let seconds = ReadingSettings.shared.floatingChromeAutoHideSeconds
        guard seconds > 0 else { return }
        statusHideTask = Task { [weak self, weak status] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, let status, !pageEditor.isEditing else { return }
            statusHovered = mouseOverStatus(status)
            guard !statusHovered else { return }
            statusVisible = false
            animateChrome(status, shown: false, motion: .status) { [weak self, weak status] in
                if self?.statusVisible == false { status?.isHidden = true }
            }
        }
    }

    private func suspendStatusChrome() {
        statusHideTask?.cancel()
        statusHideTask = nil
        guard let status, !pageEditor.isEditing else { return }
        statusVisible = false
        statusHovered = false
        status.layer?.removeAllAnimations()
        if !status.isHidden || status.alphaValue != 0 {
            status.alphaValue = 0
            status.isHidden = true
        }
    }

    private func attachScrollPassthrough(to view: FloatingGlassView) {
        view.onScrollWheel = { [weak self] event in self?.canvasForScrollEvent(event).forwardScrollWheel(with: event) }
        view.onMagnify = { [weak self] event in self?.canvasForScrollEvent(event).forwardMagnify(with: event) }
        view.onSmartMagnify = { [weak self] event in self?.canvasForScrollEvent(event).forwardSmartMagnify(with: event) }
    }

    private func canvasForScrollEvent(_ event: NSEvent) -> PDFCanvasView {
        if let secondary = visibleSecondary {
            let point = secondary.convert(event.locationInWindow, from: nil)
            if secondary.bounds.contains(point) { return secondary }
        }
        return canvas
    }

    private func handleLiveScroll(_ scrolling: Bool) {
        guard isLiveScrolling != scrolling else { return }
        isLiveScrolling = scrolling
        if scrolling {
            scrollSettleTask?.cancel()
            scrollSettleTask = nil
            Task { [thumbnails = pdfDocument.thumbnails] in await thumbnails.setPaused(true) }
            suspendStatusChrome()
            dismissQuickActions()
        } else {
            scrollSettleTask?.cancel()
            scrollSettleTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                self?.finishScrollSettle()
            }
        }
    }

    private func finishScrollSettle() {
        scrollSettleTask = nil
        guard !isLiveScrolling else { return }
        if !isResizingSplit {
            Task { [thumbnails = pdfDocument.thumbnails] in await thumbnails.setPaused(false) }
        }
        if let pending = pendingLiveScrollPage {
            pendingLiveScrollPage = nil
            if session.currentPageIndex != pending { session.currentPageIndex = pending }
        }
        left.setCurrentPage(session.currentPageIndex)
        overview.setCurrentPage(session.currentPageIndex)
        pdfDocument.scheduleReadingPositionSave()
        wakeStatus(force: true)
    }

    private func mouseOverStatus(_ status: NSView) -> Bool {
        guard let window, window.isKeyWindow else { return false }
        let point = centerView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return status.frame.contains(point)
    }

    @objc private func readerResignedKey(_ notification: Notification) {
        if statusHovered { wakeStatus() }
    }

    @objc private func handleSplitDidResize(_ notification: Notification) {
        if !isResizingSplit {
            isResizingSplit = true
            suspendStatusChrome()
            Task { [thumbnails = pdfDocument.thumbnails] in await thumbnails.setPaused(true) }
        }
        splitSettleTask?.cancel()
        splitSettleTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            self?.finishSplitResize()
        }
    }

    private func finishSplitResize() {
        isResizingSplit = false
        if !isLiveScrolling && scrollSettleTask == nil {
            Task { [thumbnails = pdfDocument.thumbnails] in await thumbnails.setPaused(false) }
        }
        updateScale(canvas.scaleFactor, auto: canvas.autoScales)
        saveSplitState()
        left.setThumbnailRenderingEnabled(!session.isOverviewVisible && !leftItem.isCollapsed)
        trimThumbnailsIfIdle()
        wakeStatus(force: true)
    }

    private func saveSplitState() {
        let settings = ReadingSettings.shared
        if settings.leftSidebarCollapsed != leftItem.isCollapsed { settings.leftSidebarCollapsed = leftItem.isCollapsed }
        if settings.rightInspectorCollapsed != rightItem.isCollapsed { settings.rightInspectorCollapsed = rightItem.isCollapsed }
    }

    private func trimThumbnailsIfIdle() {
        let sidebarShowsThumbnails = !leftItem.isCollapsed && session.activeSidebarTab == .thumbnails
        guard !session.isOverviewVisible && !sidebarShowsThumbnails else { return }
        Task { [thumbnails = pdfDocument.thumbnails] in
            await thumbnails.trimMemoryCache()
            _ = await Task.detached(priority: .utility) { malloc_zone_pressure_relief(nil, 0) }.value
        }
    }

    private func observeReadingSettings() {
        isObservingSettings = true
        withObservationTracking {
            let settings = ReadingSettings.shared
            _ = settings.paperTone
            _ = settings.showReadingBarInverted
            _ = settings.preferredLayoutModeRaw
            _ = settings.preferredDisplaysAsBook
            _ = settings.floatingChromeAutoHideSeconds
            _ = settings.defaultAnnotationColorHex
            _ = settings.defaultAnnotationLineWidth
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isObservingSettings else { return }
                self.syncFromReadingSettings()
                self.observeReadingSettings()
            }
        }
    }

    private func syncFromReadingSettings() {
        let settings = ReadingSettings.shared
        if session.paperTone != settings.paperTone {
            applyPaperTone(settings.paperTone, persist: false)
        }
        let layout = settings.preferredLayoutMode
        if session.layoutMode != layout {
            session.layoutMode = layout
            canvas.displayMode = layout.pdfDisplayMode
            secondary?.displayMode = layout.pdfDisplayMode
        }
        if session.displaysAsBook != settings.preferredDisplaysAsBook {
            session.displaysAsBook = settings.preferredDisplaysAsBook
            canvas.displaysAsBook = session.displaysAsBook
            secondary?.displaysAsBook = session.displaysAsBook
        }
        if session.isReadingBarActive {
            let inverted = settings.showReadingBarInverted
            canvas.toggleReadingBar(active: true, inverted: inverted)
            secondary?.toggleReadingBar(active: true, inverted: inverted)
        }
        let settingsColorHex = settings.defaultAnnotationColorHex
        if NotesExporter.hexString(from: session.activeColor) != settingsColorHex {
            session.activeColor = settings.defaultAnnotationColor
            applyTool(persist: false)
        }
        let settingsWidth = CGFloat(settings.defaultAnnotationLineWidth)
        if abs(session.activeLineWidth - settingsWidth) > 0.01 {
            session.activeLineWidth = settingsWidth
            applyTool(persist: false)
        }
        wakeStatus()
    }

    private func updateCurrentPage(_ page: Int) {
        guard !replacingPDF, (0..<session.pageCount).contains(page) else { return }
        if isLiveScrolling {
            pendingLiveScrollPage = page
            return
        }
        pendingLiveScrollPage = nil
        let changed = session.currentPageIndex != page
        if changed { session.currentPageIndex = page }
        left.setCurrentPage(page)
        overview.setCurrentPage(page)
        if changed { pdfDocument.scheduleReadingPositionSave() }
        dismissQuickActions()
        wakeStatus()
    }

    private func updateScale(_ scale: CGFloat, auto: Bool) {
        guard !replacingPDF, !isResizingSplit, scale.isFinite, scale > 0 else { return }
        let changed = session.scaleFactor != scale || session.autoScales != auto
        session.scaleFactor = scale
        session.autoScales = auto
        if changed { pdfDocument.scheduleReadingPositionSave() }
        dismissQuickActions()
        wakeStatus()
    }

    private func jump(_ index: Int, animated: Bool = true) {
        guard session.pageCount > 0 else { return }
        if session.isOverviewVisible { toggleOverview(nil) }
        let page = min(max(0, index), session.pageCount - 1)
        updateCurrentPage(page)
        canvas.jumpToPage(page, animated: animated)
    }
    private func applyTool(persist: Bool = true) {
        if persist {
            let settings = ReadingSettings.shared
            settings.defaultAnnotationColor = session.activeColor
            let width = Double(session.activeLineWidth)
            if abs(settings.defaultAnnotationLineWidth - width) > 0.01 {
                settings.defaultAnnotationLineWidth = width
            }
        }
        for view in [canvas, secondary].compactMap({ $0 }) {
            view.activeTool = session.activeTool; view.activeColor = session.activeColor; view.activeLineWidth = session.activeLineWidth
        }
    }
    private func setScale(_ value: CGFloat) {
        guard session.pageCount > 0 else { return }
        canvas.autoScales = false
        canvas.scaleFactor = min(max(canvas.minScaleFactor, value), canvas.maxScaleFactor)
        updateScale(canvas.scaleFactor, auto: false)
    }
}

