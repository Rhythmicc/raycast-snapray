import CoreGraphics
import Foundation

public enum CoordinateSpace {
    /// Returns the primary display height used as the Y-flip anchor between AppKit (bottom-left of primary)
    /// and CoreGraphics / AXUIElement (top-left of primary).
    public static func primaryDisplayHeight(screenFrames: [CGRect]) -> CGFloat {
        if let primary = screenFrames.first(where: { abs($0.origin.x) < 0.5 && abs($0.origin.y) < 0.5 }) {
            return primary.height
        }
        return screenFrames.first?.height ?? CGDisplayBounds(CGMainDisplayID()).height
    }

    public static func cgToAppKit(rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryHeight - rect.origin.y - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    public static func appKitToCG(rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    public static func cgPointToAppKit(point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    public static func appKitPointToCG(point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// Converts an AppKit global selection rect into display-local top-left points
    /// suitable for `SCStreamConfiguration.sourceRect` on the display occupying `screenFrame`.
    public static func appKitRectToDisplayLocalCG(
        rect: CGRect,
        screenFrame: CGRect,
        primaryHeight: CGFloat
    ) -> CGRect {
        let clamped = rect.intersection(screenFrame)
        guard !clamped.isNull, !clamped.isEmpty else { return .zero }

        let cgRect = appKitToCG(rect: clamped, primaryHeight: primaryHeight)
        let cgScreen = appKitToCG(rect: screenFrame, primaryHeight: primaryHeight)

        return CGRect(
            x: max(0, cgRect.origin.x - cgScreen.origin.x),
            y: max(0, cgRect.origin.y - cgScreen.origin.y),
            width: min(clamped.width, screenFrame.width),
            height: min(clamped.height, screenFrame.height)
        )
    }

    /// Computes H.264/MP4-safe even pixel dimensions (minimum 2x2).
    public static func evenPixelDimensions(pointSize: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        let rawW = Int(round(pointSize.width * max(1, scale)))
        let rawH = Int(round(pointSize.height * max(1, scale)))
        let evenW = max(2, rawW & ~1)
        let evenH = max(2, rawH & ~1)
        return (evenW, evenH)
    }

    /// Places a floating toolbar panel below bottom-right of `selectionRect` in AppKit screen coordinates.
    /// Flips above top-right if overflowing bottom, or docks inside bottom-center if full-screen.
    public static func clampPopoverOrigin(
        preferredBottomRightOf selectionRect: CGRect,
        popoverSize: CGSize,
        screenBounds: CGRect,
        margin: CGFloat = 10
    ) -> CGPoint {
        let minX = screenBounds.minX + margin
        let maxX = max(minX, screenBounds.maxX - popoverSize.width - margin)
        let minY = screenBounds.minY + margin
        let maxY = max(minY, screenBounds.maxY - popoverSize.height - margin)

        // Preferred: below bottom-right of selection
        let belowY = selectionRect.minY - margin - popoverSize.height
        let aboveY = selectionRect.maxY + margin

        let chosenY: CGFloat
        let preferredX: CGFloat

        if belowY >= minY {
            chosenY = belowY
            preferredX = selectionRect.maxX - popoverSize.width
        } else if aboveY <= maxY {
            chosenY = aboveY
            preferredX = selectionRect.maxX - popoverSize.width
        } else {
            // Full-screen or tall selection: dock inside bottom-center of selection (clamped to screen)
            chosenY = max(minY, min(selectionRect.minY + margin + 12, maxY))
            preferredX = selectionRect.midX - popoverSize.width / 2
        }

        let clampedX = max(minX, min(preferredX, maxX))
        let clampedY = max(minY, min(chosenY, maxY))
        return CGPoint(x: round(clampedX), y: round(clampedY))
    }
}
