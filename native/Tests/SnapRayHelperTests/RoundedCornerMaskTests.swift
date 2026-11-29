import CoreGraphics
import SnapRayCore
import XCTest

final class RoundedCornerMaskTests: XCTestCase {
    func testOSVersionDefaultCornerRadii() {
        XCTAssertEqual(RoundedCornerMask.defaultMacOSWindowRadius(osMajorVersion: 27), 20.0)
        XCTAssertEqual(RoundedCornerMask.defaultMacOSWindowRadius(osMajorVersion: 26), 26.0)
        XCTAssertEqual(RoundedCornerMask.defaultMacOSWindowRadius(osMajorVersion: 15), 10.0)

        XCTAssertEqual(RoundedCornerMask.defaultMacOSScreenRadius(osMajorVersion: 27), 18.0)
        XCTAssertEqual(RoundedCornerMask.defaultMacOSScreenRadius(osMajorVersion: 15), 12.0)
    }

    func testExportImageWithRoundedCornersProducesTransparentCornersAndClipsAnnotations() throws {
        // 200x140 point image at 2x Retina -> 400x280 pixels, solid opaque red
        let base = try makeSolidImage(width: 400, height: 280, r: 220, g: 40, b: 60)

        // Add a green rectangle right at the corner (0,0)-(40,40) to verify annotations are clipped inside the rounded mask too
        let cornerRect = AnnotationItem(kind: .mosaicRect(rect: CGRect(x: 0, y: 0, width: 40, height: 40), style: .solid, intensity: 10, color: .green))

        guard let exported = AnnotationRenderer.exportImage(
            baseImage: base,
            items: [cornerRect],
            canvasPointSize: CGSize(width: 200, height: 140),
            backingScale: 2.0,
            mosaicEngine: nil,
            cornerRadius: 20.0
        ) else {
            XCTFail("exportImage returned nil")
            return
        }

        XCTAssertEqual(exported.width, 400)
        XCTAssertEqual(exported.height, 280)

        let pixels = try extractRGBA(exported)

        // All 4 extreme outer corner pixels must be completely transparent (alpha == 0)
        XCTAssertEqual(alpha(in: pixels, width: 400, x: 0, y: 0), 0, "Top-left corner should be transparent")
        XCTAssertEqual(alpha(in: pixels, width: 400, x: 399, y: 0), 0, "Top-right corner should be transparent")
        XCTAssertEqual(alpha(in: pixels, width: 400, x: 0, y: 279), 0, "Bottom-left corner should be transparent")
        XCTAssertEqual(alpha(in: pixels, width: 400, x: 399, y: 279), 0, "Bottom-right corner should be transparent")

        // Center pixel must remain fully opaque
        XCTAssertEqual(alpha(in: pixels, width: 400, x: 200, y: 140), 255, "Interior center must be opaque")
    }

    func testMeasureCornerRadiusFromAlphaDetects20pt10ptAndSquare() throws {
        let base = try makeSolidImage(width: 400, height: 280, r: 50, g: 120, b: 220)

        // Opaque square window -> nil
        XCTAssertNil(RoundedCornerMask.measureCornerRadiusFromAlpha(cgImage: base, backingScale: 2.0))

        // 20pt continuous rounded window at 2x Retina
        let rounded20 = try XCTUnwrap(
            AnnotationRenderer.exportImage(
                baseImage: base,
                items: [],
                canvasPointSize: CGSize(width: 200, height: 140),
                backingScale: 2.0,
                mosaicEngine: nil,
                cornerRadius: 20.0
            )
        )
        let measured20 = try XCTUnwrap(RoundedCornerMask.measureCornerRadiusFromAlpha(cgImage: rounded20, backingScale: 2.0))
        XCTAssertEqual(measured20, 20.0, accuracy: 2.5)

        // 10pt continuous rounded window at 2x Retina
        let rounded10 = try XCTUnwrap(
            AnnotationRenderer.exportImage(
                baseImage: base,
                items: [],
                canvasPointSize: CGSize(width: 200, height: 140),
                backingScale: 2.0,
                mosaicEngine: nil,
                cornerRadius: 10.0
            )
        )
        let measured10 = try XCTUnwrap(RoundedCornerMask.measureCornerRadiusFromAlpha(cgImage: rounded10, backingScale: 2.0))
        XCTAssertEqual(measured10, 10.0, accuracy: 2.0)
    }

    // MARK: - Helpers

    private func makeSolidImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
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
            throw NSError(domain: "RoundedCornerMaskTests", code: 1)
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
            throw NSError(domain: "RoundedCornerMaskTests", code: 2)
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private func alpha(in buf: [UInt8], width: Int, x: Int, y: Int) -> UInt8 {
        buf[(y * width + x) * 4 + 3]
    }
}
