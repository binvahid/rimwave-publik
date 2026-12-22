import AppKit

/// Screen coordinates and dimensions in AppKit points.
struct NotchGeometry: Equatable {
    let centerX: CGFloat
    let topY: CGFloat
    let width: CGFloat
    let height: CGFloat
    let hasNotch: Bool

    @MainActor
    static func measure(_ screen: NSScreen) -> NotchGeometry {
        // visibleFrame varies with the menu bar, Dock and full-screen Spaces.
        measure(
            frame: screen.frame,
            safeTop: screen.safeAreaInsets.top,
            leftWidth: screen.auxiliaryTopLeftArea?.width,
            rightWidth: screen.auxiliaryTopRightArea?.width
        )
    }

    static func measure(
        frame: CGRect, safeTop: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?
    ) -> NotchGeometry {
        let hasNotch = safeTop > 0
        let gap: CGFloat
        let centerX: CGFloat
        if hasNotch, let leftWidth, let rightWidth,
           leftWidth > 0, rightWidth > 0, leftWidth + rightWidth < frame.width {
            gap = frame.width - leftWidth - rightWidth
            centerX = frame.minX + leftWidth + gap / 2
        } else {
            gap = 176
            centerX = frame.midX
        }
        return NotchGeometry(
            centerX: centerX,
            topY: frame.maxY,
            width: gap,
            height: hasNotch ? safeTop : 32,
            hasNotch: hasNotch
        )
    }
}
