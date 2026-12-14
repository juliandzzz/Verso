import AppKit

final class ReaderSplitController: NSSplitViewController {
    private var expectedFrame: NSRect?
    private var growth: [NSSplitViewItem: CGFloat] = [:]

    override func toggleSidebar(_ sender: Any?) {
        toggle(splitViewItems[0], opposite: splitViewItems[2], left: true)
    }

    override func toggleInspector(_ sender: Any?) {
        toggle(splitViewItems[2], opposite: splitViewItems[0], left: false)
    }

    private func toggle(_ item: NSSplitViewItem, opposite: NSSplitViewItem, left: Bool) {
        guard let window = view.window, let screen = window.screen else {
            item.isCollapsed.toggle()
            return
        }
        let frame = window.frame
        // A user move or resize supersedes both pending reversals.
        if frame != expectedFrame { growth.removeAll() }
        let opening = item.isCollapsed
        let visible = screen.visibleFrame
        let pinned = window.styleMask.contains(.fullScreen) || window.isZoomed || Self.isTiled(frame, in: visible)
        let available = left ? frame.minX - visible.minX : visible.maxX - frame.maxX
        let width = min(item.maximumThickness, max(item.minimumThickness, item.viewController.view.frame.width))
        let previous = growth.removeValue(forKey: item) ?? 0
        let delta = pinned ? 0 : opening ? min(width, max(0, available)) : -previous
        var target = frame
        target.size.width += delta
        if left { target.origin.x -= delta }
        if opening { growth[item] = delta }
        expectedFrame = target

        let minimum = splitViewItems.reduce(0) { $0 + $1.minimumThickness } + 2 * splitView.dividerThickness
        let swap = opening && !opposite.isCollapsed && target.width < minimum
        // AppKit keeps the reader stationary throughout a full outward animation.
        // With less room it would push the opposite edge instead.
        let animate = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let outward = animate && !swap && abs(delta) == width
        item.collapseBehavior = outward ? .preferResizingSplitViewWithFixedSiblings : .preferResizingSiblingsWithFixedSplitView
        NSAnimationContext.runAnimationGroup { context in
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            if swap {
                opposite.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
                growth.removeValue(forKey: opposite)
                (animate ? opposite.animator() : opposite).isCollapsed = true
            }
            if !outward && delta != 0 { (animate ? window.animator() : window).setFrame(target, display: true) }
            (animate ? item.animator() : item).isCollapsed = !opening
        }
    }

    // AppKit exposes full screen and zoom, but not desktop tiling. Allow for tile margins.
    static func isTiled(_ frame: NSRect, in screen: NSRect) -> Bool {
        let margin: CGFloat = 16
        let horizontal = min(abs(frame.minX - screen.minX), abs(frame.maxX - screen.maxX)) <= margin
        let vertical = min(abs(frame.minY - screen.minY), abs(frame.maxY - screen.maxY)) <= margin
        return horizontal && vertical && (abs(frame.height - screen.height) <= 2 * margin
            || abs(frame.height - screen.height / 2) <= 2 * margin)
    }
}
