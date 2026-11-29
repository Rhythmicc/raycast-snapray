import CoreGraphics
import Foundation

public enum GuideLine: Equatable {
    case vertical(x: CGFloat, minY: CGFloat, maxY: CGFloat)
    case horizontal(y: CGFloat, minX: CGFloat, maxX: CGFloat)
}

public struct MovingEdges: OptionSet, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let minX = MovingEdges(rawValue: 1 << 0)
    public static let maxX = MovingEdges(rawValue: 1 << 1)
    public static let minY = MovingEdges(rawValue: 1 << 2)
    public static let maxY = MovingEdges(rawValue: 1 << 3)
    public static let moveAll: MovingEdges = [.minX, .maxX, .minY, .maxY]
}

public struct SnapResult: Equatable {
    public let rect: CGRect
    public let guides: [GuideLine]

    public init(rect: CGRect, guides: [GuideLine]) {
        self.rect = rect
        self.guides = guides
    }
}

public enum EdgeSnapper {
    /// Magnetically snaps moving edge(s) of `rect` against target window borders and screen edges.
    /// Works in any consistent 2D coordinate space (AppKit screen coordinates or view-local coordinates).
    public static func snapRect(
        _ rect: CGRect,
        movingEdges: MovingEdges,
        isMovingWholeRect: Bool = false,
        against targetRects: [CGRect],
        screenBounds: CGRect,
        threshold: CGFloat = 8.0,
        disabled: Bool = false
    ) -> SnapResult {
        guard !disabled, threshold > 0 else {
            return SnapResult(rect: rect, guides: [])
        }

        var xTargets: [(coord: CGFloat, minY: CGFloat, maxY: CGFloat)] = [
            (screenBounds.minX, screenBounds.minY, screenBounds.maxY),
            (screenBounds.maxX, screenBounds.minY, screenBounds.maxY),
        ]
        var yTargets: [(coord: CGFloat, minX: CGFloat, maxX: CGFloat)] = [
            (screenBounds.minY, screenBounds.minX, screenBounds.maxX),
            (screenBounds.maxY, screenBounds.minX, screenBounds.maxX),
        ]

        for target in targetRects {
            let clipped = target.intersection(screenBounds)
            guard !clipped.isNull, clipped.width >= 16, clipped.height >= 16 else { continue }
            xTargets.append((clipped.minX, clipped.minY, clipped.maxY))
            xTargets.append((clipped.maxX, clipped.minY, clipped.maxY))
            yTargets.append((clipped.minY, clipped.minX, clipped.maxX))
            yTargets.append((clipped.maxY, clipped.minX, clipped.maxX))
        }

        var resultRect = rect
        var guides: [GuideLine] = []

        if isMovingWholeRect {
            // Find single closest X snap across minX or maxX
            var bestDX: CGFloat?
            var bestXGuide: GuideLine?
            var bestXDist = threshold + 0.001

            for t in xTargets {
                let dMin = t.coord - resultRect.minX
                if abs(dMin) < bestXDist {
                    bestXDist = abs(dMin)
                    bestDX = dMin
                    bestXGuide = .vertical(
                        x: t.coord,
                        minY: min(t.minY, resultRect.minY),
                        maxY: max(t.maxY, resultRect.maxY)
                    )
                }
                let dMax = t.coord - resultRect.maxX
                if abs(dMax) < bestXDist {
                    bestXDist = abs(dMax)
                    bestDX = dMax
                    bestXGuide = .vertical(
                        x: t.coord,
                        minY: min(t.minY, resultRect.minY),
                        maxY: max(t.maxY, resultRect.maxY)
                    )
                }
            }
            if let dx = bestDX {
                resultRect.origin.x += dx
                if let g = bestXGuide { guides.append(g) }
            }

            var bestDY: CGFloat?
            var bestYGuide: GuideLine?
            var bestYDist = threshold + 0.001

            for t in yTargets {
                let dMin = t.coord - resultRect.minY
                if abs(dMin) < bestYDist {
                    bestYDist = abs(dMin)
                    bestDY = dMin
                    bestYGuide = .horizontal(
                        y: t.coord,
                        minX: min(t.minX, resultRect.minX),
                        maxX: max(t.maxX, resultRect.maxX)
                    )
                }
                let dMax = t.coord - resultRect.maxY
                if abs(dMax) < bestYDist {
                    bestYDist = abs(dMax)
                    bestDY = dMax
                    bestYGuide = .horizontal(
                        y: t.coord,
                        minX: min(t.minX, resultRect.minX),
                        maxX: max(t.maxX, resultRect.maxX)
                    )
                }
            }
            if let dy = bestDY {
                resultRect.origin.y += dy
                if let g = bestYGuide { guides.append(g) }
            }
            return SnapResult(rect: resultRect, guides: guides)
        }

        // Individual edge resizing
        var minX = resultRect.minX
        var maxX = resultRect.maxX
        var minY = resultRect.minY
        var maxY = resultRect.maxY

        if movingEdges.contains(.minX) {
            if let snap = closestTarget(to: minX, in: xTargets, threshold: threshold),
               maxX - snap.coord >= 8 {
                minX = snap.coord
                guides.append(.vertical(x: snap.coord, minY: min(snap.spanMin, minY), maxY: max(snap.spanMax, maxY)))
            }
        }
        if movingEdges.contains(.maxX) {
            if let snap = closestTarget(to: maxX, in: xTargets, threshold: threshold),
               snap.coord - minX >= 8 {
                maxX = snap.coord
                guides.append(.vertical(x: snap.coord, minY: min(snap.spanMin, minY), maxY: max(snap.spanMax, maxY)))
            }
        }
        if movingEdges.contains(.minY) {
            if let snap = closestTarget(to: minY, in: yTargets, threshold: threshold),
               maxY - snap.coord >= 8 {
                minY = snap.coord
                guides.append(.horizontal(y: snap.coord, minX: min(snap.spanMin, minX), maxX: max(snap.spanMax, maxX)))
            }
        }
        if movingEdges.contains(.maxY) {
            if let snap = closestTarget(to: maxY, in: yTargets, threshold: threshold),
               snap.coord - minY >= 8 {
                maxY = snap.coord
                guides.append(.horizontal(y: snap.coord, minX: min(snap.spanMin, minX), maxX: max(snap.spanMax, maxX)))
            }
        }

        resultRect = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        return SnapResult(rect: resultRect, guides: guides)
    }

    private static func closestTarget<A, B>(
        to value: CGFloat,
        in targets: [(coord: CGFloat, A, B)],
        threshold: CGFloat
    ) -> (coord: CGFloat, spanMin: A, spanMax: B)? {
        var best: (coord: CGFloat, spanMin: A, spanMax: B)?
        var bestDist = threshold + 0.001
        for t in targets {
            let d = abs(t.coord - value)
            if d < bestDist {
                bestDist = d
                best = (t.coord, t.1, t.2)
            }
        }
        return best
    }
}
