import AppKit
import CoreGraphics
import Foundation

public enum AnnotationRenderer {
    /// Draws annotations into `ctx` assuming a **flipped top-left selection-local** coordinate space:
    /// `(0, 0)` is top-left of the selection, `(canvasSize.width, canvasSize.height)` is bottom-right.
    public static func draw(
        items: [AnnotationItem],
        activeDraft: AnnotationItem? = nil,
        selectedID: UUID? = nil,
        in ctx: CGContext,
        canvasSize: CGSize,
        mosaicEngine: MosaicEngine?
    ) {
        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: canvasSize))

        for item in items {
            drawSingle(item, in: ctx, canvasSize: canvasSize, mosaicEngine: mosaicEngine)
            if let sid = selectedID, sid == item.id {
                drawSelectionOutline(for: item.boundingBox, in: ctx)
            }
        }
        if let draft = activeDraft {
            drawSingle(draft, in: ctx, canvasSize: canvasSize, mosaicEngine: mosaicEngine)
        }

        ctx.restoreGState()
    }

    /// Exports a Retina-resolution `CGImage` with the base cropped screenshot and all annotations
    /// (including irreversible mosaic/blur redactions) baked permanently into pixels.
    /// When `cornerRadius > 0`, clips the entire output to Apple's continuous squircle rounded rectangle
    /// with fully transparent outer corners.
    public static func exportImage(
        baseImage: CGImage,
        items: [AnnotationItem],
        canvasPointSize: CGSize,
        backingScale: CGFloat,
        mosaicEngine: MosaicEngine?,
        cornerRadius: CGFloat = 0
    ) -> CGImage? {
        let scale = max(1.0, backingScale)
        let pixelW = max(1, Int(round(canvasPointSize.width * scale)))
        let pixelH = max(1, Int(round(canvasPointSize.height * scale)))

        let colorSpace = baseImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        let fullPixelRect = CGRect(x: 0, y: 0, width: CGFloat(pixelW), height: CGFloat(pixelH))
        ctx.clear(fullPixelRect)

        // Optional macOS continuous rounded-corner alpha clip
        if cornerRadius > 0.5 {
            let clipPath = RoundedCornerMask.continuousPath(in: fullPixelRect, cornerRadius: cornerRadius * scale)
            ctx.addPath(clipPath)
            ctx.clip()
        }

        // 1. Draw baseImage in unflipped standard bitmap coordinates (y=0 bottom, y=pixelH top).
        ctx.draw(baseImage, in: fullPixelRect)

        // 2. Transform into flipped top-left point space for annotations.
        if !items.isEmpty {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(pixelH))
            ctx.scaleBy(x: CGFloat(pixelW) / max(1, canvasPointSize.width), y: -CGFloat(pixelH) / max(1, canvasPointSize.height))

            let engine = mosaicEngine ?? MosaicEngine(baseImage: baseImage, backingScale: scale)
            draw(
                items: items,
                activeDraft: nil,
                selectedID: nil,
                in: ctx,
                canvasSize: canvasPointSize,
                mosaicEngine: engine
            )

            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    // MARK: - Single Item Rendering

    private static func drawSingle(
        _ item: AnnotationItem,
        in ctx: CGContext,
        canvasSize: CGSize,
        mosaicEngine: MosaicEngine?
    ) {
        switch item.kind {
        case .rectangle(let rect, let color, let lineWidth):
            let std = rect.standardized
            guard std.width >= 1 || std.height >= 1 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.setLineJoin(.round)
            let path = CGPath(roundedRect: std, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()

        case .ellipse(let rect, let color, let lineWidth):
            let std = rect.standardized
            guard std.width >= 1 || std.height >= 1 else { return }
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.strokeEllipse(in: std)
            ctx.restoreGState()

        case .line(let start, let end, let color, let lineWidth):
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
            ctx.restoreGState()

        case .arrow(let start, let end, let color, let lineWidth, let style):
            drawArrow(from: start, to: end, color: color, lineWidth: lineWidth, style: style, in: ctx)

        case .pen(let points, let color, let lineWidth):
            drawFreehandPath(points: points, color: color.cgColor, lineWidth: lineWidth, alpha: 1.0, in: ctx)

        case .highlighter(let points, let color, let lineWidth):
            drawFreehandPath(points: points, color: color.cgColor, lineWidth: max(12, lineWidth * 4.5), alpha: 0.38, in: ctx)

        case .text(let origin, let text, let color, let fontSize):
            drawText(text, at: origin, color: color, fontSize: fontSize, in: ctx)

        case .stepNumber(let center, let number, let color, let radius):
            drawStepNumber(number, at: center, color: color, radius: radius, in: ctx)

        case .mosaicRect(let rect, let style, let intensity, let color):
            let std = rect.standardized
            guard std.width >= 1, std.height >= 1 else { return }
            ctx.saveGState()
            ctx.clip(to: std)
            fillRedaction(style: style, intensity: intensity, solidColor: color, canvasSize: canvasSize, mosaicEngine: mosaicEngine, in: ctx)
            ctx.restoreGState()

        case .mosaicBrush(let points, let lineWidth, let style, let intensity, let color):
            guard !points.isEmpty else { return }
            ctx.saveGState()
            let strokePath = smoothCGPath(for: points)
            let stroked = strokePath.copy(
                strokingWithWidth: max(10, lineWidth),
                lineCap: .round,
                lineJoin: .round,
                miterLimit: 4
            )
            ctx.addPath(stroked)
            ctx.clip()
            fillRedaction(style: style, intensity: intensity, solidColor: color, canvasSize: canvasSize, mosaicEngine: mosaicEngine, in: ctx)
            ctx.restoreGState()
        }
    }

    /// Draws either the cached filtered `CGImage` right-side up in our flipped user space,
    /// or fills an opaque solid color for `.solid` redaction.
    private static func fillRedaction(
        style: MosaicStyle,
        intensity: CGFloat,
        solidColor: RGBAColor,
        canvasSize: CGSize,
        mosaicEngine: MosaicEngine?,
        in ctx: CGContext
    ) {
        let fullRect = CGRect(origin: .zero, size: canvasSize)
        if style == .solid {
            ctx.setFillColor(solidColor.cgColor)
            ctx.fill(fullRect)
            return
        }

        if let filtered = mosaicEngine?.filteredImage(for: style, intensity: intensity) {
            ctx.saveGState()
            // Undo vertical flip locally so `ctx.draw(cgImage, in:)` maps the top of `filtered`
            // to flipped user-space y = 0 (top of canvas).
            ctx.translateBy(x: 0, y: canvasSize.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(filtered, in: fullRect)
            ctx.restoreGState()
        } else {
            ctx.setFillColor(solidColor.cgColor)
            ctx.fill(fullRect)
        }
    }

    private static func drawArrow(
        from start: CGPoint,
        to end: CGPoint,
        color: RGBAColor,
        lineWidth: CGFloat,
        style: ArrowStyle,
        in ctx: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return }

        let angle = atan2(dy, dx)
        let ux = dx / length
        let uy = dy / length
        let px = -uy
        let py = ux

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch style {
        case .filled:
            let headLength = min(length * 0.65, max(14, lineWidth * 4.4))
            let shaftEnd = CGPoint(x: end.x - ux * headLength * 0.72, y: end.y - uy * headLength * 0.72)
            if length > headLength * 0.72 {
                ctx.beginPath()
                ctx.move(to: start)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()
            }
            fillArrowHead(tip: end, angle: angle, headLength: headLength, in: ctx)

        case .tapered:
            let headLength = min(length * 0.55, max(15, lineWidth * 4.6))
            let tailRadius = max(1.0, lineWidth * 0.32)
            let neckHalfW = max(2.4, lineWidth * 0.85)
            let wingHalfW = max(7.5, lineWidth * 2.25)

            let baseCenter = CGPoint(x: end.x - ux * headLength * 0.80, y: end.y - uy * headLength * 0.80)
            let wingCenter = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)

            let tailLeft = CGPoint(x: start.x + px * tailRadius, y: start.y + py * tailRadius)
            let tailRight = CGPoint(x: start.x - px * tailRadius, y: start.y - py * tailRadius)
            let neckLeft = CGPoint(x: baseCenter.x + px * neckHalfW, y: baseCenter.y + py * neckHalfW)
            let neckRight = CGPoint(x: baseCenter.x - px * neckHalfW, y: baseCenter.y - py * neckHalfW)
            let wingLeft = CGPoint(x: wingCenter.x + px * wingHalfW, y: wingCenter.y + py * wingHalfW)
            let wingRight = CGPoint(x: wingCenter.x - px * wingHalfW, y: wingCenter.y - py * wingHalfW)

            // Slender rounded tail cap
            ctx.fillEllipse(in: CGRect(x: start.x - tailRadius, y: start.y - tailRadius, width: tailRadius * 2, height: tailRadius * 2))

            ctx.beginPath()
            ctx.move(to: tailLeft)
            ctx.addLine(to: neckLeft)
            ctx.addLine(to: wingLeft)
            ctx.addLine(to: end)
            ctx.addLine(to: wingRight)
            ctx.addLine(to: neckRight)
            ctx.addLine(to: tailRight)
            ctx.closePath()
            ctx.fillPath()

        case .open:
            let headLength = min(length * 0.55, max(13, lineWidth * 3.8))
            let headAngle: CGFloat = .pi / 5.4
            let leftWing = CGPoint(
                x: end.x - headLength * cos(angle - headAngle),
                y: end.y - headLength * sin(angle - headAngle)
            )
            let rightWing = CGPoint(
                x: end.x - headLength * cos(angle + headAngle),
                y: end.y - headLength * sin(angle + headAngle)
            )
            ctx.beginPath()
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.move(to: leftWing)
            ctx.addLine(to: end)
            ctx.addLine(to: rightWing)
            ctx.strokePath()

        case .doubleHeaded:
            let headLength = min(length * 0.42, max(13, lineWidth * 4.1))
            let shaftStart = CGPoint(x: start.x + ux * headLength * 0.72, y: start.y + uy * headLength * 0.72)
            let shaftEnd = CGPoint(x: end.x - ux * headLength * 0.72, y: end.y - uy * headLength * 0.72)
            if length > headLength * 1.44 {
                ctx.beginPath()
                ctx.move(to: shaftStart)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()
            }
            fillArrowHead(tip: end, angle: angle, headLength: headLength, in: ctx)
            fillArrowHead(tip: start, angle: angle + .pi, headLength: headLength, in: ctx)

        case .dashed:
            let headLength = min(length * 0.60, max(14, lineWidth * 4.4))
            let shaftEnd = CGPoint(x: end.x - ux * headLength * 0.72, y: end.y - uy * headLength * 0.72)
            if length > headLength * 0.72 {
                ctx.saveGState()
                ctx.setLineDash(phase: 0, lengths: [max(6, lineWidth * 2.2), max(5, lineWidth * 1.8)])
                ctx.beginPath()
                ctx.move(to: start)
                ctx.addLine(to: shaftEnd)
                ctx.strokePath()
                ctx.restoreGState()
            }
            fillArrowHead(tip: end, angle: angle, headLength: headLength, in: ctx)
        }

        ctx.restoreGState()
    }

    private static func fillArrowHead(tip: CGPoint, angle: CGFloat, headLength: CGFloat, in ctx: CGContext) {
        let headAngle: CGFloat = .pi / 6.2
        let leftWing = CGPoint(
            x: tip.x - headLength * cos(angle - headAngle),
            y: tip.y - headLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: tip.x - headLength * cos(angle + headAngle),
            y: tip.y - headLength * sin(angle + headAngle)
        )
        let innerBase = CGPoint(
            x: tip.x - (headLength * 0.72) * cos(angle),
            y: tip.y - (headLength * 0.72) * sin(angle)
        )
        ctx.beginPath()
        ctx.move(to: tip)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: innerBase)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawFreehandPath(
        points: [CGPoint],
        color: CGColor,
        lineWidth: CGFloat,
        alpha: CGFloat,
        in ctx: CGContext
    ) {
        guard !points.isEmpty else { return }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let r = lineWidth / 2
            ctx.fillEllipse(in: CGRect(x: points[0].x - r, y: points[0].y - r, width: lineWidth, height: lineWidth))
        } else {
            ctx.addPath(smoothCGPath(for: points))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private static func smoothCGPath(for points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        if points.count == 1 {
            path.move(to: first)
            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            return path
        }
        if points.count == 2 {
            path.move(to: points[0])
            path.addLine(to: points[1])
            return path
        }

        path.move(to: first)
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    private static func drawText(
        _ text: String,
        at origin: CGPoint,
        color: RGBAColor,
        fontSize: CGFloat,
        in ctx: CGContext
    ) {
        guard !text.isEmpty else { return }
        ctx.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color.nsColor,
            .shadow: shadow,
        ]
        (text as NSString).draw(at: origin, withAttributes: attrs)

        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func drawStepNumber(
        _ number: Int,
        at center: CGPoint,
        color: RGBAColor,
        radius: CGFloat,
        in ctx: CGContext
    ) {
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: circleRect)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: circleRect)
        ctx.restoreGState()

        ctx.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        let label = "\(number)" as NSString
        let font = NSFont.systemFont(ofSize: radius * 1.12, weight: .bold)
        let isLightColor = (color.r * 0.299 + color.g * 0.587 + color.b * 0.114) > 0.78
        let textColor = isLightColor ? NSColor.black : NSColor.white
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
        ]
        let size = label.size(withAttributes: attrs)
        let textPoint = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        label.draw(at: textPoint, withAttributes: attrs)

        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private static func drawSelectionOutline(for rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.20, green: 0.75, blue: 1.0, alpha: 0.95))
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(rect.insetBy(dx: -3, dy: -3))
        ctx.restoreGState()
    }
}
