import AppKit
import QuartzCore
import VersoEngine

public enum PaperToneShader {
    /// Final visual gutter background color for a paper tone.
    public static func backgroundColor(for tone: PaperTone) -> NSColor {
        switch tone {
        case .original: return .windowBackgroundColor
        case .warmPaper: return NSColor(srgbRed: 0.90, green: 0.86, blue: 0.79, alpha: 1)
        case .darkInvert: return NSColor(srgbRed: 0.061, green: 0.065, blue: 0.073, alpha: 1)
        case .darkSepia: return NSColor(srgbRed: 0.078, green: 0.063, blue: 0.051, alpha: 1)
        }
    }

    /// Pre-blend `PDFView.backgroundColor` so the gutter/letterbox settles on the
    /// intended visual color after `PaperToneOverlayView` applies its tint/blend layers.
    public static func canvasBackgroundColor(for tone: PaperTone, presentation: Bool = false) -> NSColor {
        switch tone {
        case .original:
            return presentation ? .black : .windowBackgroundColor
        case .warmPaper:
            // Under hardware sourceOver (0.814, 0.538, 0.055, alpha 0.145):
            // white (1,1,1) -> (0.973, 0.933, 0.863), neutral 0.915 -> (0.900, 0.860, 0.790).
            return presentation ? .black : NSColor(srgbRed: 0.915, green: 0.915, blue: 0.915, alpha: 1)
        case .darkInvert:
            return presentation
                ? NSColor(srgbRed: 0.914, green: 0.910, blue: 0.898, alpha: 1)
                : NSColor(srgbRed: 0.975, green: 0.975, blue: 0.971, alpha: 1)
        case .darkSepia:
            return presentation
                ? NSColor(srgbRed: 0.925, green: 0.925, blue: 0.925, alpha: 1)
                : NSColor(srgbRed: 0.985, green: 0.985, blue: 0.985, alpha: 1)
        }
    }
}

/// Pass-through compositor overlay for paper toning on top of `PDFView`.
/// Uses pure hardware alpha (`compositingFilter = nil`) for warm paper so WindowServer
/// stays on direct scanout without per-frame offscreen readback. Recreated per tone
/// transition so WindowServer invalidates the full viewport atomically.
@MainActor
final class PaperToneOverlayView: NSView {
    private var blendLayers: [CALayer] = []

    init(frame: CGRect, tone: PaperTone) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = (tone == .darkInvert || tone == .darkSepia)
        configure(for: tone)
    }

    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer { CALayer() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard !blendLayers.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in blendLayers {
            sublayer.frame = bounds
        }
        CATransaction.commit()
    }

    private func configure(for tone: PaperTone) {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch tone {
        case .original:
            isHidden = true
        case .warmPaper:
            root.compositingFilter = nil
            root.backgroundColor = NSColor(srgbRed: 0.814, green: 0.538, blue: 0.055, alpha: 0.145).cgColor
        case .darkInvert:
            addBlendLayer(
                to: root,
                color: NSColor(srgbRed: 0.914, green: 0.910, blue: 0.898, alpha: 1),
                filter: "differenceBlendMode"
            )
        case .darkSepia:
            addBlendLayer(
                to: root,
                color: NSColor(srgbRed: 0.925, green: 0.925, blue: 0.925, alpha: 1),
                filter: "differenceBlendMode"
            )
            addBlendLayer(
                to: root,
                color: NSColor(srgbRed: 0.969, green: 0.910, blue: 0.808, alpha: 1),
                filter: "multiplyBlendMode"
            )
        }
        CATransaction.commit()
    }

    private func addBlendLayer(to root: CALayer, color: NSColor, filter: String) {
        let sub = CALayer()
        sub.frame = bounds
        sub.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        sub.backgroundColor = color.cgColor
        sub.compositingFilter = filter
        root.addSublayer(sub)
        blendLayers.append(sub)
    }
}
