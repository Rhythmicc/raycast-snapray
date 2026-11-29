import CoreGraphics
import SnapRayCore
import XCTest

final class AnnotationAndMosaicTests: XCTestCase {
    func testUndoRedoStepNumberAndMove() {
        let doc = AnnotationDocument()
        XCTAssertFalse(doc.canUndo)
        XCTAssertEqual(doc.nextStepNumber, 1)

        let step1 = AnnotationItem(kind: .stepNumber(center: CGPoint(x: 50, y: 50), number: doc.nextStepNumber, color: .red, radius: 14))
        doc.push(step1)
        XCTAssertEqual(doc.nextStepNumber, 2)
        XCTAssertTrue(doc.canUndo)

        let step2 = AnnotationItem(kind: .stepNumber(center: CGPoint(x: 120, y: 80), number: doc.nextStepNumber, color: .blue, radius: 14))
        doc.push(step2)
        XCTAssertEqual(doc.nextStepNumber, 3)

        // Hit-test and move step2
        let hit = doc.hitTest(point: CGPoint(x: 122, y: 78))
        XCTAssertEqual(hit?.id, step2.id)
        doc.selectedID = step2.id
        doc.moveSelected(by: CGPoint(x: 10, y: -5), recordUndo: true)
        if case .stepNumber(let c, _, _, _) = doc.items.last?.kind {
            XCTAssertEqual(c.x, 130, accuracy: 0.01)
            XCTAssertEqual(c.y, 75, accuracy: 0.01)
        } else {
            XCTFail("Expected stepNumber")
        }

        XCTAssertTrue(doc.undo())
        if case .stepNumber(let c, _, _, _) = doc.items.last?.kind {
            XCTAssertEqual(c.x, 120, accuracy: 0.01)
        }
        XCTAssertTrue(doc.canRedo)
        XCTAssertTrue(doc.redo())
        XCTAssertTrue(doc.deleteSelected())
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertEqual(doc.nextStepNumber, 2)

        // Test resizing selected step-number badge with undo/redo
        doc.selectedID = step1.id
        XCTAssertTrue(doc.updateSelectedStepRadius(24.0))
        if case .stepNumber(_, _, _, let r) = doc.items.first?.kind {
            XCTAssertEqual(r, 24.0, accuracy: 0.01)
        } else {
            XCTFail("Expected resized stepNumber")
        }
        XCTAssertTrue(doc.undo())
        if case .stepNumber(_, _, _, let r) = doc.items.first?.kind {
            XCTAssertEqual(r, 14.0, accuracy: 0.01)
        }
        XCTAssertTrue(doc.redo())
        if case .stepNumber(_, _, _, let r) = doc.items.first?.kind {
            XCTAssertEqual(r, 24.0, accuracy: 0.01)
        }
    }

    /// Verifies Retina export dimensions, non-inverted vertical image orientation,
    /// irreversible solid/pixelate/blur mosaic redaction (rect & brush), and untouched area preservation.
    func testExportImageOrientationAndMosaicRedaction() throws {
        // Synthetic 200x120 point canvas at 2x Retina -> 400x240 pixels.
        // Layout (in top-left point coordinates):
        //   Top-left  (0..<100,   0..<60):  Pure RED (255, 0, 0)
        //   Bottom-left (0..<100, 60..<120): Pure BLUE (0, 0, 255)
        //   Top-right (100..<200, 0..<60):  1px vertical alternating BLACK(0) / WHITE(255) stripes (for pixelate test)
        //   Bottom-right (100..<200, 60..<120): 1px vertical alternating BLACK(0) / WHITE(255) stripes (for blur & solid test)
        let base = try makeTestImage(width: 400, height: 240)
        let engine = MosaicEngine(baseImage: base, backingScale: 2.0)

        let items: [AnnotationItem] = [
            // Pixelate mosaic over top-right stripe region (110..<190, 10..<50)
            AnnotationItem(kind: .mosaicRect(rect: CGRect(x: 110, y: 10, width: 80, height: 40), style: .pixelate, intensity: 14, color: .black)),
            // Gaussian blur mosaic brush over (110, 75) -> (150, 75)
            AnnotationItem(kind: .mosaicBrush(points: [CGPoint(x: 110, y: 75), CGPoint(x: 150, y: 75)], lineWidth: 22, style: .blur, intensity: 12, color: .black)),
            // Solid green block over bottom-right corner (165..<195, 90..<115)
            AnnotationItem(kind: .mosaicRect(rect: CGRect(x: 165, y: 90, width: 30, height: 25), style: .solid, intensity: 12, color: .green)),
            // Common annotations to ensure full pipeline executes cleanly
            AnnotationItem(kind: .rectangle(rect: CGRect(x: 10, y: 10, width: 30, height: 20), color: .yellow, lineWidth: 3)),
            AnnotationItem(kind: .arrow(start: CGPoint(x: 15, y: 70), end: CGPoint(x: 45, y: 95), color: .white, lineWidth: 3, style: .filled)),
            AnnotationItem(kind: .highlighter(points: [CGPoint(x: 10, y: 105), CGPoint(x: 40, y: 105)], color: .yellow, lineWidth: 3)),
            AnnotationItem(kind: .stepNumber(center: CGPoint(x: 70, y: 95), number: 1, color: .red, radius: 10)),
            AnnotationItem(kind: .text(origin: CGPoint(x: 50, y: 12), text: "OK", color: .white, fontSize: 14)),
        ]

        guard let exported = AnnotationRenderer.exportImage(
            baseImage: base,
            items: items,
            canvasPointSize: CGSize(width: 200, height: 120),
            backingScale: 2.0,
            mosaicEngine: engine
        ) else {
            XCTFail("exportImage returned nil")
            return
        }

        XCTAssertEqual(exported.width, 400)
        XCTAssertEqual(exported.height, 240)

        let basePixels = try extractRGBA(base)
        let outPixels = try extractRGBA(exported)

        // 1. Check untouched Top-Left (point 25, 45 -> pixel 50, 90 from top) is STILL RED (not flipped to blue!)
        let topLeftRGBA = pixel(in: outPixels, width: 400, x: 50, y: 90)
        XCTAssertGreaterThan(topLeftRGBA.r, 230, "Top-left quadrant should stay red (not vertically flipped)")
        XCTAssertLessThan(topLeftRGBA.b, 25)

        // 2. Check untouched Bottom-Left (point 85, 110 -> pixel 170, 220 from top) is STILL BLUE
        let bottomLeftRGBA = pixel(in: outPixels, width: 400, x: 170, y: 220)
        XCTAssertGreaterThan(bottomLeftRGBA.b, 230, "Bottom-left quadrant should stay blue")
        XCTAssertLessThan(bottomLeftRGBA.r, 25)

        // 3. Check Solid Redaction block (point 180, 102 -> pixel 360, 204 from top) matches solid green
        let solidRGBA = pixel(in: outPixels, width: 400, x: 360, y: 204)
        XCTAssertGreaterThan(solidRGBA.g, 175, "Solid green redaction should cover stripes")
        XCTAssertLessThan(solidRGBA.r, 80)

        // 4. Check Pixelated Mosaic region (points 120..<180, y=30 -> pixels 240..<360, y=60 from top):
        // Base image has alternating 0/255 every pixel (adjacent diff = 255).
        // Pixelated output must have dramatically fewer high-frequency transitions (blocks of uniform pixels).
        let baseRowDiff = averageHorizontalDiff(in: basePixels, width: 400, xRange: 240..<360, y: 60)
        let mosaicRowDiff = averageHorizontalDiff(in: outPixels, width: 400, xRange: 240..<360, y: 60)
        XCTAssertGreaterThan(baseRowDiff, 200)
        XCTAssertLessThan(mosaicRowDiff, 60, "Pixelated region should eliminate 1px stripe oscillation")

        // 5. Check Blur Mosaic Brush region (points 115..<145, y=75 -> pixels 230..<290, y=150 from top):
        // Blurred stripes average out near mid-gray with minimal adjacent pixel diff!
        let blurRowDiff = averageHorizontalDiff(in: outPixels, width: 400, xRange: 230..<290, y: 150)
        XCTAssertLessThan(blurRowDiff, 20, "Blurred brush region should smoothly blend 1px stripes")
    }

    func testAllArrowStylesRenderAndTranslateCleanly() throws {
        // 240x160 white canvas at 1x
        var whiteBytes = [UInt8](repeating: 255, count: 240 * 160 * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let base = try XCTUnwrap(
            CGContext(
                data: &whiteBytes,
                width: 240,
                height: 160,
                bitsPerComponent: 8,
                bytesPerRow: 240 * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        )

        var paintedCounts: [ArrowStyle: Int] = [:]
        for style in ArrowStyle.allCases {
            let item = AnnotationItem(
                kind: .arrow(
                    start: CGPoint(x: 30, y: 80),
                    end: CGPoint(x: 210, y: 80),
                    color: .red,
                    lineWidth: 4,
                    style: style
                )
            )
            // Verify translate preserves style
            let moved = item.translated(by: CGPoint(x: 10, y: -5))
            if case .arrow(let s, let e, _, _, let preservedStyle) = moved.kind {
                XCTAssertEqual(preservedStyle, style)
                XCTAssertEqual(s.x, 40, accuracy: 0.01)
                XCTAssertEqual(e.y, 75, accuracy: 0.01)
            } else {
                XCTFail("Expected arrow after translation")
            }

            let rendered = try XCTUnwrap(
                AnnotationRenderer.exportImage(
                    baseImage: base,
                    items: [item],
                    canvasPointSize: CGSize(width: 240, height: 160),
                    backingScale: 1.0,
                    mosaicEngine: nil
                )
            )
            let pixels = try extractRGBA(rendered)
            var redPixels = 0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                if pixels[i] > 200 && pixels[i + 1] < 120 {
                    redPixels += 1
                }
            }
            XCTAssertGreaterThan(redPixels, 120, "Arrow style \(style) should paint clearly")
            paintedCounts[style] = redPixels

            // Double-headed arrow must paint wide arrowhead pixels near BOTH start (x=36) and end (x=204)
            if style == .doubleHeaded {
                var startHeadHits = 0
                for y in 72...88 {
                    let p = pixel(in: pixels, width: 240, x: 38, y: y)
                    if p.r > 200 && p.g < 120 { startHeadHits += 1 }
                }
                XCTAssertGreaterThan(startHeadHits, 6, "Double-headed arrow should draw an arrowhead at the start too")
            }
        }

        // Dashed arrow should paint fewer shaft pixels than solid filled arrow
        XCTAssertLessThan(paintedCounts[.dashed] ?? 0, paintedCounts[.filled] ?? 0)
    }

    // MARK: - Pixel Test Helpers

    private func makeTestImage(width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { // y=0 is TOP row in CGContext bitmap memory
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let isRight = x >= width / 2
                let isBottom = y >= height / 2
                if !isRight && !isBottom {
                    bytes[idx] = 255; bytes[idx + 1] = 0; bytes[idx + 2] = 0; bytes[idx + 3] = 255
                } else if !isRight && isBottom {
                    bytes[idx] = 0; bytes[idx + 1] = 0; bytes[idx + 2] = 255; bytes[idx + 3] = 255
                } else {
                    let v: UInt8 = (x % 2 == 0) ? 0 : 255
                    bytes[idx] = v; bytes[idx + 1] = v; bytes[idx + 2] = v; bytes[idx + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let img = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw NSError(domain: "TestImage", code: 1)
        }
        return img
    }

    private func extractRGBA(_ image: CGImage) throws -> [UInt8] {
        let w = image.width
        let h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "ExtractRGBA", code: 1)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private func pixel(in buf: [UInt8], width: Int, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let idx = (y * width + x) * 4
        return (buf[idx], buf[idx + 1], buf[idx + 2], buf[idx + 3])
    }

    private func averageHorizontalDiff(in buf: [UInt8], width: Int, xRange: Range<Int>, y: Int) -> Double {
        var total = 0.0
        var count = 0
        for x in xRange.lowerBound..<(xRange.upperBound - 1) {
            let p1 = pixel(in: buf, width: width, x: x, y: y)
            let p2 = pixel(in: buf, width: width, x: x + 1, y: y)
            total += abs(Double(p1.r) - Double(p2.r))
            count += 1
        }
        return count > 0 ? total / Double(count) : 0
    }
}
