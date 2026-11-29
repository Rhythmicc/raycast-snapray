import CoreGraphics
import Foundation

public enum BorderProximity {
    /// Returns `true` when `point` lies within the border band of a window (`outerBand` outside to `innerBand` inside),
    /// leaving the open interior of the window free for direct custom drag selection.
    public static func isNearWindowBorder(
        point: CGPoint,
        rect: CGRect,
        innerBand: CGFloat = 24.0,
        outerBand: CGFloat = 8.0
    ) -> Bool {
        guard rect.width >= 16, rect.height >= 16 else { return false }
        let outer = rect.insetBy(dx: -outerBand, dy: -outerBand)
        guard outer.contains(point) else { return false }

        let effectiveInner = min(innerBand, min(rect.width, rect.height) * 0.25)
        let inner = rect.insetBy(dx: effectiveInner, dy: effectiveInner)
        return !inner.contains(point)
    }

    /// Returns `true` when `point` lies near the border of an inner UI control/panel.
    public static func isNearElementBorder(
        point: CGPoint,
        rect: CGRect,
        maxInnerBand: CGFloat = 14.0,
        outerBand: CGFloat = 4.0
    ) -> Bool {
        guard rect.width >= 16, rect.height >= 16 else { return false }
        let outer = rect.insetBy(dx: -outerBand, dy: -outerBand)
        guard outer.contains(point) else { return false }

        let effectiveInner = min(maxInnerBand, min(rect.width, rect.height) * 0.22)
        let inner = rect.insetBy(dx: effectiveInner, dy: effectiveInner)
        return !inner.contains(point)
    }

    /// Returns `true` when `point` is within `edgeBand` of any outer edge of `screenBounds`.
    public static func isNearScreenEdge(
        point: CGPoint,
        screenBounds: CGRect,
        edgeBand: CGFloat = 10.0
    ) -> Bool {
        guard screenBounds.contains(point) else { return false }
        return (point.x - screenBounds.minX) <= edgeBand
            || (screenBounds.maxX - point.x) <= edgeBand
            || (point.y - screenBounds.minY) <= edgeBand
            || (screenBounds.maxY - point.y) <= edgeBand
    }
}
