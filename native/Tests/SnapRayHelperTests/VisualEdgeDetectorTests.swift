import CoreGraphics
import SnapRayCore
import XCTest

final class VisualEdgeDetectorTests: XCTestCase {
    /// Builds a 400x300 synthetic screen buffer (AppKit coords: bottom-left origin) containing:
    /// - Light gray canvas background (242, 242, 245)
    /// - A crisp bordered control panel at AppKit rect (100, 80, width: 180, height: 110) -> x in [100, 280), y in [80, 190)
    ///   with a 1px dark border (110, 115, 125) and white interior (255, 255, 255)
    /// - A scattered noisy speckle block at AppKit x in [310, 380), y in [40, 120) to verify no false snaps.
    private func makeSyntheticDetector() -> VisualEdgeDetector {
        let w = 400
        let h = 300
        var rgba = [UInt8](repeating: 255, count: w * h * 4)

        func setPixel(appX x: Int, appY y: Int, r: UInt8, g: UInt8, b: UInt8) {
            guard x >= 0, x < w, y >= 0, y < h else { return }
            let row = h - 1 - y
            let idx = (row * w + x) * 4
            rgba[idx] = r; rgba[idx + 1] = g; rgba[idx + 2] = b; rgba[idx + 3] = 255
        }

        // Fill background
        for y in 0..<h {
            for x in 0..<w {
                setPixel(appX: x, appY: y, r: 242, g: 242, b: 245)
            }
        }

        // Bordered control box: x in 100..<280, y in 80..<190
        for y in 80..<190 {
            for x in 100..<280 {
                let isBorder = (x == 100 || x == 279 || y == 80 || y == 189)
                if isBorder {
                    setPixel(appX: x, appY: y, r: 110, g: 115, b: 125)
                } else {
                    setPixel(appX: x, appY: y, r: 255, g: 255, b: 255)
                }
            }
        }

        // Scattered sparse dots (not a straight border line)
        for y in 40..<120 {
            for x in 310..<380 {
                if (x * 7 + y * 13) % 19 == 0 {
                    setPixel(appX: x, appY: y, r: 40, g: 40, b: 40)
                }
            }
        }

        return VisualEdgeDetector(rgbaBytes: rgba, width: w, height: h)!
    }

    func testSnapsAllFourEdgesToBorderedControl() {
        let detector = makeSyntheticDetector()

        // Dragging right (maxX) near 276 (4pt left of 280) and top (maxY) near 186 (4pt below 190)
        let resTR = detector.snapRectEdges(
            CGRect(x: 100, y: 80, width: 176, height: 106),
            movingEdges: [.maxX, .maxY],
            searchRadius: 9.0
        )
        XCTAssertEqual(resTR.rect.maxX, 280, accuracy: 1.0)
        XCTAssertEqual(resTR.rect.maxY, 190, accuracy: 1.0)
        XCTAssertEqual(resTR.guides.count, 2)

        // Dragging left (minX) near 104 (4pt right of 100) and bottom (minY) near 85 (5pt above 80)
        let resBL = detector.snapRectEdges(
            CGRect(x: 104, y: 85, width: 176, height: 105),
            movingEdges: [.minX, .minY],
            searchRadius: 9.0
        )
        XCTAssertEqual(resBL.rect.minX, 100, accuracy: 1.0)
        XCTAssertEqual(resBL.rect.minY, 80, accuracy: 1.0)
        XCTAssertEqual(resBL.guides.count, 2)
    }

    func testDoesNotFalseSnapInFlatOrNoisyRegionsOrWhenDisabled() {
        let detector = makeSyntheticDetector()

        // Flat empty area far from box
        let flat = CGRect(x: 20, y: 20, width: 50, height: 40)
        let flatRes = detector.snapRectEdges(flat, movingEdges: [.maxX, .maxY], searchRadius: 9.0)
        XCTAssertEqual(flatRes.rect, flat)
        XCTAssertTrue(flatRes.guides.isEmpty)

        // Sparse noisy region
        let noisy = CGRect(x: 320, y: 50, width: 45, height: 55)
        let noisyRes = detector.snapRectEdges(noisy, movingEdges: [.maxX, .maxY], searchRadius: 9.0)
        XCTAssertEqual(noisyRes.rect, noisy)
        XCTAssertTrue(noisyRes.guides.isEmpty)

        // Disabled near bordered control
        let near = CGRect(x: 100, y: 80, width: 177, height: 107)
        let disabledRes = detector.snapRectEdges(near, movingEdges: [.maxX, .maxY], searchRadius: 9.0, disabled: true)
        XCTAssertEqual(disabledRes.rect, near)
        XCTAssertTrue(disabledRes.guides.isEmpty)
    }

    func testSnapAnchorPointLocksOntoBorderedControlCorner() {
        let detector = makeSyntheticDetector()
        // Starting manual drag 3pt off top-left corner (100, 190) of the bordered control
        let snapped = detector.snapAnchorPoint(CGPoint(x: 103, y: 187), searchRadius: 6.0)
        XCTAssertEqual(snapped.x, 100, accuracy: 1.0)
        XCTAssertEqual(snapped.y, 190, accuracy: 1.0)
    }

    /// Regression test modeling the exact geometry & subtle contrast of a short rounded-corner chat bubble
    /// on 2x Retina: white background (255), white interior (255), 1-physical-pixel rgb(230) hairline border,
    /// large ~13pt rounded corners eating ~40% of the short vertical edges, and dark text rows inside.
    func testSnapsLeftAndRightEdgesOfShortRoundedCornerSubtleHairlineCard() throws {
        let logW = 512
        let logH = 120
        let pxW = logW * 2
        let pxH = logH * 2

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to allocate test CGContext")
            return
        }

        // Pure white background
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))

        // Rounded card at logical (20, 26, width: 472, height: 67) -> physical (40, 52, 944, 134), cornerRadius = 13pt (26px)
        let cardPx = CGRect(x: 40, y: 52, width: 944, height: 134)
        let cardPath = RoundedCornerMask.continuousPath(in: cardPx, cornerRadius: 26)
        ctx.addPath(cardPath)
        ctx.setStrokeColor(CGColor(red: 230.0 / 255.0, green: 230.0 / 255.0, blue: 230.0 / 255.0, alpha: 1))
        ctx.setLineWidth(1.5)
        ctx.strokePath()

        // Add realistic dark text-like glyphs inside the bubble (3 lines) to verify interior text doesn't false-snap
        ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        for lineIdx in 0..<3 {
            let yPx = 152 - lineIdx * 36
            for glyph in 0..<24 {
                ctx.fill(CGRect(x: 80 + glyph * 34, y: yPx, width: 16, height: 18))
            }
        }

        let image = try XCTUnwrap(ctx.makeImage())
        let detector = try XCTUnwrap(VisualEdgeDetector(image: image, logicalSize: CGSize(width: logW, height: logH)))

        // 1. Left & right edge snapping when dragged height matches card height (26...93)
        let leftRes = detector.snapRectEdges(
            CGRect(x: 24, y: 26, width: 460, height: 67),
            movingEdges: [.minX],
            searchRadius: 10.0
        )
        XCTAssertEqual(leftRes.rect.minX, 20.0, accuracy: 1.5, "Left subtle rounded border should snap accurately")
        XCTAssertFalse(leftRes.guides.isEmpty)

        let rightRes = detector.snapRectEdges(
            CGRect(x: 20, y: 26, width: 468, height: 67), // maxX = 488 (4pt inside 492)
            movingEdges: [.maxX],
            searchRadius: 10.0
        )
        XCTAssertEqual(rightRes.rect.maxX, 492.0, accuracy: 1.5, "Right subtle rounded border should snap accurately")
        XCTAssertFalse(rightRes.guides.isEmpty)

        // 2. Left & right edge snapping STILL works when dragged box is 16pt taller than the bubble (y: 18...101)
        let tallRightRes = detector.snapRectEdges(
            CGRect(x: 20, y: 18, width: 477, height: 83), // maxX = 497 (5pt outside 492)
            movingEdges: [.maxX],
            searchRadius: 10.0
        )
        XCTAssertEqual(tallRightRes.rect.maxX, 492.0, accuracy: 1.5, "Right border should snap even when drag span extends past rounded corners")

        let tallLeftRes = detector.snapRectEdges(
            CGRect(x: 15, y: 18, width: 477, height: 83), // minX = 15 (5pt outside 20)
            movingEdges: [.minX],
            searchRadius: 10.0
        )
        XCTAssertEqual(tallLeftRes.rect.minX, 20.0, accuracy: 1.5, "Left border should snap even when drag span extends past rounded corners")

        // 3. Top & bottom edges still snap accurately
        let tbRes = detector.snapRectEdges(
            CGRect(x: 20, y: 30, width: 472, height: 59), // minY=30 (4pt above 26), maxY=89 (4pt below 93)
            movingEdges: [.minY, .maxY],
            searchRadius: 10.0
        )
        XCTAssertEqual(tbRes.rect.minY, 26.0, accuracy: 1.5)
        XCTAssertEqual(tbRes.rect.maxY, 93.0, accuracy: 1.5)
    }
}
