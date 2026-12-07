import AppKit
import QuartzCore

/// Passthrough presentation overlay driven entirely by compositor layers.
@MainActor
public final class PresentationLaserView: NSView {
    public var laserColor: NSColor = .systemRed {
        didSet { updateColors() }
    }

    private static let trailDuration: CFTimeInterval = 0.18
    private let core = CALayer()
    private let halo = CAGradientLayer()
    private let trail = CALayer()
    private var lastSample: (point: CGPoint, time: CFTimeInterval)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayers()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayers()
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public func updateLaser(at pointInView: CGPoint) {
        let reducedMotion = SKMotion.reduceMotion
        let now = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reducedMotion {
            clearTrail()
        } else if let lastSample, now - lastSample.time < Self.trailDuration, lastSample.point != pointInView {
            addTrailSegment(from: lastSample.point, to: pointInView)
        }
        lastSample = reducedMotion ? nil : (pointInView, now)
        core.position = pointInView
        core.isHidden = false
        core.shadowOpacity = reducedMotion ? 0 : 0.85
        halo.position = pointInView
        halo.isHidden = reducedMotion
        CATransaction.commit()
    }

    public func hideLaser() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        core.isHidden = true
        halo.isHidden = true
        clearTrail()
        CATransaction.commit()
    }

    public func clearTrail() {
        lastSample = nil
        trail.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { hideLaser() }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func configureLayers() {
        wantsLayer = true
        core.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        core.cornerRadius = 4
        core.shadowPath = CGPath(ellipseIn: core.bounds, transform: nil)
        core.shadowOffset = .zero
        core.shadowRadius = 5
        halo.bounds = CGRect(x: 0, y: 0, width: 28, height: 28)
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.locations = [0, 0.24, 0.70]
        for sublayer in [trail, halo, core] { layer?.addSublayer(sublayer) }
        hideLaser()
        updateColors()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityDisplayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    @objc private func accessibilityDisplayOptionsChanged() {
        if !core.isHidden { updateLaser(at: core.position) }
    }

    private func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            core.backgroundColor = laserColor.cgColor
            core.shadowColor = laserColor.cgColor
            halo.colors = [0.48, 0.23, 0].map { laserColor.withAlphaComponent($0).cgColor }
        }
        CATransaction.commit()
    }

    private func addTrailSegment(from start: CGPoint, to end: CGPoint) {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)

        let segment = CAShapeLayer()
        segment.path = path
        segment.strokeColor = core.backgroundColor
        segment.fillColor = nil
        segment.lineWidth = 3
        segment.lineCap = .round
        segment.opacity = 0

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.58
        fade.toValue = 0
        fade.duration = Self.trailDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak segment] in segment?.removeFromSuperlayer() }
        trail.addSublayer(segment)
        segment.add(fade, forKey: "fade")
        CATransaction.commit()
    }
}
