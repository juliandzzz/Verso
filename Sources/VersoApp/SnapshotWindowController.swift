import AppKit
import PDFKit
import VersoCanvas
import VersoEngine
import SwiftUI

@MainActor
final class SnapshotWindowController: NSWindowController, NSWindowDelegate {
    private let canvas = PDFCanvasView(mode: .snapshot)
    private let unavailable = NSTextField(labelWithString: "Snapshot region is no longer available")
    private let pageIndex: Int
    private let region: CGRect
    var onClose: (() -> Void)?

    init(pdf: PDFKit.PDFDocument, pageIndex: Int, region: CGRect, tone: PaperTone, screen: NSScreen?) {
        self.pageIndex = pageIndex
        self.region = region
        let area = screen?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        let size = Self.panelSize(for: region, rotation: pdf.page(at: pageIndex)?.rotation ?? 0, within: area)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Snapshot · Page \(pageIndex + 1)"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.titlebarAppearsTransparent = true
        panel.minSize = NSSize(width: 220, height: 140)
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self
        let surface = NSView(frame: NSRect(origin: .zero, size: size))
        panel.contentView = surface
        pin(canvas, inside: surface)
        canvas.applyPaperTone(tone)
        canvas.displayMode = .singlePage
        unavailable.textColor = .secondaryLabelColor
        unavailable.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(unavailable)

        let close = glassIsland(Button { [weak self] in self?.close() } label: {
            Image(systemName: "xmark").frame(width: 24, height: 24)
        }.buttonStyle(.plain).help("Close Snapshot").accessibilityLabel("Close Snapshot"), radius: 14)
        surface.addSubview(close)
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: surface.topAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -8),
            unavailable.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
            unavailable.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
        ])
        replacePDF(pdf)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func replacePDF(_ pdf: PDFKit.PDFDocument) {
        canvas.setDocument(pdf)
        fitRegion()
    }

    func applyPaperTone(_ tone: PaperTone) { canvas.applyPaperTone(tone) }

    func windowDidResize(_ notification: Notification) { fitRegion() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func fitRegion() {
        let page = canvas.document.flatMap { pageIndex < $0.pageCount ? $0.page(at: pageIndex) : nil }
        let target = page.map { region.intersection($0.bounds(for: canvas.displayBox)) } ?? .null
        let isAvailable = !target.isEmpty
        canvas.isHidden = !isAvailable
        unavailable.isHidden = isAvailable
        guard let page, isAvailable else { return }
        window?.contentView?.layoutSubtreeIfNeeded()
        let rotated = page.rotation % 180 != 0
        let width = rotated ? target.height : target.width
        let height = rotated ? target.width : target.height
        let viewport = canvas.bounds.insetBy(dx: 10, dy: 10)
        guard viewport.width > 0, viewport.height > 0 else { return }
        let scale = min(viewport.width / width, viewport.height / height)
        canvas.autoScales = false
        canvas.minScaleFactor = min(0.1, scale)
        canvas.maxScaleFactor = max(10, scale)
        canvas.scaleFactor = scale
        canvas.layoutDocumentView()
        canvas.go(to: target, on: page)
    }

    private static func panelSize(for region: CGRect, rotation: Int, within area: CGSize) -> CGSize {
        let rotated = rotation % 180 != 0
        let width = rotated ? region.height : region.width
        let height = rotated ? region.width : region.height
        let scale = min(min(580, area.width * 0.6) / width, min(430, area.height * 0.55) / height)
        return CGSize(width: max(220, width * scale + 20), height: max(140, height * scale + 20))
    }
}
