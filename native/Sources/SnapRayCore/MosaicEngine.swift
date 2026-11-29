import CoreGraphics
import CoreImage
import Foundation

public final class MosaicEngine {
    private struct CacheKey: Hashable {
        let style: MosaicStyle
        let intensityBucket: Int
    }

    public let baseImage: CGImage
    public let backingScale: CGFloat

    private let ciContext: CIContext
    private var cache: [CacheKey: CGImage] = [:]
    private let lock = NSLock()

    public init(baseImage: CGImage, backingScale: CGFloat = 1.0) {
        self.baseImage = baseImage
        self.backingScale = max(1.0, backingScale)
        self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
    }

    public func filteredImage(for style: MosaicStyle, intensity: CGFloat) -> CGImage? {
        guard style != .solid else { return nil }

        let bucket = max(1, Int(round(intensity)))
        let key = CacheKey(style: style, intensityBucket: bucket)

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let ciInput = CIImage(cgImage: baseImage)
        let extent = ciInput.extent
        let clamped = ciInput.clampedToExtent()
        let outputCI: CIImage?

        switch style {
        case .pixelate:
            let pixelScale = max(6.0, CGFloat(bucket) * backingScale)
            let filter = CIFilter(name: "CIPixellate")
            filter?.setValue(clamped, forKey: kCIInputImageKey)
            filter?.setValue(pixelScale, forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
            outputCI = filter?.outputImage?.cropped(to: extent)

        case .blur:
            let radius = max(4.0, CGFloat(bucket) * 0.75 * backingScale)
            let filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(clamped, forKey: kCIInputImageKey)
            filter?.setValue(radius, forKey: kCIInputRadiusKey)
            outputCI = filter?.outputImage?.cropped(to: extent)

        case .solid:
            outputCI = nil
        }

        guard let renderedCI = outputCI,
              let cgOut = ciContext.createCGImage(renderedCI, from: extent) else {
            return nil
        }

        lock.lock()
        if cache.count > 12 {
            cache.removeAll()
        }
        cache[key] = cgOut
        lock.unlock()

        return cgOut
    }
}
