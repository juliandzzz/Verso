import AppKit
import PDFKit
import QuartzCore
import SkimNotes

@MainActor
public final class PageOverlayProvider: NSObject, @preconcurrency PDFPageOverlayViewProvider {
    public var onAnnotationSelected: ((PDFAnnotation?) -> Void)?
    public var onAnnotationModified: ((PDFAnnotation) -> Void)?
    public var onAnnotationResizeCommitted: ((PDFAnnotation, CGRect, CGRect) -> Void)?

    private(set) weak var selectedAnnotation: PDFAnnotation?
    var allowsResize = true { didSet { if oldValue != allowsResize { refreshSelection() } } }
    var usesInvertedPaper = false {
        didSet {
            if oldValue != usesInvertedPaper, let readingPage { controller(on: readingPage)?.refreshReadingBand(animated: false) }
        }
    }

    private var controllers: [ObjectIdentifier: PageOverlayLayerController] = [:]
    private weak var readingPage: PDFPage?
    private var readingBand: ReadingBand?
    private var pendingPulse: (page: PDFPage, point: CGPoint)?
    private weak var snapshotPage: PDFPage?
    private var snapshotRect: CGRect?
    private weak var drawingPage: PDFPage?
    private var drawing: (path: CGPath, color: NSColor, width: CGFloat)?

    public override init() { super.init() }

    public func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let host = OverlayHostView(frame: .zero)
        host.onLayout = { [weak self, weak view, weak page] overlay in
            guard let self, let view, let page else { return }
            self.syncOverlay(overlay, in: view, for: page)
        }
        return host
    }

    public func pdfView(_ pdfView: PDFView, willDisplayOverlayView overlayView: NSView, for page: PDFPage) {
        guard let layer = overlayView.layer else { return }
        let controller = PageOverlayLayerController(page: page, overlayView: overlayView, pdfView: pdfView, layer: layer, provider: self)
        controllers[ObjectIdentifier(page)] = controller
        if controller.needsGeometrySync {
            controller.refreshGeometryFromViews()
        }
        if let pulse = pendingPulse, pulse.page === page {
            pendingPulse = nil
            controller.showPulse(at: pulse.point)
        }
    }

    public func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        unmount(page)
    }

    private func syncOverlay(_ overlayView: NSView, in pdfView: PDFView, for page: PDFPage) {
        guard let controller = controller(on: page) else { return }
        if controller.needsGeometrySync {
            controller.refreshGeometryFromViews()
        } else {
            controller.invalidateGeometry()
        }
    }

    fileprivate static func overlayGeometry(_ overlayView: NSView, in pdfView: PDFView, for page: PDFPage) -> (CGRect, CGAffineTransform) {
        let o = overlayView.convert(pdfView.convert(CGPoint(x: 0, y: 0), from: page), from: pdfView)
        let ex = overlayView.convert(pdfView.convert(CGPoint(x: 100, y: 0), from: page), from: pdfView)
        let ey = overlayView.convert(pdfView.convert(CGPoint(x: 0, y: 100), from: page), from: pdfView)
        let transform = CGAffineTransform(
            a: (ex.x - o.x) / 100, b: (ex.y - o.y) / 100,
            c: (ey.x - o.x) / 100, d: (ey.y - o.y) / 100,
            tx: o.x, ty: o.y
        )
        let clipBounds = page.bounds(for: pdfView.displayBox).applying(transform)
        return (clipBounds, transform)
    }

    public func setSelectedAnnotation(_ annotation: PDFAnnotation?) {
        let previous = selectedAnnotation
        selectedAnnotation = annotation
        if let page = previous?.page { controller(on: page)?.refreshSelection() }
        if annotation?.page !== previous?.page { refreshSelection() }
        if previous !== annotation { onAnnotationSelected?(annotation) }
    }

    public func setReadingBar(rect: CGRect?, on page: PDFPage?, inverted: Bool) {
        let previous = readingPage
        let band = rect.map { ReadingBand(rect: $0, inverted: inverted) }
        let next = band == nil ? nil : page
        guard previous !== next || readingBand != band else { return }
        readingPage = next
        readingBand = band
        if let previous, previous !== next { controller(on: previous)?.refreshReadingBand(animated: false) }
        if let next { controller(on: next)?.refreshReadingBand(animated: previous === next) }
    }

    public func showSyncPulse(at point: CGPoint, on page: PDFPage) {
        if let controller = controller(on: page) {
            pendingPulse = nil
            controller.showPulse(at: point)
        } else {
            pendingPulse = (page, point)
        }
    }

    public func showMarkupReveal(for annotation: PDFAnnotation, on page: PDFPage) {
        controller(on: page)?.showMarkupReveal(for: annotation)
    }

    public func clearAll() {
        setSelectedAnnotation(nil)
        setReadingBar(rect: nil, on: nil, inverted: false)
        pendingPulse = nil
        if let snapshotPage { setSnapshotMarquee(rect: nil, on: snapshotPage) }
        if let drawingPage { setDrawingPreview(path: nil, color: .clear, width: 0, on: drawingPage) }
        for controller in controllers.values { controller.clearTransientLayers() }
    }

    func mount(_ page: PDFPage, layer: CALayer, bounds: CGRect, pageToLocal: CGAffineTransform) {
        let controller = PageOverlayLayerController(page: page, overlayView: nil, pdfView: nil, layer: layer, provider: self)
        controllers[ObjectIdentifier(page)] = controller
        controller.updateGeometry(bounds: bounds, pageToLocal: pageToLocal)
        if let pulse = pendingPulse, pulse.page === page {
            pendingPulse = nil
            controller.showPulse(at: pulse.point)
        }
    }

    func unmount(_ page: PDFPage) {
        controllers.removeValue(forKey: ObjectIdentifier(page))?.detach()
    }

    func updateGeometry(on page: PDFPage, bounds: CGRect, pageToLocal: CGAffineTransform) {
        controller(on: page)?.updateGeometry(bounds: bounds, pageToLocal: pageToLocal)
    }

    func setDrawingPreview(path: CGPath?, color: NSColor, width: CGFloat, on page: PDFPage) {
        let previous = drawingPage
        drawingPage = path == nil ? nil : page
        drawing = path.map { ($0, color, width) }
        if let previous, previous !== page { controller(on: previous)?.refreshDrawingPreview() }
        controller(on: page)?.refreshDrawingPreview()
    }

    func setSnapshotMarquee(rect: CGRect?, on page: PDFPage) {
        let previous = snapshotPage
        snapshotPage = rect == nil ? nil : page
        snapshotRect = rect
        if let previous, previous !== page { controller(on: previous)?.refreshSnapshotMarquee() }
        controller(on: page)?.refreshSnapshotMarquee()
    }

    func refreshSelection(on page: PDFPage) { controller(on: page)?.refreshSelection() }

    func hasResizeHandle(at point: CGPoint, on page: PDFPage) -> Bool {
        controller(on: page)?.resizeHandle(atPagePoint: point) != nil
    }

    func beginResize(at point: CGPoint, on page: PDFPage) -> AnnotationResize? {
        controller(on: page)?.beginResize(at: point)
    }

    private func refreshSelection() {
        if let page = selectedAnnotation?.page { refreshSelection(on: page) }
    }

    private func controller(on page: PDFPage) -> PageOverlayLayerController? { controllers[ObjectIdentifier(page)] }

    fileprivate func band(on page: PDFPage) -> ReadingBand? { page === readingPage ? readingBand : nil }
    fileprivate func marquee(on page: PDFPage) -> CGRect? { page === snapshotPage ? snapshotRect : nil }
    fileprivate func preview(on page: PDFPage) -> (path: CGPath, color: NSColor, width: CGFloat)? {
        page === drawingPage ? drawing : nil
    }
}

@MainActor
private final class OverlayHostView: NSView {
    var onLayout: ((NSView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        onLayout?(self)
    }
}

private struct ReadingBand: Equatable {
    let rect: CGRect
    let inverted: Bool
}

@MainActor
private final class PageOverlayLayerController {
    private let page: PDFPage
    private weak var overlayView: NSView?
    private weak var pdfView: PDFView?
    private let layer: CALayer
    private weak var provider: PageOverlayProvider?
    private var readingLayer: CAShapeLayer?
    private var marqueeLayer: CAShapeLayer?
    private var revealLayer: CALayer?
    private var previewLayer: CAShapeLayer?
    private var selectionLayer: CAShapeLayer?
    private var handleLayer: CAShapeLayer?
    private var pulseLayer: CALayer?
    private var readingInverted = false
    private var handleCenters: [(ResizeHandle, CGPoint)] = []
    private var bounds: CGRect = .zero
    private var pageToLocal = CGAffineTransform.identity
    private var geometryValid = false

    init(page: PDFPage, overlayView: NSView?, pdfView: PDFView?, layer: CALayer, provider: PageOverlayProvider) {
        self.page = page
        self.overlayView = overlayView
        self.pdfView = pdfView
        self.layer = layer
        self.provider = provider
        if overlayView == nil, !layer.isHidden { withoutImplicitAnimation { layer.isHidden = true } }
    }

    private func ensureLayer<L: CALayer>(_ slot: inout L?, configure: (L) -> Void = { _ in }) -> L {
        if let existing = slot { return existing }
        let sub = L()
        configure(sub)
        sub.frame = .zero
        layer.addSublayer(sub)
        slot = sub
        return sub
    }

    var needsGeometrySync: Bool {
        layer.sublayers?.isEmpty == false
            || provider?.selectedAnnotation?.page === page
            || provider?.band(on: page) != nil
            || provider?.marquee(on: page) != nil
            || provider?.preview(on: page) != nil
    }

    func invalidateGeometry() {
        geometryValid = false
    }

    func refreshGeometryFromViews() {
        guard let overlayView, let pdfView else { return }
        let (clipBounds, transform) = PageOverlayProvider.overlayGeometry(overlayView, in: pdfView, for: page)
        updateGeometry(bounds: clipBounds, pageToLocal: transform)
    }

    private func ensureGeometry() {
        guard !geometryValid, let overlayView, let pdfView else { return }
        let (clipBounds, transform) = PageOverlayProvider.overlayGeometry(overlayView, in: pdfView, for: page)
        bounds = clipBounds
        pageToLocal = transform
        geometryValid = true
    }

    func updateGeometry(bounds: CGRect, pageToLocal: CGAffineTransform) {
        let changed = !geometryValid || self.bounds != bounds || self.pageToLocal != pageToLocal
        self.bounds = bounds
        self.pageToLocal = pageToLocal
        geometryValid = true
        guard changed else { return }
        let hasSelection = selectionLayer != nil || (provider?.selectedAnnotation?.page === page)
        let hasReading = readingLayer != nil || (provider?.band(on: page) != nil)
        let hasMarquee = marqueeLayer != nil || (provider?.marquee(on: page) != nil)
        let hasPreview = previewLayer != nil || (provider?.preview(on: page) != nil)
        let hasExisting = layer.sublayers?.isEmpty == false
        guard hasExisting || hasSelection || hasReading || hasMarquee || hasPreview else { return }
        withoutImplicitAnimation {
            for sublayer in layer.sublayers ?? [] { sublayer.frame = .zero }
            if hasSelection { refreshSelection() }
            if hasReading { refreshReadingBand(animated: false) }
            if hasMarquee { refreshSnapshotMarquee() }
            if hasPreview { refreshDrawingPreview() }
        }
    }

    func beginResize(at point: CGPoint) -> AnnotationResize? {
        guard let annotation = provider?.selectedAnnotation, annotation.page === page,
              let handle = resizeHandle(atPagePoint: point) else { return nil }
        return AnnotationResize(annotation: annotation, handle: handle, start: point)
    }

    func detach() {
        if layer.sublayers?.isEmpty == false { layer.sublayers = nil }
        readingLayer = nil
        marqueeLayer = nil
        revealLayer = nil
        previewLayer = nil
        selectionLayer = nil
        handleLayer = nil
        pulseLayer = nil
        handleCenters = []
        geometryValid = false
        if let overlayView {
            if !overlayView.isHidden { overlayView.isHidden = true }
        } else if !layer.isHidden {
            layer.isHidden = true
        }
    }

    private func syncVisibility() {
        let visible = selectionLayer?.path != nil || readingLayer?.path != nil || marqueeLayer?.path != nil
            || previewLayer?.path != nil || pulseLayer?.sublayers?.isEmpty == false || revealLayer?.sublayers?.isEmpty == false
        let hidden = !visible
        if let overlayView {
            if overlayView.isHidden != hidden { overlayView.isHidden = hidden }
        }
        if layer.isHidden != hidden {
            withoutImplicitAnimation { layer.isHidden = hidden }
        }
    }

    func refreshSelection() {
        handleCenters = []
        guard let annotation = provider?.selectedAnnotation, annotation.page === page else {
            if selectionLayer?.path != nil || handleLayer?.path != nil {
                withoutImplicitAnimation {
                    selectionLayer?.path = nil
                    handleLayer?.path = nil
                }
            }
            syncVisibility()
            return
        }
        withoutImplicitAnimation {
            ensureGeometry()
            let selectionLayer = ensureLayer(&self.selectionLayer) { $0.fillColor = nil }
            let rect = annotation.bounds.applying(pageToLocal)
            let accent = NSColor.controlAccentColor.cgColor
            let unit: CGFloat = 1
            selectionLayer.strokeColor = accent
            selectionLayer.lineWidth = unit
            selectionLayer.path = CGPath(rect: rect, transform: nil)
            handleLayer?.path = nil
            guard annotation.isSkimNote, provider?.allowsResize == true else { return }
            let handleLayer = ensureLayer(&self.handleLayer) { $0.fillColor = NSColor.white.cgColor }
            let path = CGMutablePath()
            for handle in ResizeHandle.allCases {
                let point = handle.position(in: annotation.bounds)
                let center = point.applying(pageToLocal)
                handleCenters.append((handle, center))
                path.addEllipse(in: circle(center: center, radius: 3 * unit))
            }
            handleLayer.strokeColor = accent
            handleLayer.lineWidth = unit
            handleLayer.path = path
        }
        syncVisibility()
    }

    func refreshReadingBand(animated: Bool) {
        guard let band = provider?.band(on: page) else {
            if let readingLayer {
                readingLayer.removeAnimation(forKey: "reading-band")
                if readingLayer.path != nil { withoutImplicitAnimation { readingLayer.path = nil } }
            }
            syncVisibility()
            return
        }
        ensureGeometry()
        let strip = band.rect.applying(pageToLocal).intersection(bounds)
        guard !strip.isNull else {
            if let readingLayer {
                readingLayer.removeAnimation(forKey: "reading-band")
                if readingLayer.path != nil { withoutImplicitAnimation { readingLayer.path = nil } }
            }
            syncVisibility()
            return
        }
        let path = CGMutablePath()
        if band.inverted { path.addRect(bounds) }
        path.addRect(strip)
        let readingLayer = ensureLayer(&self.readingLayer) { $0.fillRule = .evenOdd }
        let previous = readingLayer.presentation()?.path ?? readingLayer.path
        let canAnimate = animated && !SKMotion.reduceMotion && readingInverted == band.inverted && readingLayer.path != path
        readingInverted = band.inverted
        withoutImplicitAnimation {
            readingLayer.fillColor = (band.inverted
                ? (provider?.usesInvertedPaper == true ? NSColor.white : .black).withAlphaComponent(0.30)
                : NSColor.controlAccentColor.withAlphaComponent(0.19)).cgColor
            readingLayer.path = path
        }
        if canAnimate, let previous {
            let animation = SKMotion.makeSpring(keyPath: "path", duration: 0.16, bounce: 0.0)
            animation.fromValue = previous
            animation.toValue = path
            readingLayer.add(animation, forKey: "reading-band")
        }
        syncVisibility()
    }

    func showPulse(at point: CGPoint) {
        ensureGeometry()
        if let overlayView, overlayView.isHidden { overlayView.isHidden = false }
        if layer.isHidden { withoutImplicitAnimation { layer.isHidden = false } }
        let pulseLayer = ensureLayer(&self.pulseLayer)
        let center = point.applying(pageToLocal)
        let unit: CGFloat = 1
        let accent = NSColor.controlAccentColor
        let pulse = CALayer()
        pulse.position = center
        pulse.opacity = 0

        let rings = CAShapeLayer()
        let ringPath = CGMutablePath()
        ringPath.addEllipse(in: circle(center: .zero, radius: 6 * unit))
        ringPath.addEllipse(in: circle(center: .zero, radius: 9 * unit))
        rings.path = ringPath
        rings.fillColor = nil
        rings.strokeColor = accent.cgColor
        rings.lineWidth = 1.3 * unit
        pulse.addSublayer(rings)

        let dot = CAShapeLayer()
        dot.path = CGPath(ellipseIn: circle(center: .zero, radius: 3.5 * unit), transform: nil)
        dot.fillColor = accent.withAlphaComponent(0.9).cgColor
        dot.shadowColor = accent.cgColor
        dot.shadowOffset = .zero
        dot.shadowRadius = 3 * unit
        dot.shadowOpacity = 0.7
        pulse.addSublayer(dot)

        let opacity = SKMotion.makePulseOpacityAnimation()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak pulse] in
            pulse?.removeFromSuperlayer()
            self?.syncVisibility()
        }
        pulseLayer.addSublayer(pulse)
        pulse.add(opacity, forKey: "fade")
        if !SKMotion.reduceMotion {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.75
            scale.toValue = 2.8
            scale.duration = opacity.duration
            scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
            rings.add(scale, forKey: "expand")
        }
        CATransaction.commit()
    }

    func refreshDrawingPreview() {
        guard let preview = provider?.preview(on: page) else {
            if previewLayer?.path != nil {
                withoutImplicitAnimation { previewLayer?.path = nil }
            }
            syncVisibility()
            return
        }
        ensureGeometry()
        var transform = pageToLocal
        withoutImplicitAnimation {
            let previewLayer = ensureLayer(&self.previewLayer) {
                $0.fillColor = nil
                $0.lineCap = .round
                $0.lineJoin = .round
            }
            previewLayer.strokeColor = preview.color.cgColor
            previewLayer.lineWidth = preview.width * hypot(transform.a, transform.b)
            previewLayer.path = preview.path.copy(using: &transform)
        }
        syncVisibility()
    }

    func refreshSnapshotMarquee() {
        guard let rect = provider?.marquee(on: page), !rect.isEmpty else {
            if marqueeLayer?.path != nil {
                withoutImplicitAnimation { marqueeLayer?.path = nil }
            }
            syncVisibility()
            return
        }
        withoutImplicitAnimation {
            ensureGeometry()
            let marqueeLayer = ensureLayer(&self.marqueeLayer)
            let localRect = rect.applying(pageToLocal)
            let unit: CGFloat = 1
            let accent = NSColor.controlAccentColor
            marqueeLayer.path = CGPath(rect: localRect, transform: nil)
            marqueeLayer.fillColor = accent.withAlphaComponent(0.14).cgColor
            marqueeLayer.strokeColor = accent.cgColor
            marqueeLayer.lineWidth = unit
            marqueeLayer.lineDashPattern = [NSNumber(value: 4 * unit), NSNumber(value: 3 * unit)]
        }
        syncVisibility()
    }

    func showMarkupReveal(for annotation: PDFAnnotation) {
        guard let type = annotation.type?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              ["Highlight", "Underline", "StrikeOut"].contains(type) else { return }
        ensureGeometry()
        if let overlayView, overlayView.isHidden { overlayView.isHidden = false }
        if layer.isHidden { withoutImplicitAnimation { layer.isHidden = false } }
        let revealLayer = ensureLayer(&self.revealLayer)
        let geometry = markupRevealPath(for: annotation, type: type)
        let ink = CAShapeLayer()
        ink.bounds = bounds
        ink.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ink.path = geometry.path
        ink.opacity = 0
        let tint = annotation.color.blended(withFraction: 0.38, of: .white) ?? annotation.color
        if type == "Highlight" {
            ink.fillColor = tint.withAlphaComponent(0.30).cgColor
        } else {
            ink.fillColor = nil
            ink.strokeColor = tint.withAlphaComponent(0.64).cgColor
            ink.lineWidth = 1.5 * geometry.unit
            ink.lineCap = .round
        }

        let reduceMotion = SKMotion.reduceMotion
        let duration: CFTimeInterval = reduceMotion ? 0.10 : 0.16
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0.0, 1.0, 0.0]
        opacity.keyTimes = [0.0, 0.32, 1.0]
        opacity.duration = duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak ink] in
            ink?.removeFromSuperlayer()
            self?.syncVisibility()
        }
        if !reduceMotion {
            let extent = geometry.path.boundingBoxOfPath.insetBy(dx: -geometry.unit, dy: -geometry.unit)
            let mask = CALayer()
            mask.anchorPoint = .zero
            mask.frame = extent
            mask.backgroundColor = NSColor.black.cgColor
            ink.mask = mask
            let sweep = CABasicAnimation(keyPath: "bounds.size.width")
            sweep.fromValue = 0
            sweep.toValue = extent.width
            sweep.duration = duration
            sweep.timingFunction = CAMediaTimingFunction(name: .easeOut)
            mask.add(sweep, forKey: "sweep")
        }
        revealLayer.addSublayer(ink)
        ink.add(opacity, forKey: "fade")
        CATransaction.commit()
    }

    private func markupRevealPath(for annotation: PDFAnnotation, type: String) -> (path: CGPath, unit: CGFloat) {
        let bounds = annotation.bounds
        let quads = annotation.quadrilateralPoints?.map(\.pointValue) ?? []
        let points = quads.count >= 4 ? quads : [
            CGPoint(x: 0, y: bounds.height), CGPoint(x: bounds.width, y: bounds.height),
            .zero, CGPoint(x: bounds.width, y: 0),
        ]
        let path = CGMutablePath()
        for index in stride(from: 0, through: points.count - 4, by: 4) {
            let corners = points[index..<(index + 4)].map { point in
                let pagePoint = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
                return pagePoint.applying(pageToLocal)
            }
            let (topLeft, topRight, bottomLeft, bottomRight) = (corners[0], corners[1], corners[2], corners[3])
            switch type {
            case "Highlight":
                path.addLines(between: [topLeft, topRight, bottomRight, bottomLeft])
                path.closeSubpath()
            case "Underline":
                path.move(to: bottomLeft)
                path.addLine(to: bottomRight)
            default:
                path.move(to: CGPoint(x: (topLeft.x + bottomLeft.x) / 2, y: (topLeft.y + bottomLeft.y) / 2))
                path.addLine(to: CGPoint(x: (topRight.x + bottomRight.x) / 2, y: (topRight.y + bottomRight.y) / 2))
            }
        }
        return (path, 1)
    }

    func clearTransientLayers() {
        pulseLayer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        revealLayer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        if previewLayer?.path != nil || marqueeLayer?.path != nil {
            withoutImplicitAnimation {
                previewLayer?.path = nil
                marqueeLayer?.path = nil
            }
        }
        syncVisibility()
    }

    func resizeHandle(atPagePoint point: CGPoint) -> ResizeHandle? {
        guard !handleCenters.isEmpty else { return nil }
        ensureGeometry()
        let point = point.applying(pageToLocal)
        return handleCenters.lazy.map { handle, center in
            (handle, hypot(center.x - point.x, center.y - point.y))
        }.filter { $0.1 <= 6 }.min { $0.1 < $1.1 }?.0
    }

    private func circle(center: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    private func withoutImplicitAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

fileprivate enum ResizeHandle: CaseIterable {
    case lowerLeft, lower, lowerRight, left, right, upperLeft, upper, upperRight

    private var coordinates: (x: CGFloat, y: CGFloat) {
        switch self {
        case .lowerLeft: (0, 0)
        case .lower: (0.5, 0)
        case .lowerRight: (1, 0)
        case .left: (0, 0.5)
        case .right: (1, 0.5)
        case .upperLeft: (0, 1)
        case .upper: (0.5, 1)
        case .upperRight: (1, 1)
        }
    }

    func position(in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + coordinates.x * bounds.width, y: bounds.minY + coordinates.y * bounds.height)
    }

    func resizedBounds(_ original: CGRect, delta: CGPoint) -> CGRect {
        let unit = coordinates
        let minWidth = min(8, original.width), minHeight = min(8, original.height)
        let left = unit.x == 0 ? min(original.minX + delta.x, original.maxX - minWidth) : original.minX
        let right = unit.x == 1 ? max(original.maxX + delta.x, original.minX + minWidth) : original.maxX
        let bottom = unit.y == 0 ? min(original.minY + delta.y, original.maxY - minHeight) : original.minY
        let top = unit.y == 1 ? max(original.maxY + delta.y, original.minY + minHeight) : original.maxY
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}

@MainActor
struct AnnotationResize {
    let annotation: PDFAnnotation
    let original: AnnotationGeometry
    private let handle: ResizeHandle
    private let start: CGPoint

    fileprivate init(annotation: PDFAnnotation, handle: ResizeHandle, start: CGPoint) {
        self.annotation = annotation
        self.handle = handle
        self.start = start
        original = AnnotationGeometry(annotation)
    }

    func update(to point: CGPoint) -> Bool {
        let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
        let bounds = handle.resizedBounds(original.bounds, delta: delta)
        guard bounds != annotation.bounds, original.bounds.width > 0, original.bounds.height > 0 else { return false }
        original.apply(to: annotation, withBounds: bounds)
        return true
    }
}

@MainActor
struct AnnotationGeometry {
    let bounds: CGRect
    private let paths: [CGPath]
    private let quads: [CGPoint]?
    private let endpoints: (CGPoint, CGPoint)?

    init(_ annotation: PDFAnnotation) {
        bounds = annotation.bounds
        switch annotation.type?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
        case "Ink":
            paths = annotation.paths?.map(\.cgPath) ?? []
            quads = nil
            endpoints = nil
        case "Line":
            paths = []
            quads = nil
            endpoints = (annotation.startPoint, annotation.endPoint)
        case "Highlight", "Underline", "StrikeOut":
            paths = []
            quads = annotation.quadrilateralPoints?.map(\.pointValue)
            endpoints = nil
        default:
            paths = []
            quads = nil
            endpoints = nil
        }
    }

    func apply(to annotation: PDFAnnotation, withBounds target: CGRect) {
        annotation.bounds = target
        guard target.size != bounds.size else {
            applySubpaths(to: annotation, transform: .identity)
            return
        }
        assert(bounds.width > 0 && bounds.height > 0)
        applySubpaths(to: annotation, transform: CGAffineTransform(
            scaleX: target.width / bounds.width, y: target.height / bounds.height
        ))
    }

    private func applySubpaths(to annotation: PDFAnnotation, transform: CGAffineTransform) {
        var transform = transform
        if let endpoints {
            annotation.startPoint = endpoints.0.applying(transform)
            annotation.endPoint = endpoints.1.applying(transform)
        }
        if let quads { annotation.quadrilateralPoints = quads.map { NSValue(point: $0.applying(transform)) } }
        if !paths.isEmpty {
            annotation.paths?.forEach { annotation.remove($0) }
            for path in paths {
                if let path = path.copy(using: &transform) { annotation.add(NSBezierPath(cgPath: path)) }
            }
        }
    }
}
