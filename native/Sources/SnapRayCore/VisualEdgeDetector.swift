import CoreGraphics
import Foundation

/// Native-resolution pixel-border detector for magnetic snapping to visually bordered controls,
/// rounded-corner cards/bubbles, subtle 1px Retina hairlines, panels, and split-view dividers.
public final class VisualEdgeDetector {
    public let width: Int          // logical width in points (rounded)
    public let height: Int         // logical height in points (rounded)
    public let pixelWidth: Int     // backing pixel width
    public let pixelHeight: Int    // backing pixel height
    public let scaleX: CGFloat
    public let scaleY: CGFloat

    private let bytesPerRow: Int
    private let pixelData: Data    // Top-down 32bpp where byte offsets 0,1,2 are color channels (RGB or BGR) and 3 is alpha

    public init?(image: CGImage, logicalSize: CGSize) {
        let logW = max(4.0, logicalSize.width)
        let logH = max(4.0, logicalSize.height)
        let pw = image.width
        let ph = image.height
        guard pw >= 4, ph >= 4 else { return nil }

        // Check if we can read the native 32bpp CGImage buffer zero-copy (alpha at byte index 3: RGBA or little-endian BGRA)
        let alphaInfo = image.alphaInfo
        let byteOrder = image.byteOrderInfo
        let isAlphaAtByte3 =
            (alphaInfo == .premultipliedLast || alphaInfo == .last || alphaInfo == .noneSkipLast)
            || ((alphaInfo == .premultipliedFirst || alphaInfo == .first || alphaInfo == .noneSkipFirst) && byteOrder == .order32Little)

        if image.bitsPerPixel == 32,
           image.bitsPerComponent == 8,
           isAlphaAtByte3,
           let cfData = image.dataProvider?.data,
           CFDataGetLength(cfData) >= ph * image.bytesPerRow {
            self.pixelData = cfData as Data
            self.bytesPerRow = image.bytesPerRow
        } else {
            // Layout-safe native-resolution RGBA8888 copy (preserves full Retina 1px hairlines!)
            let bpr = pw * 4
            var buffer = Data(count: ph * bpr)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let rendered: Bool = buffer.withUnsafeMutableBytes { rawBuf in
                guard let basePtr = rawBuf.baseAddress,
                      let ctx = CGContext(
                        data: basePtr,
                        width: pw,
                        height: ph,
                        bitsPerComponent: 8,
                        bytesPerRow: bpr,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else {
                    return false
                }
                ctx.interpolationQuality = .none
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: pw, height: ph))
                return true
            }
            guard rendered else { return nil }
            self.pixelData = buffer
            self.bytesPerRow = bpr
        }

        self.pixelWidth = pw
        self.pixelHeight = ph
        self.width = Int(round(logW))
        self.height = Int(round(logH))
        self.scaleX = CGFloat(pw) / logW
        self.scaleY = CGFloat(ph) / logH
    }

    /// Direct initializer for deterministic unit tests.
    /// `rgbaBytes` must be top-down RGBA8888 (`width * height * 4` bytes where `width`/`height` are pixel dimensions).
    public init?(rgbaBytes: [UInt8], width: Int, height: Int, scale: CGFloat = 1.0) {
        let safeScale = max(1.0, scale)
        guard width >= 4, height >= 4, rgbaBytes.count == width * height * 4 else { return nil }
        self.pixelWidth = width
        self.pixelHeight = height
        self.width = Int(round(CGFloat(width) / safeScale))
        self.height = Int(round(CGFloat(height) / safeScale))
        self.scaleX = safeScale
        self.scaleY = safeScale
        self.bytesPerRow = width * 4
        self.pixelData = Data(rgbaBytes)
    }

    /// Snaps the active moving edge(s) of `rect` (in AppKit view-local points: origin bottom-left)
    /// against straight visual borders — including subtle 1px Retina hairlines on rounded-corner cards/pills.
    public func snapRectEdges(
        _ rect: CGRect,
        movingEdges: MovingEdges,
        skipVertical: Bool = false,
        skipHorizontal: Bool = false,
        searchRadius: CGFloat = 10.0,
        disabled: Bool = false
    ) -> SnapResult {
        guard !disabled, searchRadius >= 1 else {
            return SnapResult(rect: rect, guides: [])
        }

        var minX = rect.minX
        var maxX = rect.maxX
        var minY = rect.minY
        var maxY = rect.maxY
        var guides: [GuideLine] = []

        if !skipVertical {
            if movingEdges.contains(.minX) {
                if let match = findVerticalBorder(near: minX, appKitYMin: minY, appKitYMax: maxY, searchRadius: searchRadius, preferOuterLeft: true),
                   maxX - match.coord >= 8 {
                    minX = match.coord
                    guides.append(.vertical(x: match.coord, minY: min(match.spanMin, minY), maxY: max(match.spanMax, maxY)))
                }
            }
            if movingEdges.contains(.maxX) {
                if let match = findVerticalBorder(near: maxX, appKitYMin: minY, appKitYMax: maxY, searchRadius: searchRadius, preferOuterLeft: false),
                   match.coord - minX >= 8 {
                    maxX = match.coord
                    guides.append(.vertical(x: match.coord, minY: min(match.spanMin, minY), maxY: max(match.spanMax, maxY)))
                }
            }
        }

        if !skipHorizontal {
            if movingEdges.contains(.minY) {
                if let match = findHorizontalBorder(near: minY, appKitXMin: minX, appKitXMax: maxX, searchRadius: searchRadius, preferOuterBottom: true),
                   maxY - match.coord >= 8 {
                    minY = match.coord
                    guides.append(.horizontal(y: match.coord, minX: min(match.spanMin, minX), maxX: max(match.spanMax, maxX)))
                }
            }
            if movingEdges.contains(.maxY) {
                if let match = findHorizontalBorder(near: maxY, appKitXMin: minX, appKitXMax: maxX, searchRadius: searchRadius, preferOuterBottom: false),
                   match.coord - minY >= 8 {
                    maxY = match.coord
                    guides.append(.horizontal(y: match.coord, minX: min(match.spanMin, minX), maxX: max(match.spanMax, maxX)))
                }
            }
        }

        let snapped = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        return SnapResult(rect: snapped, guides: guides)
    }

    /// Gently snaps a manual drag starting anchor point (AppKit coords) onto a nearby visual border corner/edge.
    public func snapAnchorPoint(_ point: CGPoint, searchRadius: CGFloat = 7.0) -> CGPoint {
        guard searchRadius >= 1 else { return point }
        var x = point.x
        var y = point.y
        let span: CGFloat = 34.0
        let maxH = CGFloat(height)
        let maxW = CGFloat(width)

        let vDown = findVerticalBorder(
            near: point.x,
            appKitYMin: max(0, point.y - span),
            appKitYMax: min(maxH, point.y),
            searchRadius: searchRadius,
            preferOuterLeft: true
        )
        let vUp = findVerticalBorder(
            near: point.x,
            appKitYMin: max(0, point.y),
            appKitYMax: min(maxH, point.y + span),
            searchRadius: searchRadius,
            preferOuterLeft: true
        )
        if let bestV = [vDown, vUp].compactMap({ $0 }).max(by: { $0.score < $1.score }) {
            x = bestV.coord
        }

        let hRight = findHorizontalBorder(
            near: point.y,
            appKitXMin: max(0, point.x),
            appKitXMax: min(maxW, point.x + span),
            searchRadius: searchRadius,
            preferOuterBottom: false
        )
        let hLeft = findHorizontalBorder(
            near: point.y,
            appKitXMin: max(0, point.x - span),
            appKitXMax: min(maxW, point.x),
            searchRadius: searchRadius,
            preferOuterBottom: false
        )
        if let bestH = [hRight, hLeft].compactMap({ $0 }).max(by: { $0.score < $1.score }) {
            y = bestH.coord
        }
        return CGPoint(x: x, y: y)
    }

    // MARK: - Native-Resolution 1D Step + Hairline Ridge Scanners

    private struct BorderMatch {
        let coord: CGFloat   // logical points
        let score: Double
        let spanMin: CGFloat // logical points
        let spanMax: CGFloat // logical points
    }

    private struct LineCandidate {
        let pxCoord: Int
        let hitMeanDiff: Double
        let coverage: Double
        let longestRunFraction: Double
        let isHairlineRidge: Bool
    }

    private func findVerticalBorder(
        near targetXPoints: CGFloat,
        appKitYMin: CGFloat,
        appKitYMax: CGFloat,
        searchRadius: CGFloat,
        preferOuterLeft: Bool
    ) -> BorderMatch? {
        let targetPx = targetXPoints * scaleX
        let radiusPx = Int(ceil(searchRadius * scaleX))
        let centerCol = Int(round(targetPx))
        let startCol = max(2, centerCol - radiusPx)
        let endCol = min(pixelWidth - 3, centerCol + radiusPx)
        guard startCol <= endCol else { return nil }

        let spanPoints = appKitYMax - appKitYMin
        let sampleYMinPt: CGFloat
        let sampleYMaxPt: CGFloat
        if spanPoints >= 48 {
            sampleYMinPt = max(0, appKitYMin + 2)
            sampleYMaxPt = min(CGFloat(height), appKitYMax - 2)
        } else if spanPoints >= 18 {
            sampleYMinPt = max(0, appKitYMin)
            sampleYMaxPt = min(CGFloat(height), appKitYMax)
        } else {
            let mid = (appKitYMin + appKitYMax) * 0.5
            sampleYMinPt = max(0, mid - 16)
            sampleYMaxPt = min(CGFloat(height), mid + 16)
        }
        let effectiveSpanPt = sampleYMaxPt - sampleYMinPt
        guard effectiveSpanPt >= 6 else { return nil }

        let sampleCount = min(64, max(16, Int(round(effectiveSpanPt * 1.2))))
        var sampleRows: [Int] = []
        sampleRows.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let t = sampleCount == 1 ? 0.5 : CGFloat(i) / CGFloat(sampleCount - 1)
            let appYPt = sampleYMinPt + t * effectiveSpanPt
            let row = max(0, min(pixelHeight - 1, pixelHeight - 1 - Int(round(appYPt * scaleY))))
            sampleRows.append(row)
        }

        let hitThreshold = 12
        var candidates: [LineCandidate] = []
        candidates.reserveCapacity(endCol - startCol + 1)

        pixelData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

            for col in startCol...endCol {
                var strongHits = 0
                var strongSum = 0.0
                var ridgeHits = 0
                var curRun = 0
                var gapBudget = 0
                var longestRun = 0

                for row in sampleRows {
                    let step = pixelDiff(base, x1: col - 1, y1: row, x2: col, y2: row)
                    let left2 = pixelDiff(base, x1: col - 2, y1: row, x2: col, y2: row)
                    let right2 = pixelDiff(base, x1: col + 2, y1: row, x2: col, y2: row)
                    let ridge = min(left2, right2)
                    let strength = max(step, ridge)

                    if strength >= hitThreshold {
                        strongHits += 1
                        strongSum += Double(strength)
                        if ridge >= hitThreshold && ridge >= step {
                            ridgeHits += 1
                        }
                        curRun += 1
                        gapBudget = 1
                        if curRun > longestRun { longestRun = curRun }
                    } else if curRun > 0 && gapBudget > 0 {
                        gapBudget -= 1
                    } else {
                        curRun = 0
                    }
                }

                guard strongHits > 0 else { continue }
                let coverage = Double(strongHits) / Double(sampleCount)
                let hitMean = strongSum / Double(strongHits)
                let runFraction = Double(longestRun) / Double(sampleCount)
                let runPoints = runFraction * Double(effectiveSpanPt)

                let qualifies = hitMean >= 12.0 && (
                    coverage >= 0.45 || (runFraction >= 0.30 && runPoints >= 16.0)
                )
                if qualifies {
                    candidates.append(
                        LineCandidate(
                            pxCoord: col,
                            hitMeanDiff: hitMean,
                            coverage: coverage,
                            longestRunFraction: runFraction,
                            isHairlineRidge: ridgeHits > strongHits / 2
                        )
                    )
                }
            }
        }

        guard !candidates.isEmpty else { return nil }

        let qualifiedCols = Set(candidates.map(\.pxCoord))
        var best: (cand: LineCandidate, score: Double)?

        for c in candidates {
            let distPt = abs(CGFloat(c.pxCoord) / scaleX - targetXPoints)
            guard distPt <= searchRadius + 0.5 else { continue }

            var bonus = 0.0
            if c.isHairlineRidge {
                bonus += 10.0
            } else if preferOuterLeft {
                if qualifiedCols.contains(c.pxCoord + 1) && !qualifiedCols.contains(c.pxCoord - 1) {
                    bonus += 16.0
                }
            } else {
                if qualifiedCols.contains(c.pxCoord - 1) && !qualifiedCols.contains(c.pxCoord + 1) {
                    bonus += 16.0
                }
            }

            let continuity = 0.65 * c.longestRunFraction + 0.35 * c.coverage
            let score = c.hitMeanDiff * continuity + bonus - Double(distPt) * 2.0
            if best == nil || score > best!.score {
                best = (c, score)
            }
        }

        guard let winner = best else { return nil }
        // For a 1px hairline ridge at pixel `col`, snap slightly outward so the hairline border stays inside the selection.
        var adjustedPx = winner.cand.pxCoord
        if winner.cand.isHairlineRidge {
            adjustedPx = preferOuterLeft ? max(0, adjustedPx - 1) : min(pixelWidth, adjustedPx + 2)
        }
        let snappedPt = round((CGFloat(adjustedPx) / scaleX) * 2.0) / 2.0
        let (tracedMinY, tracedMaxY) = traceVerticalExtent(col: winner.cand.pxCoord, seedAppKitYMin: sampleYMinPt, seedAppKitYMax: sampleYMaxPt)
        return BorderMatch(coord: snappedPt, score: winner.score, spanMin: tracedMinY, spanMax: tracedMaxY)
    }

    private func findHorizontalBorder(
        near targetYPoints: CGFloat,
        appKitXMin: CGFloat,
        appKitXMax: CGFloat,
        searchRadius: CGFloat,
        preferOuterBottom: Bool
    ) -> BorderMatch? {
        let targetAppYPx = targetYPoints * scaleY
        let radiusPx = Int(ceil(searchRadius * scaleY))
        let centerAppYPx = Int(round(targetAppYPx))
        let startAppYPx = max(2, centerAppYPx - radiusPx)
        let endAppYPx = min(pixelHeight - 3, centerAppYPx + radiusPx)
        guard startAppYPx <= endAppYPx else { return nil }

        let spanPoints = appKitXMax - appKitXMin
        let sampleXMinPt: CGFloat
        let sampleXMaxPt: CGFloat
        if spanPoints >= 48 {
            sampleXMinPt = max(0, appKitXMin + 2)
            sampleXMaxPt = min(CGFloat(width), appKitXMax - 2)
        } else if spanPoints >= 18 {
            sampleXMinPt = max(0, appKitXMin)
            sampleXMaxPt = min(CGFloat(width), appKitXMax)
        } else {
            let mid = (appKitXMin + appKitXMax) * 0.5
            sampleXMinPt = max(0, mid - 16)
            sampleXMaxPt = min(CGFloat(width), mid + 16)
        }
        let effectiveSpanPt = sampleXMaxPt - sampleXMinPt
        guard effectiveSpanPt >= 6 else { return nil }

        let sampleCount = min(64, max(16, Int(round(effectiveSpanPt * 1.2))))
        var sampleCols: [Int] = []
        sampleCols.reserveCapacity(sampleCount)
        for i in 0..<sampleCount {
            let t = sampleCount == 1 ? 0.5 : CGFloat(i) / CGFloat(sampleCount - 1)
            let xPt = sampleXMinPt + t * effectiveSpanPt
            let col = max(0, min(pixelWidth - 1, Int(round(xPt * scaleX))))
            sampleCols.append(col)
        }

        let hitThreshold = 12
        var candidates: [LineCandidate] = []
        candidates.reserveCapacity(endAppYPx - startAppYPx + 1)

        pixelData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

            for appYPx in startAppYPx...endAppYPx {
                // Boundary `appYPx` separates top-down row `rowAbove` (immediately above) and `rowBelow` (immediately below)
                let rowBelow = pixelHeight - appYPx
                let rowAbove = rowBelow - 1
                guard rowAbove >= 2 && rowBelow < pixelHeight - 2 else { continue }

                var strongHits = 0
                var strongSum = 0.0
                var ridgeHits = 0
                var curRun = 0
                var gapBudget = 0
                var longestRun = 0

                for col in sampleCols {
                    let step = pixelDiff(base, x1: col, y1: rowAbove, x2: col, y2: rowBelow)
                    let up2 = pixelDiff(base, x1: col, y1: rowAbove - 2, x2: col, y2: rowAbove)
                    let down2 = pixelDiff(base, x1: col, y1: rowAbove + 2, x2: col, y2: rowAbove)
                    let ridge = min(up2, down2)
                    let strength = max(step, ridge)

                    if strength >= hitThreshold {
                        strongHits += 1
                        strongSum += Double(strength)
                        if ridge >= hitThreshold && ridge >= step {
                            ridgeHits += 1
                        }
                        curRun += 1
                        gapBudget = 1
                        if curRun > longestRun { longestRun = curRun }
                    } else if curRun > 0 && gapBudget > 0 {
                        gapBudget -= 1
                    } else {
                        curRun = 0
                    }
                }

                guard strongHits > 0 else { continue }
                let coverage = Double(strongHits) / Double(sampleCount)
                let hitMean = strongSum / Double(strongHits)
                let runFraction = Double(longestRun) / Double(sampleCount)
                let runPoints = runFraction * Double(effectiveSpanPt)

                let qualifies = hitMean >= 12.0 && (
                    coverage >= 0.45 || (runFraction >= 0.30 && runPoints >= 16.0)
                )
                if qualifies {
                    candidates.append(
                        LineCandidate(
                            pxCoord: appYPx,
                            hitMeanDiff: hitMean,
                            coverage: coverage,
                            longestRunFraction: runFraction,
                            isHairlineRidge: ridgeHits > strongHits / 2
                        )
                    )
                }
            }
        }

        guard !candidates.isEmpty else { return nil }

        let qualifiedYs = Set(candidates.map(\.pxCoord))
        var best: (cand: LineCandidate, score: Double)?

        for c in candidates {
            let distPt = abs(CGFloat(c.pxCoord) / scaleY - targetYPoints)
            guard distPt <= searchRadius + 0.5 else { continue }

            var bonus = 0.0
            if c.isHairlineRidge {
                bonus += 10.0
            } else if preferOuterBottom {
                if qualifiedYs.contains(c.pxCoord + 1) && !qualifiedYs.contains(c.pxCoord - 1) {
                    bonus += 16.0
                }
            } else {
                if qualifiedYs.contains(c.pxCoord - 1) && !qualifiedYs.contains(c.pxCoord + 1) {
                    bonus += 16.0
                }
            }

            let continuity = 0.65 * c.longestRunFraction + 0.35 * c.coverage
            let score = c.hitMeanDiff * continuity + bonus - Double(distPt) * 2.0
            if best == nil || score > best!.score {
                best = (c, score)
            }
        }

        guard let winner = best else { return nil }
        var adjustedPx = winner.cand.pxCoord
        if winner.cand.isHairlineRidge {
            adjustedPx = preferOuterBottom ? max(0, adjustedPx - 1) : min(pixelHeight, adjustedPx + 2)
        }
        let snappedPt = round((CGFloat(adjustedPx) / scaleY) * 2.0) / 2.0
        let (tracedMinX, tracedMaxX) = traceHorizontalExtent(appYPx: winner.cand.pxCoord, seedXMin: sampleXMinPt, seedXMax: sampleXMaxPt)
        return BorderMatch(coord: snappedPt, score: winner.score, spanMin: tracedMinX, spanMax: tracedMaxX)
    }

    private func traceVerticalExtent(col: Int, seedAppKitYMin: CGFloat, seedAppKitYMax: CGFloat) -> (CGFloat, CGFloat) {
        var minYPx = Int(floor(seedAppKitYMin * scaleY))
        var maxYPx = Int(ceil(seedAppKitYMax * scaleY))

        pixelData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let c = max(2, min(pixelWidth - 3, col))
            let stepPx = max(1, Int(round(scaleY)))

            var miss = 0
            var y = minYPx - stepPx
            while y >= 0 && miss < 4 {
                let row = max(0, min(pixelHeight - 1, pixelHeight - 1 - y))
                let s = max(
                    pixelDiff(base, x1: c - 1, y1: row, x2: c, y2: row),
                    min(pixelDiff(base, x1: c - 2, y1: row, x2: c, y2: row), pixelDiff(base, x1: c + 2, y1: row, x2: c, y2: row))
                )
                if s >= 10 {
                    minYPx = y
                    miss = 0
                } else {
                    miss += 1
                }
                y -= stepPx
            }

            miss = 0
            y = maxYPx + stepPx
            while y < pixelHeight && miss < 4 {
                let row = max(0, min(pixelHeight - 1, pixelHeight - 1 - y))
                let s = max(
                    pixelDiff(base, x1: c - 1, y1: row, x2: c, y2: row),
                    min(pixelDiff(base, x1: c - 2, y1: row, x2: c, y2: row), pixelDiff(base, x1: c + 2, y1: row, x2: c, y2: row))
                )
                if s >= 10 {
                    maxYPx = y
                    miss = 0
                } else {
                    miss += 1
                }
                y += stepPx
            }
        }
        return (CGFloat(minYPx) / scaleY, CGFloat(maxYPx) / scaleY)
    }

    private func traceHorizontalExtent(appYPx: Int, seedXMin: CGFloat, seedXMax: CGFloat) -> (CGFloat, CGFloat) {
        let rowBelow = pixelHeight - appYPx
        let rowAbove = rowBelow - 1
        guard rowAbove >= 2 && rowBelow < pixelHeight - 2 else { return (seedXMin, seedXMax) }

        var minXPx = Int(floor(seedXMin * scaleX))
        var maxXPx = Int(ceil(seedXMax * scaleX))

        pixelData.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let stepPx = max(1, Int(round(scaleX)))

            var miss = 0
            var x = minXPx - stepPx
            while x >= 0 && miss < 4 {
                let s = max(
                    pixelDiff(base, x1: x, y1: rowAbove, x2: x, y2: rowBelow),
                    min(pixelDiff(base, x1: x, y1: rowAbove - 2, x2: x, y2: rowAbove), pixelDiff(base, x1: x, y1: rowAbove + 2, x2: x, y2: rowAbove))
                )
                if s >= 10 {
                    minXPx = x
                    miss = 0
                } else {
                    miss += 1
                }
                x -= stepPx
            }

            miss = 0
            x = maxXPx + stepPx
            while x < pixelWidth && miss < 4 {
                let s = max(
                    pixelDiff(base, x1: x, y1: rowAbove, x2: x, y2: rowBelow),
                    min(pixelDiff(base, x1: x, y1: rowAbove - 2, x2: x, y2: rowAbove), pixelDiff(base, x1: x, y1: rowAbove + 2, x2: x, y2: rowAbove))
                )
                if s >= 10 {
                    maxXPx = x
                    miss = 0
                } else {
                    miss += 1
                }
                x += stepPx
            }
        }
        return (CGFloat(minXPx) / scaleX, CGFloat(maxXPx) / scaleX)
    }

    @inline(__always)
    private func pixelDiff(_ base: UnsafePointer<UInt8>, x1: Int, y1: Int, x2: Int, y2: Int) -> Int {
        let i1 = y1 * bytesPerRow + x1 * 4
        let i2 = y2 * bytesPerRow + x2 * 4
        let d0 = abs(Int(base[i1]) - Int(base[i2]))
        let d1 = abs(Int(base[i1 + 1]) - Int(base[i2 + 1]))
        let d2 = abs(Int(base[i1 + 2]) - Int(base[i2 + 2]))
        return max(d0, max(d1, d2))
    }
}
