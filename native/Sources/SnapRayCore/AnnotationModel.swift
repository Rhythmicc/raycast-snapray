import AppKit
import CoreGraphics
import Foundation

public enum AnnotationTool: String, CaseIterable, Codable, Equatable {
    case rectangle
    case ellipse
    case arrow
    case line
    case pen
    case highlighter
    case text
    case stepNumber
    case mosaic
    case select
}

public enum MosaicStyle: String, CaseIterable, Codable, Equatable {
    case pixelate
    case blur
    case solid
}

public enum MosaicShape: String, CaseIterable, Codable, Equatable {
    case rect
    case brush
}

public enum ArrowStyle: String, CaseIterable, Codable, Equatable {
    case filled
    case tapered
    case open
    case doubleHeaded
    case dashed
}

public struct RGBAColor: Codable, Equatable, Hashable {
    public let r: CGFloat
    public let g: CGFloat
    public let b: CGFloat
    public let a: CGFloat

    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public var cgColor: CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public static let red = RGBAColor(r: 1.0, g: 0.23, b: 0.19)
    public static let orange = RGBAColor(r: 1.0, g: 0.58, b: 0.0)
    public static let yellow = RGBAColor(r: 1.0, g: 0.84, b: 0.04)
    public static let green = RGBAColor(r: 0.20, g: 0.78, b: 0.35)
    public static let blue = RGBAColor(r: 0.04, g: 0.52, b: 1.0)
    public static let purple = RGBAColor(r: 0.69, g: 0.32, b: 0.87)
    public static let white = RGBAColor(r: 1.0, g: 1.0, b: 1.0)
    public static let black = RGBAColor(r: 0.10, g: 0.10, b: 0.12)

    public static let presets: [RGBAColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

public enum AnnotationKind: Equatable {
    case rectangle(rect: CGRect, color: RGBAColor, lineWidth: CGFloat)
    case ellipse(rect: CGRect, color: RGBAColor, lineWidth: CGFloat)
    case arrow(start: CGPoint, end: CGPoint, color: RGBAColor, lineWidth: CGFloat, style: ArrowStyle)
    case line(start: CGPoint, end: CGPoint, color: RGBAColor, lineWidth: CGFloat)
    case pen(points: [CGPoint], color: RGBAColor, lineWidth: CGFloat)
    case highlighter(points: [CGPoint], color: RGBAColor, lineWidth: CGFloat)
    case text(origin: CGPoint, text: String, color: RGBAColor, fontSize: CGFloat)
    case stepNumber(center: CGPoint, number: Int, color: RGBAColor, radius: CGFloat)
    case mosaicRect(rect: CGRect, style: MosaicStyle, intensity: CGFloat, color: RGBAColor)
    case mosaicBrush(points: [CGPoint], lineWidth: CGFloat, style: MosaicStyle, intensity: CGFloat, color: RGBAColor)
}

public struct AnnotationItem: Identifiable, Equatable {
    public let id: UUID
    public var kind: AnnotationKind

    public init(id: UUID = UUID(), kind: AnnotationKind) {
        self.id = id
        self.kind = kind
    }

    public var boundingBox: CGRect {
        switch kind {
        case .rectangle(let rect, _, let lw), .ellipse(let rect, _, let lw):
            return rect.standardized.insetBy(dx: -lw, dy: -lw)
        case .arrow(let s, let e, _, let lw, _), .line(let s, let e, _, let lw):
            let pad = max(12, lw * 4)
            return CGRect(
                x: min(s.x, e.x) - pad,
                y: min(s.y, e.y) - pad,
                width: abs(e.x - s.x) + pad * 2,
                height: abs(e.y - s.y) + pad * 2
            )
        case .pen(let pts, _, let lw), .highlighter(let pts, _, let lw), .mosaicBrush(let pts, let lw, _, _, _):
            guard let first = pts.first else { return .zero }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in pts {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = max(6, lw)
            return CGRect(x: minX - pad, y: minY - pad, width: maxX - minX + pad * 2, height: maxY - minY + pad * 2)
        case .text(let origin, let text, _, let fontSize):
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let size = (text as NSString).size(withAttributes: attrs)
            return CGRect(x: origin.x - 4, y: origin.y - 4, width: max(24, size.width + 8), height: max(fontSize + 8, size.height + 8))
        case .stepNumber(let center, _, _, let radius):
            return CGRect(x: center.x - radius - 2, y: center.y - radius - 2, width: (radius + 2) * 2, height: (radius + 2) * 2)
        case .mosaicRect(let rect, _, _, _):
            return rect.standardized
        }
    }

    public func hitTest(point: CGPoint, tolerance: CGFloat = 10) -> Bool {
        switch kind {
        case .rectangle(let rect, _, let lw):
            let std = rect.standardized
            let outer = std.insetBy(dx: -(lw + tolerance), dy: -(lw + tolerance))
            let inner = std.insetBy(dx: lw + tolerance, dy: lw + tolerance)
            return outer.contains(point) && (inner.isNull || !inner.contains(point))
        case .ellipse(let rect, _, let lw):
            let std = rect.standardized
            let rx = max(1, std.width / 2)
            let ry = max(1, std.height / 2)
            let dx = (point.x - std.midX) / rx
            let dy = (point.y - std.midY) / ry
            let dist = sqrt(dx * dx + dy * dy)
            let normTol = max(lw + tolerance, 8) / max(1, min(rx, ry))
            return abs(dist - 1.0) <= normTol
        case .arrow(let s, let e, _, let lw, _), .line(let s, let e, _, let lw):
            return AnnotationItem.distanceFromPoint(point, toSegment: s, e) <= max(tolerance, lw + 6)
        case .pen(let pts, _, let lw), .highlighter(let pts, _, let lw), .mosaicBrush(let pts, let lw, _, _, _):
            let thresh = max(tolerance, lw * 0.6 + 4)
            if pts.count == 1 {
                return hypot(point.x - pts[0].x, point.y - pts[0].y) <= thresh
            }
            for i in 0..<(max(0, pts.count - 1)) {
                if AnnotationItem.distanceFromPoint(point, toSegment: pts[i], pts[i + 1]) <= thresh {
                    return true
                }
            }
            return false
        case .text, .mosaicRect:
            return boundingBox.insetBy(dx: -4, dy: -4).contains(point)
        case .stepNumber(let center, _, _, let radius):
            return hypot(point.x - center.x, point.y - center.y) <= radius + tolerance * 0.5
        }
    }

    public func translated(by delta: CGPoint) -> AnnotationItem {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + delta.x, y: p.y + delta.y) }
        func shiftRect(_ r: CGRect) -> CGRect { r.offsetBy(dx: delta.x, dy: delta.y) }

        let newKind: AnnotationKind
        switch kind {
        case .rectangle(let r, let c, let lw):
            newKind = .rectangle(rect: shiftRect(r), color: c, lineWidth: lw)
        case .ellipse(let r, let c, let lw):
            newKind = .ellipse(rect: shiftRect(r), color: c, lineWidth: lw)
        case .arrow(let s, let e, let c, let lw, let style):
            newKind = .arrow(start: shift(s), end: shift(e), color: c, lineWidth: lw, style: style)
        case .line(let s, let e, let c, let lw):
            newKind = .line(start: shift(s), end: shift(e), color: c, lineWidth: lw)
        case .pen(let pts, let c, let lw):
            newKind = .pen(points: pts.map(shift), color: c, lineWidth: lw)
        case .highlighter(let pts, let c, let lw):
            newKind = .highlighter(points: pts.map(shift), color: c, lineWidth: lw)
        case .text(let o, let t, let c, let fs):
            newKind = .text(origin: shift(o), text: t, color: c, fontSize: fs)
        case .stepNumber(let center, let n, let c, let r):
            newKind = .stepNumber(center: shift(center), number: n, color: c, radius: r)
        case .mosaicRect(let r, let st, let intensity, let c):
            newKind = .mosaicRect(rect: shiftRect(r), style: st, intensity: intensity, color: c)
        case .mosaicBrush(let pts, let lw, let st, let intensity, let c):
            newKind = .mosaicBrush(points: pts.map(shift), lineWidth: lw, style: st, intensity: intensity, color: c)
        }
        return AnnotationItem(id: id, kind: newKind)
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 0.0001 {
            return hypot(p.x - a.x, p.y - a.y)
        }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        return hypot(p.x - projX, p.y - projY)
    }
}

public final class AnnotationDocument {
    public private(set) var items: [AnnotationItem] = []
    public var selectedID: UUID?

    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var nextStepNumber: Int {
        let maxExisting = items.compactMap { item -> Int? in
            if case .stepNumber(_, let n, _, _) = item.kind { return n }
            return nil
        }.max() ?? 0
        return maxExisting + 1
    }

    public func push(_ item: AnnotationItem) {
        snapshotForUndo()
        items.append(item)
        selectedID = item.id
    }

    public func beginMutationBatch() {
        snapshotForUndo()
    }

    public func moveSelected(by delta: CGPoint, recordUndo: Bool = false) {
        guard let sid = selectedID, let idx = items.firstIndex(where: { $0.id == sid }) else { return }
        if recordUndo {
            snapshotForUndo()
        }
        items[idx] = items[idx].translated(by: delta)
    }

    public func deleteSelected() -> Bool {
        guard let sid = selectedID, let idx = items.firstIndex(where: { $0.id == sid }) else { return false }
        snapshotForUndo()
        items.remove(at: idx)
        selectedID = nil
        return true
    }

    @discardableResult
    public func updateSelectedStepRadius(_ newRadius: CGFloat) -> Bool {
        guard let sid = selectedID,
              let idx = items.firstIndex(where: { $0.id == sid }),
              case .stepNumber(let center, let number, let color, let oldRadius) = items[idx].kind else {
            return false
        }
        let clamped = max(8.0, min(40.0, newRadius))
        guard abs(clamped - oldRadius) >= 0.25 else { return false }
        snapshotForUndo()
        items[idx] = AnnotationItem(
            id: sid,
            kind: .stepNumber(center: center, number: number, color: color, radius: clamped)
        )
        return true
    }

    public func hitTest(point: CGPoint) -> AnnotationItem? {
        for item in items.reversed() {
            if item.hitTest(point: point) {
                return item
            }
        }
        return nil
    }

    @discardableResult
    public func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = prev
        if let sid = selectedID, !items.contains(where: { $0.id == sid }) {
            selectedID = nil
        }
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        if let sid = selectedID, !items.contains(where: { $0.id == sid }) {
            selectedID = nil
        }
        return true
    }

    public func clear() {
        guard !items.isEmpty else { return }
        snapshotForUndo()
        items.removeAll()
        selectedID = nil
    }

    private func snapshotForUndo() {
        undoStack.append(items)
        if undoStack.count > 100 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }
}
