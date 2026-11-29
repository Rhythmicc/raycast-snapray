import CoreGraphics
import Foundation
import SwiftUI

public enum CaptureTargetKind: Equatable {
    case custom
    case element
    case window(windowID: UInt32)
    case screen
}

public enum RoundedCornerMask {
    /// Returns macOS standard continuous window corner radius (in points) for the given OS major version:
    /// macOS 27+: 20pt, macOS 26 (Tahoe): 26pt, macOS 15 and earlier: 10pt.
    public static func defaultMacOSWindowRadius(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> CGFloat {
        if osMajorVersion >= 27 {
            return 20.0
        } else if osMajorVersion == 26 {
            return 26.0
        } else {
            return 10.0
        }
    }

    /// Returns macOS continuous corner radius (in points) for full-screen captures.
    public static func defaultMacOSScreenRadius(
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> CGFloat {
        osMajorVersion >= 26 ? 18.0 : 12.0
    }

    /// Generates Apple's native continuous squircle rounded-rectangle `CGPath`.
    public static func continuousPath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        guard rect.width > 0, rect.height > 0 else {
            return CGPath(rect: rect, transform: nil)
        }
        let maxRadius = min(rect.width, rect.height) * 0.5
        let clamped = min(max(0, cornerRadius), maxRadius)
        guard clamped > 0.5 else {
            return CGPath(rect: rect, transform: nil)
        }
        return RoundedRectangle(cornerRadius: clamped, style: .continuous).path(in: rect).cgPath
    }

    /// Measures the actual corner radius (in logical points) from a single-window capture's alpha channel.
    /// Scans the top-left corner along row `y = 0` and column `x = 0` until opaque pixels (`alpha >= 200`) begin.
    /// Returns `nil` if the window appears square/opaque or outside the plausible macOS corner radius range (`4...38 pt`).
    public static func measureCornerRadiusFromAlpha(
        cgImage: CGImage,
        backingScale: CGFloat
    ) -> CGFloat? {
        let scale = max(1.0, backingScale)
        let width = cgImage.width
        let height = cgImage.height
        guard width >= 20, height >= 20 else { return nil }

        let sampleSize = min(width, height, Int(ceil(48.0 * scale)))
        guard sampleSize >= 8 else { return nil }

        // Render top-left `sampleSize x sampleSize` patch into RGBA8888 to inspect alpha reliably.
        guard let patch = cgImage.cropping(to: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize)) else {
            return nil
        }

        var rgba = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(patch, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        // Top-left corner pixel must actually be transparent, and interior bottom-right of patch must be opaque
        let topLeftAlpha = rgba[3]
        let interiorAlpha = rgba[(sampleSize * sampleSize - 1) * 4 + 3]
        guard topLeftAlpha < 40, interiorAlpha >= 240 else { return nil }

        // Integrate sub-pixel transparent corner cutout area in logical pt^2.
        // For Apple's continuous squircle (`RoundedRectangle(style: .continuous)`),
        // the corner cutout area scales accurately as ~0.184 * R^2.
        var transparentPixelUnits: Double = 0.0
        for i in stride(from: 3, to: rgba.count, by: 4) {
            let a = rgba[i]
            if a < 255 {
                transparentPixelUnits += Double(255 - Int(a)) / 255.0
            }
        }
        let areaInPtSq = transparentPixelUnits / Double(scale * scale)
        guard areaInPtSq >= 2.5 else { return nil }

        // Verify corner symmetry along top edge vs left edge (avoiding false positives from transparent titlebars)
        var topTransparent = 0
        for x in 0..<sampleSize where rgba[(0 * sampleSize + x) * 4 + 3] < 200 {
            topTransparent += 1
        }
        var leftTransparent = 0
        for y in 0..<sampleSize where rgba[(y * sampleSize + 0) * 4 + 3] < 200 {
            leftTransparent += 1
        }
        guard topTransparent < sampleSize,
              leftTransparent < sampleSize,
              abs(CGFloat(topTransparent - leftTransparent) / scale) <= 6.0 else {
            return nil
        }

        let estimatedRadius = CGFloat(sqrt(areaInPtSq / 0.184))
        guard estimatedRadius >= 4.0 && estimatedRadius <= 38.0 else { return nil }
        return round(estimatedRadius)
    }
}
