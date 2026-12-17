import Foundation
import CoreGraphics
import CoreImage
import Vision

public struct CarRegionSample: Equatable, Sendable {
    public let primaryColor: HSVColor
    public let secondaryColor: HSVColor?
    public let featurePrintData: Data?

    public init(primaryColor: HSVColor, secondaryColor: HSVColor?, featurePrintData: Data?) {
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.featurePrintData = featurePrintData
    }
}

public enum ColorDetector {
    /// Samples median/circular-averaged HSV color around a normalized top-left point.
    public static func sampleColor(
        from cgImage: CGImage,
        normalizedCenter: NormalizedPoint,
        sampleRadiusRatio: Double = 0.018
    ) -> HSVColor? {
        sampleColor(from: PixelFrame(cgImage: cgImage), normalizedCenter: normalizedCenter, sampleRadiusRatio: sampleRadiusRatio)
    }

    public static func sampleColor(
        from frame: PixelFrame,
        normalizedCenter: NormalizedPoint,
        sampleRadiusRatio: Double = 0.018
    ) -> HSVColor? {
        let r = max(0.01, sampleRadiusRatio)
        let rect = CGRect(
            x: max(0.0, normalizedCenter.x - r),
            y: max(0.0, normalizedCenter.y - r),
            width: min(1.0, r * 2),
            height: min(1.0, r * 2)
        )
        return sampleCarRegion(from: frame, normalizedRect: rect)?.primaryColor
    }

    /// Samples dominant primary color, optional secondary color (for two-tone cars), and Vision FeaturePrint ML embedding.
    public static func sampleCarRegion(
        from frame: PixelFrame,
        normalizedRect: CGRect
    ) -> CarRegionSample? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        let clamped = CGRect(
            x: max(0.0, min(1.0, normalizedRect.minX)),
            y: max(0.0, min(1.0, normalizedRect.minY)),
            width: max(0.005, min(1.0 - max(0.0, normalizedRect.minX), normalizedRect.width)),
            height: max(0.005, min(1.0 - max(0.0, normalizedRect.minY), normalizedRect.height))
        )

        let minX = max(0, Int(floor(clamped.minX * Double(frame.width))))
        let maxX = min(frame.width - 1, Int(ceil(clamped.maxX * Double(frame.width))))
        let minY = max(0, Int(floor(clamped.minY * Double(frame.height))))
        let maxY = min(frame.height - 1, Int(ceil(clamped.maxY * Double(frame.height))))
        guard minX <= maxX, minY <= maxY else { return nil }

        let extractedColors: (HSVColor, HSVColor?)? = frame.withUnsafeBytes { ptr, bpr, isBGRA in
            var allHSV: [HSVColor] = []
            var chromaticHSV: [HSVColor] = []
            allHSV.reserveCapacity((maxX - minX + 1) * (maxY - minY + 1))

            for y in minY...maxY {
                let row = ptr + y * bpr
                for x in minX...maxX {
                    let off = x * 4
                    let (r, g, b) = readRGB(row: row, off: off, isBGRA: isBGRA)
                    let hsv = fastRGBToHSV(r: r, g: g, b: b)
                    allHSV.append(hsv)
                    if hsv.saturation >= 0.20 && hsv.value >= 0.16 {
                        chromaticHSV.append(hsv)
                    }
                }
            }

            let pool = chromaticHSV.count >= 8 ? chromaticHSV : allHSV
            guard !pool.isEmpty else { return nil }

            // 18-bin Hue histogram (20 degrees per bin) to separate primary & secondary livery colors
            let binCount = 18
            var bins = [[HSVColor]](repeating: [], count: binCount)
            for c in pool {
                let bin = min(binCount - 1, max(0, Int(c.hue / 20.0)))
                bins[bin].append(c)
            }

            // Merge adjacent non-empty bins around the peak to form primary cluster
            let sortedBins = bins.enumerated().sorted { $0.element.count > $1.element.count }
            guard let topBin = sortedBins.first, !topBin.element.isEmpty else { return nil }

            var primarySamples: [HSVColor] = []
            for offset in -1...1 {
                let b = (topBin.offset + offset + binCount) % binCount
                primarySamples.append(contentsOf: bins[b])
            }
            let primary = circularAverageHSV(primarySamples)

            // Look for a distinct secondary color (> 35° away, >= 14% of chromatic pool)
            var secondary: HSVColor? = nil
            let secondaryCandidate = sortedBins.first { entry in
                guard !entry.element.isEmpty else { return false }
                let avg = circularAverageHSV(entry.element)
                return primary.hueDistance(to: avg) >= 35.0
            }
            if let sec = secondaryCandidate {
                var secSamples: [HSVColor] = []
                for offset in -1...1 {
                    let b = (sec.offset + offset + binCount) % binCount
                    guard !bins[b].isEmpty else { continue }
                    let avg = circularAverageHSV(bins[b])
                    if primary.hueDistance(to: avg) >= 35.0 {
                        secSamples.append(contentsOf: bins[b])
                    }
                }
                if Double(secSamples.count) / Double(pool.count) >= 0.14 {
                    secondary = circularAverageHSV(secSamples)
                }
            }

            return (primary, secondary)
        } ?? nil

        guard let (primary, secondary) = extractedColors else { return nil }
        let featureData = VisualCarMatcher.extractFeaturePrintData(from: frame, normalizedRect: clamped)
        return CarRegionSample(primaryColor: primary, secondaryColor: secondary, featurePrintData: featureData)
    }

    public static func detect(
        in cgImage: CGImage,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        includeDebugMask: Bool = false,
        backgroundFrame: PixelFrame? = nil
    ) -> FrameAnalysisResult {
        detect(
            in: PixelFrame(cgImage: cgImage),
            timestamp: 0,
            cars: cars,
            calibration: calibration,
            includeDebugMask: includeDebugMask,
            backgroundFrame: backgroundFrame
        )
    }

    public static func detect(
        in frame: PixelFrame,
        timestamp: Double,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        includeDebugMask: Bool = false,
        backgroundFrame: PixelFrame? = nil
    ) -> FrameAnalysisResult {
        let startClock = CFAbsoluteTimeGetCurrent()
        let enabledCars = cars.filter(\.isEnabled)
        guard frame.width > 0, frame.height > 0, !enabledCars.isEmpty else {
            return FrameAnalysisResult(
                timestamp: timestamp,
                technology: .color,
                detections: [],
                processingDurationMs: 0,
                debugMaskImage: nil
            )
        }

        // Extended tracking zone around corridor so fast cars stepping past boundary are still tracked
        let trackingHalfWidth = calibration.corridorHalfWidth * 1.65
        let roi = corridorBoundingBox(calibration: calibration, halfWidth: trackingHalfWidth)
        let minX = max(0, Int(floor(roi.minX * Double(frame.width))))
        let maxX = min(frame.width - 1, Int(ceil(roi.maxX * Double(frame.width))))
        let minY = max(0, Int(floor(roi.minY * Double(frame.height))))
        let maxY = min(frame.height - 1, Int(ceil(roi.maxY * Double(frame.height))))

        guard minX <= maxX, minY <= maxY else {
            return FrameAnalysisResult(
                timestamp: timestamp,
                technology: .color,
                detections: [],
                processingDurationMs: 0,
                debugMaskImage: nil
            )
        }

        let stride = max(1, frame.width / 640)
        let effectiveMinBlobPixels = max(6, calibration.minBlobPixelCount / (stride * stride))
        let cellSize = max(4, min(frame.width, frame.height) / 90)
        let gridCols = (frame.width + cellSize - 1) / cellSize
        let gridRows = (frame.height + cellSize - 1) / cellSize

        struct CellStat {
            var count: Int = 0
            var sumX: Int = 0
            var sumY: Int = 0
            var minX: Int = Int.max
            var maxX: Int = Int.min
            var minY: Int = Int.max
            var maxY: Int = Int.min
            var carVotes: [Double] // weighted color match score per enabled car
        }

        var cells: [Int: CellStat] = [:]
        let wDouble = Double(frame.width)
        let hDouble = Double(frame.height)
        let ax = calibration.finishLineStart.x
        let ay = calibration.finishLineStart.y
        let dx = calibration.finishLineEnd.x - ax
        let dy = calibration.finishLineEnd.y - ay
        let lenSq = max(1e-12, dx * dx + dy * dy)
        let len = sqrt(lenSq)

        let hasValidBG = calibration.useBackgroundSubtraction
            && backgroundFrame != nil
            && backgroundFrame!.width == frame.width
            && backgroundFrame!.height == frame.height

        var maskBuffer: [UInt8]? = includeDebugMask
            ? [UInt8](repeating: 0, count: frame.width * frame.height * 4)
            : nil

        let scanBlock: (UnsafePointer<UInt8>?, Int, Bool) -> Void = { bgPtr, bgBpr, bgIsBGRA in
            frame.withUnsafeBytes { ptr, bpr, isBGRA in
                for y in Swift.stride(from: minY, through: maxY, by: stride) {
                    let ny = (Double(y) + 0.5) / hDouble
                    let py = ny - ay
                    let row = ptr + y * bpr
                    let bgRow = bgPtr.map { $0 + y * bgBpr }

                    for x in Swift.stride(from: minX, through: maxX, by: stride) {
                        let nx = (Double(x) + 0.5) / wDouble
                        let px = nx - ax

                        let t = (px * dx + py * dy) / lenSq
                        if t < -0.10 || t > 1.10 { continue }
                        let dist = abs((-dy * px + dx * py) / len)
                        if dist > trackingHalfWidth { continue }

                        let off = x * 4
                        let (r, g, b) = readRGB(row: row, off: off, isBGRA: isBGRA)

                        var isForeground = false
                        if let bgRow {
                            let (br, bg, bb) = readRGB(row: bgRow, off: off, isBGRA: bgIsBGRA)
                            let diff = max(abs(r - br), max(abs(g - bg), abs(b - bb)))
                            if diff >= calibration.backgroundSensitivity {
                                // Shadow suppression: if pixel simply got darker with nearly identical
                                // normalized RGB chromaticity, it is a shadow on the track, not a car.
                                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                                let bgLuma = 0.299 * br + 0.587 * bg + 0.114 * bb
                                if luma < bgLuma * 0.96 {
                                    let lSafe = max(0.04, luma)
                                    let bgSafe = max(0.04, bgLuma)
                                    let chromaDiff = max(
                                        abs(r / lSafe - br / bgSafe),
                                        max(abs(g / lSafe - bg / bgSafe), abs(b / lSafe - bb / bgSafe))
                                    )
                                    if chromaDiff >= 0.18 {
                                        isForeground = true
                                    }
                                } else {
                                    isForeground = true
                                }
                            }
                        }

                        let hsv = fastRGBToHSV(r: r, g: g, b: b)
                        var votes = [Double](repeating: 0.0, count: enabledCars.count)
                        var matchedAnyCarColor = false

                        for idx in 0..<enabledCars.count {
                            let car = enabledCars[idx]
                            let primarySim = pixelSimilarity(hsv: hsv, target: car.calibratedColor, calibration: calibration)
                            let secondarySim = car.secondaryColor.map {
                                pixelSimilarity(hsv: hsv, target: $0, calibration: calibration)
                            } ?? 0.0
                            let bestSim = max(primarySim, secondarySim)
                            if bestSim > 0 {
                                votes[idx] = bestSim
                                matchedAnyCarColor = true
                            }
                        }

                        guard isForeground || matchedAnyCarColor else { continue }

                        let key = (y / cellSize) * gridCols + (x / cellSize)
                        var cell = cells[key] ?? CellStat(carVotes: [Double](repeating: 0.0, count: enabledCars.count))
                        cell.count += 1
                        cell.sumX += x
                        cell.sumY += y
                        if x < cell.minX { cell.minX = x }
                        if x > cell.maxX { cell.maxX = x }
                        if y < cell.minY { cell.minY = y }
                        if y > cell.maxY { cell.maxY = y }
                        for idx in 0..<enabledCars.count {
                            cell.carVotes[idx] += votes[idx]
                        }
                        cells[key] = cell

                        if maskBuffer != nil {
                            let mOff = (y * frame.width + x) * 4
                            maskBuffer![mOff] = 60
                            maskBuffer![mOff + 1] = 220
                            maskBuffer![mOff + 2] = 160
                            maskBuffer![mOff + 3] = 160
                        }
                    }
                }
            }
        }

        if hasValidBG, let bg = backgroundFrame {
            bg.withUnsafeBytes { bgPtr, bgBpr, bgIsBGRA in
                scanBlock(bgPtr, bgBpr, bgIsBGRA)
            }
        } else {
            scanBlock(nil, 0, false)
        }

        // Object-first clustering: group candidate pixels into physical car blobs (radius-2 bridge handles stripes/windshields)
        struct Blob {
            var count: Int
            var center: NormalizedPoint
            var box: CGRect
            var carVotes: [Double]
            var featurePrint: VNFeaturePrintObservation?
        }

        var blobs: [Blob] = []
        var visited = Set<Int>()
        let maxReasonableBlobPixels = max(effectiveMinBlobPixels * 4, Int(Double(frame.width * frame.height) * 0.25) / (stride * stride))

        for (startKey, _) in cells where !visited.contains(startKey) {
            var queue = [startKey]
            visited.insert(startKey)
            var cCount = 0
            var cSumX = 0
            var cSumY = 0
            var cMinX = Int.max
            var cMaxX = Int.min
            var cMinY = Int.max
            var cMaxY = Int.min
            var totalVotes = [Double](repeating: 0.0, count: enabledCars.count)

            var qIdx = 0
            while qIdx < queue.count {
                let key = queue[qIdx]
                qIdx += 1
                guard let st = cells[key] else { continue }
                cCount += st.count
                cSumX += st.sumX
                cSumY += st.sumY
                cMinX = min(cMinX, st.minX)
                cMaxX = max(cMaxX, st.maxX)
                cMinY = min(cMinY, st.minY)
                cMaxY = max(cMaxY, st.maxY)
                for i in 0..<enabledCars.count {
                    totalVotes[i] += st.carVotes[i]
                }

                let gx = key % gridCols
                let gy = key / gridCols
                for ny in max(0, gy - 2)...min(gridRows - 1, gy + 2) {
                    for nx in max(0, gx - 2)...min(gridCols - 1, gx + 2) {
                        let nKey = ny * gridCols + nx
                        if cells[nKey] != nil && !visited.contains(nKey) {
                            visited.insert(nKey)
                            queue.append(nKey)
                        }
                    }
                }
            }

            guard cCount >= effectiveMinBlobPixels && cCount <= maxReasonableBlobPixels else { continue }

            let cx = (Double(cSumX) / Double(cCount) + 0.5) / wDouble
            let cy = (Double(cSumY) / Double(cCount) + 0.5) / hDouble
            let box = CGRect(
                x: Double(cMinX) / wDouble,
                y: Double(cMinY) / hDouble,
                width: Double(max(1, cMaxX - cMinX + 1)) / wDouble,
                height: Double(max(1, cMaxY - cMinY + 1)) / hDouble
            )

            var fpObs: VNFeaturePrintObservation? = nil
            let hasColorCandidate = (0..<enabledCars.count).contains { idx in
                (totalVotes[idx] / Double(max(1, cCount))) >= 0.14
            }
            if hasColorCandidate && calibration.useVisualMLMatching && enabledCars.contains(where: \.hasVisualModel) {
                if let cropCI = VisualCarMatcher.croppedCIImage(from: frame, normalizedRect: box, padding: 0.012) {
                    fpObs = VisualCarMatcher.computeObservation(for: cropCI)
                }
            }

            blobs.append(Blob(
                count: cCount,
                center: NormalizedPoint(x: cx, y: cy),
                box: box,
                carVotes: totalVotes,
                featurePrint: fpObs
            ))
        }

        // Score every (blob, car) pair and assign 1-to-1 greedily so two-tone cars NEVER double-trigger
        struct CandidateMatch {
            let blobIdx: Int
            let carIdx: Int
            let score: Double
        }

        var candidates: [CandidateMatch] = []
        for (bIdx, blob) in blobs.enumerated() {
            for (cIdx, car) in enabledCars.enumerated() {
                let coverage = Double(blob.carVotes[cIdx]) / Double(max(1, blob.count))
                // Hard color gate: a colorless shadow or unrelated object must never be rescued by ML alone
                guard coverage >= 0.14 else { continue }
                // Two-tone bonus when car explicitly defines a secondary color vs solid car
                let colorScore = min(1.0, coverage * (car.secondaryColor != nil ? 1.15 : 1.0))

                let combinedScore: Double
                if calibration.useVisualMLMatching, car.hasVisualModel, let obs = blob.featurePrint {
                    let mlScore = VisualCarMatcher.bestSimilarity(
                        candidate: obs,
                        referenceSamplesData: car.appearanceSamplesData
                    )
                    let w = calibration.mlSimilarityWeight
                    combinedScore = (1.0 - w) * colorScore + w * mlScore
                } else {
                    combinedScore = colorScore
                }

                if combinedScore >= calibration.minMatchConfidence {
                    candidates.append(CandidateMatch(blobIdx: bIdx, carIdx: cIdx, score: combinedScore))
                }
            }
        }

        candidates.sort { $0.score > $1.score }
        var usedBlobs = Set<Int>()
        var usedCars = Set<Int>()
        var detections: [CarDetection] = []

        for cand in candidates {
            guard !usedBlobs.contains(cand.blobIdx), !usedCars.contains(cand.carIdx) else { continue }
            usedBlobs.insert(cand.blobIdx)
            usedCars.insert(cand.carIdx)

            let blob = blobs[cand.blobIdx]
            let car = enabledCars[cand.carIdx]
            detections.append(
                CarDetection(
                    carId: car.id,
                    carNumber: car.carNumber,
                    center: blob.center,
                    boundingBox: blob.box,
                    confidence: min(1.0, cand.score),
                    technology: .color
                )
            )

            // Tint debug mask bounding box in the assigned car's RGB color
            if maskBuffer != nil {
                let rgb = car.calibratedColor.rgbComponents
                let bx0 = max(0, Int(floor(blob.box.minX * wDouble)))
                let bx1 = min(frame.width - 1, Int(ceil(blob.box.maxX * wDouble)))
                let by0 = max(0, Int(floor(blob.box.minY * hDouble)))
                let by1 = min(frame.height - 1, Int(ceil(blob.box.maxY * hDouble)))
                for y in by0...by1 {
                    for x in bx0...bx1 {
                        let mOff = (y * frame.width + x) * 4
                        if maskBuffer![mOff + 3] > 0 {
                            maskBuffer![mOff] = UInt8(min(255, max(0, Int(rgb.red * 255))))
                            maskBuffer![mOff + 1] = UInt8(min(255, max(0, Int(rgb.green * 255))))
                            maskBuffer![mOff + 2] = UInt8(min(255, max(0, Int(rgb.blue * 255))))
                            maskBuffer![mOff + 3] = 215
                        }
                    }
                }
            }
        }

        let maskImage: CGImage? = maskBuffer.flatMap { buf in
            makeMaskCGImage(buffer: buf, width: frame.width, height: frame.height)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startClock) * 1000.0
        return FrameAnalysisResult(
            timestamp: timestamp,
            technology: .color,
            detections: detections,
            processingDurationMs: elapsedMs,
            debugMaskImage: maskImage
        )
    }

    public static func corridorBoundingBox(calibration: CalibrationConfig, halfWidth: Double? = nil) -> CGRect {
        let pad = (halfWidth ?? calibration.corridorHalfWidth) + 0.05
        let minX = max(0.0, min(calibration.finishLineStart.x, calibration.finishLineEnd.x) - pad)
        let maxX = min(1.0, max(calibration.finishLineStart.x, calibration.finishLineEnd.x) + pad)
        let minY = max(0.0, min(calibration.finishLineStart.y, calibration.finishLineEnd.y) - pad)
        let maxY = min(1.0, max(calibration.finishLineStart.y, calibration.finishLineEnd.y) + pad)
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    // MARK: - Helpers

    private static func pixelSimilarity(hsv: HSVColor, target: HSVColor, calibration: CalibrationConfig) -> Double {
        if target.saturation > 0.30 && hsv.saturation < 0.14 { return 0.0 }
        if target.value > 0.25 && hsv.value < 0.12 { return 0.0 }
        let dH = circularHueDist(hsv.hue, target.hue)
        if dH > calibration.hueTolerance { return 0.0 }
        let dS = abs(hsv.saturation - target.saturation)
        if dS > calibration.saturationTolerance { return 0.0 }
        let dV = abs(hsv.value - target.value)
        if dV > calibration.valueTolerance { return 0.0 }

        let hNorm = dH / calibration.hueTolerance
        let sNorm = dS / calibration.saturationTolerance
        let vNorm = dV / calibration.valueTolerance
        // Quadratic penalty strongly prefers exact hue matches (e.g. Yellow vs Green)
        let hScore = max(0.0, 1.0 - hNorm * hNorm)
        let sScore = max(0.0, 1.0 - sNorm * 0.6)
        let vScore = max(0.0, 1.0 - vNorm * 0.4)
        return hScore * 0.72 + sScore * 0.18 + vScore * 0.10
    }

    private static func readRGB(row: UnsafePointer<UInt8>, off: Int, isBGRA: Bool) -> (Double, Double, Double) {
        if isBGRA {
            return (Double(row[off + 2]) / 255.0, Double(row[off + 1]) / 255.0, Double(row[off]) / 255.0)
        } else {
            return (Double(row[off]) / 255.0, Double(row[off + 1]) / 255.0, Double(row[off + 2]) / 255.0)
        }
    }

    private static func circularAverageHSV(_ samples: [HSVColor]) -> HSVColor {
        guard !samples.isEmpty else { return HSVColor(hue: 0, saturation: 0, value: 0) }
        var sinSum = 0.0
        var cosSum = 0.0
        var sats: [Double] = []
        var vals: [Double] = []
        sats.reserveCapacity(samples.count)
        vals.reserveCapacity(samples.count)
        for hsv in samples {
            let rad = hsv.hue * .pi / 180.0
            let w = max(0.05, hsv.saturation)
            sinSum += sin(rad) * w
            cosSum += cos(rad) * w
            sats.append(hsv.saturation)
            vals.append(hsv.value)
        }
        var meanHue = atan2(sinSum, cosSum) * 180.0 / .pi
        if meanHue < 0 { meanHue += 360.0 }
        sats.sort()
        vals.sort()
        return HSVColor(
            hue: meanHue,
            saturation: sats[sats.count / 2],
            value: vals[vals.count / 2]
        )
    }

    private static func fastRGBToHSV(r: Double, g: Double, b: Double) -> HSVColor {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        var h = 0.0
        if delta > 1e-6 {
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let s = maxC > 1e-6 ? (delta / maxC) : 0.0
        return HSVColor(hue: h, saturation: s, value: maxC)
    }

    private static func circularHueDist(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b)
        return min(d, 360.0 - d)
    }

    private static func makeMaskCGImage(buffer: [UInt8], width: Int, height: Int) -> CGImage? {
        var mutable = buffer
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &mutable,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        return ctx.makeImage()
    }
}
