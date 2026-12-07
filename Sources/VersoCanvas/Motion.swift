import AppKit
import QuartzCore
import SwiftUI

/// Unified Apple HIG physical motion tokens shared across AppKit (CoreAnimation) and SwiftUI.
@MainActor
public enum SKMotion {
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    // MARK: - SwiftUI Presets

    /// Critically damped panel / split transition (no bounce to prevent text shimmer).
    public static var panel: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.30, bounce: 0.0)
    }

    /// Liquid Glass capsule morphing and reveal.
    public static var capsule: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.28, bounce: 0.12)
    }

    /// Immediate micro-interaction (reading bar glide, selection confirmation).
    public static var snappy: Animation {
        reduceMotion ? .easeOut(duration: 0.10) : .snappy(duration: 0.16)
    }

    /// Zero-jank hot-reload cross-dissolve.
    public static var crossDissolve: Animation {
        .easeOut(duration: 0.10)
    }

    // MARK: - AppKit / CoreAnimation Presets

    public static func makeSpring(keyPath: String, duration: CFTimeInterval = 0.28, bounce: CGFloat = 0.0) -> CASpringAnimation {
        let anim = CASpringAnimation(keyPath: keyPath)
        if reduceMotion {
            anim.duration = 0.12
            anim.stiffness = 600
            anim.damping = 49
            anim.mass = 1.0
            return anim
        }
        let clampedBounce = max(-0.5, min(0.4, bounce))
        let omega = (2.0 * .pi) / max(0.08, duration)
        let zeta = max(0.55, 1.0 - clampedBounce)
        anim.mass = 1.0
        anim.stiffness = omega * omega
        anim.damping = 2.0 * zeta * omega
        anim.duration = anim.settlingDuration
        return anim
    }

    public static func makePulseOpacityAnimation(duration: CFTimeInterval = 0.55) -> CAKeyframeAnimation {
        let anim = CAKeyframeAnimation(keyPath: "opacity")
        anim.values = [0.0, 0.95, 0.0]
        anim.keyTimes = [0.0, 0.25, 1.0]
        anim.duration = reduceMotion ? 0.25 : duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        anim.isRemovedOnCompletion = true
        return anim
    }
}
