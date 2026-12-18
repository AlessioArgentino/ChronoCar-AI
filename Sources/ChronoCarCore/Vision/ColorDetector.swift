// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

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

private struct ColorTarget {
    let lab: LabColor
    let chroma: LabColor
    let chromaMagnitude: Double
    let isAchromatic: Bool

    init(hsv: HSVColor) {
        let sample = ColorMath.sample(from: hsv)
        self.lab = sample.lab
        self.chroma = sample.chromatic
        self.chromaMagnitude = sample.lab.chroma
        self.isAchromatic = sample.lab.chroma < 16.0
    }

    /// Synthetic neutral target for covering an achromatic profile's measured
    /// lightness range (metallic grey/silver highlights and shadows).
    init(achromaticLightness lightness: Double) {
        self.lab = LabColor(l: lightness, a: 0, b: 0)
        self.chroma = LabColor(l: 100, a: 0, b: 0)
        self.chromaMagnitude = 0
        self.isAchromatic = true
    }
}

/// Per-car colour matcher. Chromatic paints are compared in exposure-invariant
/// Lab chromaticity space (uniform shadows/brightness changes barely move the
/// distance), while achromatic paints (white/silver/grey/black) are compared by
/// lightness with a strict chroma gate.
///
/// A calibration profile can contain dozens of samples from different lighting,
/// angles and body panels. Matching against only the single median hue rejects
/// many genuine body colours (e.g. brighter or more saturated red panels fall
/// outside a tight Lab gate). We therefore keep a small set of representative
/// targets selected from the stored samples so the car's own real-world colour
/// range is covered without widening the gate around each target.
private struct CarColorMatcher {
    let primary: [ColorTarget]
    let secondary: [ColorTarget]
    let threshold: Double
    let achromaticGate: Double

    init(
        primaryColor: HSVColor,
        secondaryColor: HSVColor?,
        primarySamples: [HSVColor] = [],
        secondarySamples: [HSVColor] = [],
        threshold: Double
    ) {
        self.threshold = threshold
        let gate = max(10.0, threshold * 0.34)
        self.achromaticGate = gate
        self.primary = Self.representativeTargets(
            fallback: primaryColor,
            samples: primarySamples,
            threshold: threshold,
            achromaticGate: gate
        )
        if let secondaryColor {
            self.secondary = Self.representativeTargets(
                fallback: secondaryColor,
                samples: secondarySamples,
                threshold: threshold,
                achromaticGate: gate
            )
        } else {
            self.secondary = []
        }
    }


    func similarity(for sample: ColorSample) -> Double {
        var best = 0.0
        for target in primary {
            let s = Self.score(sample: sample, target: target, threshold: threshold, achromaticGate: achromaticGate)
            if s > best { best = s }
            if best >= 1.0 { return 1.0 }
        }
        for target in secondary {
            let s = Self.score(sample: sample, target: target, threshold: threshold, achromaticGate: achromaticGate)
            if s > best { best = s }
            if best >= 1.0 { return 1.0 }
        }
        return best
    }

    /// Selects up to six targets by greedy coverage of the stored calibration
    /// samples (plus the robust fallback colour). Samples that are near-duplicates
    /// collapse into one target, while genuine lighting/saturation variants keep
    /// their own target. The threshold itself is unchanged, so noisy samples do
    /// not widen acceptance to unrelated colours.
    private static func representativeTargets(
        fallback: HSVColor,
        samples: [HSVColor],
        threshold: Double,
        achromaticGate: Double
    ) -> [ColorTarget] {
        let fallbackTarget = ColorTarget(hsv: fallback)
        guard samples.count > 1 else { return [fallbackTarget] }

        if fallbackTarget.isAchromatic {
            // Achromatic metallic paint spans a continuous lightness range.
            // Cover it with evenly spaced neutral targets so narrow gates never
            // leave mid-grey gaps (e.g. a grey car on a black track) and avoid
            // over-widening one target into the black background.
            var minL = fallbackTarget.lab.l
            var maxL = fallbackTarget.lab.l
            for hsv in samples {
                let lab = ColorMath.sample(from: hsv).lab
                guard lab.chroma <= 22.0 else { continue }
                if lab.l < minL { minL = lab.l }
                if lab.l > maxL { maxL = lab.l }
            }
            let span = maxL - minL
            guard span > 0.5 else { return [fallbackTarget] }
            let maxSpacing = max(1.0, achromaticGate * 1.2)
            let count = min(8, max(2, Int(ceil(span / maxSpacing)) + 1))
            return (0..<count).map { index in
                let l = minL + span * Double(index) / Double(count - 1)
                return ColorTarget(achromaticLightness: l)
            }
        }

        let candidates = [fallbackTarget] + samples.map { ColorTarget(hsv: $0) }
        let pool = samples.map { ColorMath.sample(from: $0) }
        let maxTargets = min(6, candidates.count)

        var selected: [ColorTarget] = []
        var selectedIndices = Set<Int>()
        var bestSims = [Double](repeating: 0.0, count: pool.count)
        var currentCovered = 0
        var currentTotal = 0.0

        for _ in 0..<maxTargets {
            var bestIndex: Int?
            var bestCovered = currentCovered
            var bestTotal = currentTotal
            for (idx, candidate) in candidates.enumerated() where !selectedIndices.contains(idx) {
                var covered = 0
                var total = 0.0
                for (i, sample) in pool.enumerated() {
                    let candidateSim = Self.score(
                        sample: sample,
                        target: candidate,
                        threshold: threshold,
                        achromaticGate: achromaticGate
                    )
                    let best = max(bestSims[i], candidateSim)
                    total += best
                    if best > 0 { covered += 1 }
                }
                let improvesCoverage = covered > bestCovered
                let sameCoverageWithGain = covered == bestCovered && total > bestTotal + 0.05
                if improvesCoverage || sameCoverageWithGain {
                    bestCovered = covered
                    bestTotal = total
                    bestIndex = idx
                }
            }
            guard let idx = bestIndex else { break }
            let chosen = candidates[idx]
            selected.append(chosen)
            selectedIndices.insert(idx)
            currentCovered = bestCovered
            currentTotal = bestTotal
            for (i, sample) in pool.enumerated() {
                let candidateSim = Self.score(
                    sample: sample,
                    target: chosen,
                    threshold: threshold,
                    achromaticGate: achromaticGate
                )
                if candidateSim > bestSims[i] { bestSims[i] = candidateSim }
            }
        }

        return selected.isEmpty ? [fallbackTarget] : selected
    }

    private static func score(
        sample: ColorSample,
        target: ColorTarget,
        threshold: Double,
        achromaticGate: Double
    ) -> Double {
        if target.isAchromatic {
            guard sample.lab.chroma <= 22.0 else { return 0 }
            let dL = abs(sample.lab.l - target.lab.l)
            guard dL <= achromaticGate else { return 0 }
            let r = dL / achromaticGate
            return max(0, 1 - r * r)
        } else {
            guard sample.lab.chroma >= max(4.0, target.chromaMagnitude * 0.22) else { return 0 }
            // Compare squared distances to avoid a sqrt in the per-pixel hot loop.
            let da = sample.chromatic.a - target.chroma.a
            let db = sample.chromatic.b - target.chroma.b
            let distSq = da * da + db * db
            let thresholdSq = threshold * threshold
            guard distSq <= thresholdSq else { return 0 }
            return max(0, 1 - distSq / thresholdSq)
        }
    }
}

private struct ExcludedColorMatcher {
    let targets: [ColorTarget]
    let threshold: Double
    let achromaticGate: Double

    init(colors: [HSVColor], threshold: Double) {
        self.targets = colors.map { ColorTarget(hsv: $0) }
        self.threshold = threshold
        self.achromaticGate = max(7.0, threshold * 0.34)
    }

    func matches(_ sample: ColorSample) -> Bool {
        for target in targets {
            if target.isAchromatic {
                guard sample.lab.chroma <= 22.0 else { continue }
                if abs(sample.lab.l - target.lab.l) <= achromaticGate { return true }
            } else {
                guard sample.lab.chroma >= max(4.0, target.chromaMagnitude * 0.22) else { continue }
                if ColorMath.chromaticDistance(sample.chromatic, target.chroma) <= threshold { return true }
            }
        }
        return false
    }
}

/// Per-cell aggregation of moving corridor pixels captured during the motion
/// pre-pass. The colour sums feed the mean-colour classification fallback, while
/// the per-car vote counts/scores carry one nearest-colour vote per moving pixel.
private struct MotionCellStat {
    var count = 0
    var sumX = 0
    var sumY = 0
    var sumR = 0.0
    var sumG = 0.0
    var sumB = 0.0
    var minX = Int.max
    var maxX = Int.min
    var minY = Int.max
    var maxY = Int.min
    var carCounts: [Int]
    var carScores: [Double]

    init(carCount: Int) {
        self.carCounts = [Int](repeating: 0, count: carCount)
        self.carScores = [Double](repeating: 0, count: carCount)
    }
}

/// A connected motion-only blob, classified as a whole by nearest colour.
private struct MotionCluster {
    var count = 0
    var sumX = 0
    var sumY = 0
    var sumR = 0.0
    var sumG = 0.0
    var sumB = 0.0
    var minX = Int.max
    var maxX = Int.min
    var minY = Int.max
    var maxY = Int.min
    var carCounts: [Int]
    var carScores: [Double]

    init(carCount: Int) {
        self.carCounts = [Int](repeating: 0, count: carCount)
        self.carScores = [Double](repeating: 0, count: carCount)
    }
}

private struct ForegroundCluster {
    var count = 0
    var sumX = 0
    var sumY = 0
    var minX = Int.max
    var maxX = Int.min
    var minY = Int.max
    var maxY = Int.min
    var carCounts: [Int]
    var carScores: [Double]
    var featurePrint: VNFeaturePrintObservation?

    init(carCount: Int) {
        self.carCounts = [Int](repeating: 0, count: carCount)
        self.carScores = [Double](repeating: 0, count: carCount)
    }
}

private struct CarCellStat {
    var count = 0
    var scoreSum = 0.0
    var sumX = 0
    var sumY = 0
    var minX = Int.max
    var maxX = Int.min
    var minY = Int.max
    var maxY = Int.min
}

private struct CarCluster {
    let carIdx: Int
    var count: Int
    var scoreSum: Double
    var sumX: Int
    var sumY: Int
    var minX: Int
    var maxX: Int
    var minY: Int
    var maxY: Int
}

private struct DetectionCandidate {
    let carIdx: Int
    let score: Double
    let colorScore: Double
    let visualScore: Double?
    let box: CGRect
    let center: NormalizedPoint
    let pixelCount: Int
}

public enum ColorDetector {
    /// Vision FeaturePrint similarity below which a colour-matching object is rejected.
    private static let visualVetoThreshold = 0.28

    /// Fraction of a motion blob that must be explained by the assigned car's own
    /// colour votes. A real car's body colour covers most of its moving silhouette;
    /// stray noise patches (lighting flicker, warm neutrals inside a wide gate)
    /// light up only a couple of pixels, so they never reach this coverage and are
    /// rejected instead of becoming phantom detections.
    private static let motionVoteCoverage = 0.25

    /// Minimum similarity for the mean-colour fallback classification (used only
    /// when no pixel of the blob matched any enabled car). Kept high so blurred
    /// real cars still pass while warm noise blobs do not.
    private static let motionMeanFallbackConfidence = 0.5

    /// Minimum size (sampled moving pixels) of a motion blob to become a car
    /// candidate. Micro-rectangles — noise flicker, lens dust, specular glints
    /// that happen to sit inside a car's colour gate — stay below this floor,
    /// while any real car silhouette spans far more pixels even at small feed
    /// resolutions.
    private static let motionMinBlobPixels = 10

    // MARK: - Sampling / Calibration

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
        return extractRegionSample(from: frame, normalizedRect: rect, includeFeaturePrint: false)?.sample.primaryColor
    }

    /// Samples dominant primary color, optional secondary color (two-tone cars), and Vision FeaturePrint embedding.
    public static func sampleCarRegion(
        from frame: PixelFrame,
        normalizedRect: CGRect
    ) -> CarRegionSample? {
        extractRegionSample(from: frame, normalizedRect: normalizedRect, includeFeaturePrint: true)?.sample
    }

    public static func sampleCalibration(
        from frame: PixelFrame,
        normalizedRect: CGRect
    ) -> CarCalibrationSample? {
        guard let result = extractRegionSample(from: frame, normalizedRect: normalizedRect, includeFeaturePrint: true) else {
            return nil
        }
        return CarCalibrationSample(sample: result.sample, profile: result.profile)
    }

    private static func extractRegionSample(
        from frame: PixelFrame,
        normalizedRect: CGRect,
        includeFeaturePrint: Bool
    ) -> (sample: CarRegionSample, profile: CarColorProfile)? {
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

        let binCount = 18
        let collected: (bins: [[HSVColor]], achromatic: [HSVColor], chromaticCount: Int, total: Int)? = frame.withUnsafeBytes { ptr, bpr, isBGRA in
            var bins = [[HSVColor]](repeating: [], count: binCount)
            var achromatic: [HSVColor] = []
            var chromaticCount = 0
            var total = 0
            // Subsample large regions so calibration drag-boxes stay interactive.
            let step = max(1, max(maxX - minX + 1, maxY - minY + 1) / 90)
            var y = minY
            while y <= maxY {
                let row = ptr + y * bpr
                var x = minX
                while x <= maxX {
                    let off = x * 4
                    let (r, g, b) = readRGB(row: row, off: off, isBGRA: isBGRA)
                    let hsv = fastRGBToHSV(r: r, g: g, b: b)
                    let lab = ColorMath.lab(red: r, green: g, blue: b)
                    total += 1
                    if lab.chroma >= 8.0 && hsv.saturation >= 0.16 && hsv.value >= 0.10 {
                        let bin = min(binCount - 1, max(0, Int(hsv.hue / 20.0)))
                        bins[bin].append(hsv)
                        chromaticCount += 1
                    } else {
                        achromatic.append(hsv)
                    }
                    x += step
                }
                y += step
            }
            return (bins, achromatic, chromaticCount, total)
        }

        guard let collected, collected.total > 0 else { return nil }

        var primarySamples: [HSVColor] = []
        var secondarySamples: [HSVColor] = []

        if collected.chromaticCount >= max(4, Int(Double(collected.total) * 0.06)) {
            let sortedBins = collected.bins.enumerated().sorted { $0.element.count > $1.element.count }
            guard let topBin = sortedBins.first, !topBin.element.isEmpty else { return nil }

            var primaryPool: [HSVColor] = []
            for offset in -1...1 {
                let b = (topBin.offset + offset + binCount) % binCount
                primaryPool.append(contentsOf: collected.bins[b])
            }
            primarySamples = subsample(primaryPool, maxCount: 24)
            guard let primaryMedian = CarColorProfile.robustHSV(from: primarySamples) else { return nil }

            for entry in sortedBins.dropFirst() where !entry.element.isEmpty {
                let share = Double(entry.element.count) / Double(max(1, collected.chromaticCount))
                guard share >= 0.12 else { continue }
                let entryMedian = CarColorProfile.robustHSV(from: subsample(entry.element, maxCount: 16))
                let hueDist = entryMedian.map { primaryMedian.hueDistance(to: $0) } ?? 0
                guard hueDist >= 32.0 else { continue }

                var secondaryPool: [HSVColor] = []
                for offset in -1...1 {
                    let b = (entry.offset + offset + binCount) % binCount
                    guard !collected.bins[b].isEmpty else { continue }
                    if let binMedian = CarColorProfile.robustHSV(from: subsample(collected.bins[b], maxCount: 16)),
                       primaryMedian.hueDistance(to: binMedian) >= 32.0 {
                        secondaryPool.append(contentsOf: collected.bins[b])
                    }
                }
                if !secondaryPool.isEmpty {
                    secondarySamples = subsample(secondaryPool, maxCount: 16)
                    break
                }
            }
        } else {
            let pool = collected.achromatic.isEmpty
                ? collected.bins.flatMap { $0 }
                : collected.achromatic
            primarySamples = subsample(pool, maxCount: 24)
        }

        guard let primaryColor = CarColorProfile.robustHSV(from: primarySamples) else { return nil }
        let profile = CarColorProfile(
            primarySamples: primarySamples,
            secondarySamples: secondarySamples,
            passes: 1
        )
        let secondaryColor = profile.secondaryColor
        let featureData = includeFeaturePrint
            ? VisualCarMatcher.extractFeaturePrintData(from: frame, normalizedRect: clamped)
            : nil
        let sample = CarRegionSample(
            primaryColor: primaryColor,
            secondaryColor: secondaryColor,
            featurePrintData: featureData
        )
        return (sample, profile)
    }

    // MARK: - Detection

    public static func detect(
        in cgImage: CGImage,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        includeDebugMask: Bool = false
    ) -> FrameAnalysisResult {
        detect(
            in: PixelFrame(cgImage: cgImage),
            timestamp: 0,
            cars: cars,
            calibration: calibration,
            includeDebugMask: includeDebugMask
        )
    }

    public static func detect(
        in frame: PixelFrame,
        timestamp: Double,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        includeDebugMask: Bool = false,
        highlightCarNumber: Int? = nil,
        motionReference: PixelFrame? = nil
    ) -> FrameAnalysisResult {
        let startClock = CFAbsoluteTimeGetCurrent()
        let enabledCars = cars.filter(\.isEnabled)
        guard frame.width > 0, frame.height > 0, !enabledCars.isEmpty else {
            return emptyResult(timestamp: timestamp)
        }

        let trackingHalfWidth = calibration.corridorHalfWidth * 1.65
        let roi = corridorBoundingBox(calibration: calibration, halfWidth: trackingHalfWidth)
        let minX = max(0, Int(floor(roi.minX * Double(frame.width))))
        let maxX = min(frame.width - 1, Int(ceil(roi.maxX * Double(frame.width))))
        let minY = max(0, Int(floor(roi.minY * Double(frame.height))))
        let maxY = min(frame.height - 1, Int(ceil(roi.maxY * Double(frame.height))))
        guard minX <= maxX, minY <= maxY else {
            return emptyResult(timestamp: timestamp)
        }

        let legacyScale = min(1.6, max(0.6, calibration.hueTolerance / 14.0))
        let toleranceScale = calibration.sensitivity.distanceFactor * legacyScale
        let matchers: [CarColorMatcher] = enabledCars.map { car in
            let primaryColor = car.colorProfile?.primaryColor ?? car.calibratedColor
            let secondaryColor = car.colorProfile?.secondaryColor ?? car.secondaryColor
            let spreadBonus: Double
            if let profile = car.colorProfile, profile.primarySamples.count > 1 {
                // Spread includes lightness variation (shadows/highlights), which the
                // chromaticity matcher already ignores, so only grant a small bonus.
                spreadBonus = min(2.0, profile.spreadLab * 0.10)
            } else {
                spreadBonus = 0
            }
            let threshold = min(58.0, max(12.0, 28.0 * toleranceScale + spreadBonus))
            return CarColorMatcher(
                primaryColor: primaryColor,
                secondaryColor: secondaryColor,
                primarySamples: car.colorProfile?.primarySamples ?? [],
                secondarySamples: car.colorProfile?.secondarySamples ?? [],
                threshold: threshold
            )
        }
        let excludedMatcher: ExcludedColorMatcher? = calibration.excludedColors.isEmpty
            ? nil
            : ExcludedColorMatcher(
                colors: calibration.excludedColors,
                threshold: min(46.0, max(12.0, 24.0 * toleranceScale))
            )

        // User-calibrated cars (multi-sample colour profile or visual appearance
        // model) keep a colour-only fallback path: they stay visible even when
        // parked or crawling, so a slow/stopped calibrated car is never dropped by
        // the motion gate. Uncalibrated lookalikes must be moving to be accepted.
        let calibratedIndices: Set<Int> = Set(
            enabledCars.indices.filter { idx in
                enabledCars[idx].colorProfile != nil || enabledCars[idx].hasVisualModel
            }
        )

        // Motion gating: difference the frame against a recent baseline frame.
        // Moving pixels feed the detector, so static objects never register.
        // Whole moving blobs are additionally classified by nearest colour after
        // the scan (motion-first classification), which keeps dark/achromatic
        // cars readable without any captured background reference. A nil
        // reference (cold start) disables gating for that frame.
        let motionGating = motionReference != nil
            && motionReference!.width == frame.width
            && motionReference!.height == frame.height
            && motionReference!.width > 0
        let motionThreshold = motionGating
            ? Self.estimateMotionThreshold(frame: frame, reference: motionReference!)
            : 0.0

        let carCount = enabledCars.count

        let stride = max(1, frame.width / 320)
        let effectiveMinBlobPixels = max(6, calibration.minBlobPixelCount / (stride * stride))
        let cellSize = max(6, min(frame.width, frame.height) / 50)
        let gridCols = (frame.width + cellSize - 1) / cellSize
        let gridRows = (frame.height + cellSize - 1) / cellSize

        let wDouble = Double(frame.width)
        let hDouble = Double(frame.height)
        let ax = calibration.finishLineStart.x
        let ay = calibration.finishLineStart.y
        let dx = calibration.finishLineEnd.x - ax
        let dy = calibration.finishLineEnd.y - ay
        let lenSq = max(1e-12, dx * dx + dy * dy)
        let len = sqrt(lenSq)

        let useML = calibration.useVisualMLMatching && enabledCars.contains(where: \.hasVisualModel)
        // Foreground/ML proposals run on moving pixels only; the captured
        // background reference no longer feeds the detector.
        let collectForegroundForML = motionGating && useML

        // The debug/highlight mask is displayed scaled over the preview, so a
        // ~320px-wide mask is plenty and avoids allocating/drawing a full 1080p frame.
        let maskWidth = max(1, (frame.width + stride - 1) / stride)
        let maskHeight = max(1, (frame.height + stride - 1) / stride)
        var maskBuffer: [UInt8]? = includeDebugMask
            ? [UInt8](repeating: 0, count: maskWidth * maskHeight * 4)
            : nil

        // Pre-pass: mark sampled corridor pixels that changed against the baseline
        // frame ("moving"). The full-resolution mask gates the per-car colour scan
        // below. Each moving pixel additionally casts one nearest-colour vote for
        // the enabled car whose matcher is closest, aggregated per grid cell; whole
        // motion blobs are then classified by those votes (motion-first
        // classification), which keeps dark/achromatic cars readable without any
        // captured background reference.
        var motionMask = Set<Int>()
        var motionCells: [Int: MotionCellStat] = [:]
        if motionGating, let ref = motionReference {
            ref.withUnsafeBytes { refPtr, refBpr, refIsBGRA in
                frame.withUnsafeBytes { ptr, bpr, isBGRA in
                    var y = minY
                    while y <= maxY {
                        let row = ptr + y * bpr
                        let refRow = refPtr + y * refBpr
                        var x = minX
                        while x <= maxX {
                            let (r, g, b) = readRGB(row: row, off: x * 4, isBGRA: isBGRA)
                            let (rr, rg, rb) = readRGB(row: refRow, off: x * 4, isBGRA: refIsBGRA)
                            let diff = max(abs(r - rr), max(abs(g - rg), abs(b - rb)))
                            if diff > motionThreshold {
                                motionMask.insert(x + y * frame.width)
                                let key = (y / cellSize) * gridCols + (x / cellSize)
                                var stat = motionCells[key] ?? MotionCellStat(carCount: carCount)
                                stat.count += 1
                                stat.sumX += x
                                stat.sumY += y
                                stat.sumR += r
                                stat.sumG += g
                                stat.sumB += b
                                if x < stat.minX { stat.minX = x }
                                if x > stat.maxX { stat.maxX = x }
                                if y < stat.minY { stat.minY = y }
                                if y > stat.maxY { stat.maxY = y }
                                let sample = ColorMath.sample(red: r, green: g, blue: b)
                                var bestSim = 0.0
                                var bestIdx = -1
                                for idx in matchers.indices {
                                    let sim = matchers[idx].similarity(for: sample)
                                    if sim > bestSim {
                                        bestSim = sim
                                        bestIdx = idx
                                    }
                                }
                                if bestIdx >= 0 {
                                    stat.carCounts[bestIdx] += 1
                                    stat.carScores[bestIdx] += bestSim
                                }
                                motionCells[key] = stat
                            }
                            x += stride
                        }
                        y += stride
                    }
                }
            }
        }

        var perCarCells = [[Int: CarCellStat]](repeating: [:], count: enabledCars.count)
        let gridCount = gridCols * gridRows
        var fgCounts = collectForegroundForML ? [Int](repeating: 0, count: gridCount) : []
        var fgSumX = collectForegroundForML ? [Int](repeating: 0, count: gridCount) : []
        var fgSumY = collectForegroundForML ? [Int](repeating: 0, count: gridCount) : []
        var fgMinX = collectForegroundForML ? [Int](repeating: Int.max, count: gridCount) : []
        var fgMaxX = collectForegroundForML ? [Int](repeating: Int.min, count: gridCount) : []
        var fgMinY = collectForegroundForML ? [Int](repeating: Int.max, count: gridCount) : []
        var fgMaxY = collectForegroundForML ? [Int](repeating: Int.min, count: gridCount) : []
        var fgCarCounts = collectForegroundForML ? [Int](repeating: 0, count: gridCount * carCount) : []
        var fgCarScores = collectForegroundForML ? [Double](repeating: 0, count: gridCount * carCount) : []
        var sims = [Double](repeating: 0.0, count: enabledCars.count)

        let scanPixels: (
            _ ptr: UnsafePointer<UInt8>, _ bpr: Int, _ isBGRA: Bool
        ) -> Void = { ptr, bpr, isBGRA in
            var y = minY
            while y <= maxY {
                let ny = (Double(y) + 0.5) / hDouble
                let py = ny - ay
                let row = ptr + y * bpr
                let maskRow = (y / stride) * maskWidth
                var x = minX
                while x <= maxX {
                    let nx = (Double(x) + 0.5) / wDouble
                    let px = nx - ax
                    let t = (px * dx + py * dy) / lenSq
                    if t >= -0.10 && t <= 1.10 {
                        let dist = abs((-dy * px + dx * py) / len)
                        if dist <= trackingHalfWidth {
                            let off = x * 4
                            let (r, g, b) = readRGB(row: row, off: off, isBGRA: isBGRA)
                            let sample = ColorMath.sample(red: r, green: g, blue: b)

                            if let excludedMatcher, excludedMatcher.matches(sample) {
                                if maskBuffer != nil {
                                    let mOff = (maskRow + x / stride) * 4
                                    maskBuffer![mOff] = 255
                                    maskBuffer![mOff + 1] = 140
                                    maskBuffer![mOff + 2] = 20
                                    maskBuffer![mOff + 3] = 90
                                }
                                x += stride
                                continue
                            }

                            var anyMatch = false
                            var bestSim = 0.0
                            var bestIdx = -1
                            let key = (y / cellSize) * gridCols + (x / cellSize)
                            // Motion gate: a colour-matched pixel only feeds the
                            // detector when it belongs to a moving object, unless the
                            // car is user-calibrated (colour-only fallback path).
                            let pixelMoving = !motionGating || motionMask.contains(x + y * frame.width)
                            for idx in matchers.indices {
                                let sim = matchers[idx].similarity(for: sample)
                                sims[idx] = sim
                                let counted = pixelMoving || calibratedIndices.contains(idx)
                                if sim > 0 && counted {
                                    anyMatch = true
                                    if sim > bestSim {
                                        bestSim = sim
                                        bestIdx = idx
                                    }
                                    var cell = perCarCells[idx][key] ?? CarCellStat()
                                    cell.count += 1
                                    cell.scoreSum += sim
                                    cell.sumX += x
                                    cell.sumY += y
                                    if x < cell.minX { cell.minX = x }
                                    if x > cell.maxX { cell.maxX = x }
                                    if y < cell.minY { cell.minY = y }
                                    if y > cell.maxY { cell.maxY = y }
                                    perCarCells[idx][key] = cell
                                }
                            }

                            if collectForegroundForML, pixelMoving {
                                fgCounts[key] += 1
                                fgSumX[key] += x
                                fgSumY[key] += y
                                if x < fgMinX[key] { fgMinX[key] = x }
                                if x > fgMaxX[key] { fgMaxX[key] = x }
                                if y < fgMinY[key] { fgMinY[key] = y }
                                if y > fgMaxY[key] { fgMaxY[key] = y }
                                if anyMatch {
                                    let base = key * carCount
                                    for idx in matchers.indices
                                    where sims[idx] > 0 && (pixelMoving || calibratedIndices.contains(idx)) {
                                        fgCarCounts[base + idx] += 1
                                        fgCarScores[base + idx] += sims[idx]
                                    }
                                }
                            }

                            if maskBuffer != nil, anyMatch {
                                let mOff = (maskRow + x / stride) * 4
                                let highlight: Bool = {
                                    guard let highlightCarNumber else { return false }
                                    return enabledCars.indices.contains(bestIdx)
                                        && enabledCars[bestIdx].carNumber == highlightCarNumber
                                }()
                                if highlight {
                                    maskBuffer![mOff] = 255
                                    maskBuffer![mOff + 1] = 240
                                    maskBuffer![mOff + 2] = 80
                                    maskBuffer![mOff + 3] = 215
                                } else {
                                    maskBuffer![mOff] = 60
                                    maskBuffer![mOff + 1] = 220
                                    maskBuffer![mOff + 2] = 160
                                    maskBuffer![mOff + 3] = UInt8(110 + min(85, Int(bestSim * 85)))
                                }
                            }

                            for idx in matchers.indices where sims[idx] != 0 {
                                sims[idx] = 0
                            }
                        }
                    }
                    x += stride
                }
                y += stride
            }
        }

        frame.withUnsafeBytes { ptr, bpr, isBGRA in
            scanPixels(ptr, bpr, isBGRA)
        }

        // MARK: - Per-car colour blob construction

        func makeCluster(
            from cells: [Int: CarCellStat],
            carIdx: Int
        ) -> [CarCluster] {
            var visited = Set<Int>()
            var clusters: [CarCluster] = []
            for start in cells.keys.sorted() where !visited.contains(start) {
                var queue = [start]
                visited.insert(start)
                var qIdx = 0
                var cluster = CarCluster(
                    carIdx: carIdx,
                    count: 0,
                    scoreSum: 0,
                    sumX: 0,
                    sumY: 0,
                    minX: Int.max,
                    maxX: Int.min,
                    minY: Int.max,
                    maxY: Int.min
                )
                while qIdx < queue.count {
                    let key = queue[qIdx]
                    qIdx += 1
                    guard let cell = cells[key] else { continue }
                    cluster.count += cell.count
                    cluster.scoreSum += cell.scoreSum
                    cluster.sumX += cell.sumX
                    cluster.sumY += cell.sumY
                    if cell.minX < cluster.minX { cluster.minX = cell.minX }
                    if cell.maxX > cluster.maxX { cluster.maxX = cell.maxX }
                    if cell.minY < cluster.minY { cluster.minY = cell.minY }
                    if cell.maxY > cluster.maxY { cluster.maxY = cell.maxY }

                    let gx = key % gridCols
                    let gy = key / gridCols
                    let y0 = max(0, gy - 1)
                    let y1 = min(gridRows - 1, gy + 1)
                    let x0 = max(0, gx - 1)
                    let x1 = min(gridCols - 1, gx + 1)
                    var ny = y0
                    while ny <= y1 {
                        let base = ny * gridCols
                        var nx = x0
                        while nx <= x1 {
                            let nKey = base + nx
                            if nKey != key, !visited.contains(nKey), cells[nKey] != nil {
                                visited.insert(nKey)
                                queue.append(nKey)
                            }
                            nx += 1
                        }
                        ny += 1
                    }
                }
                if cluster.count > 0 {
                    clusters.append(cluster)
                }
            }
            return clusters
        }

        func mergeClusters(_ clusters: [CarCluster], maxGap: Int) -> [CarCluster] {
            guard clusters.count > 1 else { return clusters }
            var parent = Array(0..<clusters.count)
            func find(_ x: Int) -> Int {
                var r = x
                while parent[r] != r {
                    parent[r] = parent[parent[r]]
                    r = parent[r]
                }
                return r
            }
            func union(_ a: Int, _ b: Int) {
                let ra = find(a)
                let rb = find(b)
                if ra != rb { parent[rb] = ra }
            }
            for i in 0..<clusters.count {
                for j in (i + 1)..<clusters.count {
                    let a = clusters[i]
                    let b = clusters[j]
                    let gapX = max(a.minX - b.maxX - 1, b.minX - a.maxX - 1)
                    let gapY = max(a.minY - b.maxY - 1, b.minY - a.maxY - 1)
                    let horizontallyAdjacent = gapX >= 0 && gapX <= maxGap && gapY <= 0
                    let verticallyAdjacent = gapY >= 0 && gapY <= maxGap && gapX <= 0
                    if horizontallyAdjacent || verticallyAdjacent {
                        if find(i) != find(j) { union(i, j) }
                    }
                }
            }
            var merged: [Int: CarCluster] = [:]
            for i in 0..<clusters.count {
                let root = find(i)
                let c = clusters[i]
                if var acc = merged[root] {
                    acc.count += c.count
                    acc.scoreSum += c.scoreSum
                    acc.sumX += c.sumX
                    acc.sumY += c.sumY
                    acc.minX = min(acc.minX, c.minX)
                    acc.maxX = max(acc.maxX, c.maxX)
                    acc.minY = min(acc.minY, c.minY)
                    acc.maxY = max(acc.maxY, c.maxY)
                    merged[root] = acc
                } else {
                    merged[root] = c
                }
            }
            return merged.keys.sorted().compactMap { merged[$0] }
        }

        func makeBox(_ minX: Int, _ maxX: Int, _ minY: Int, _ maxY: Int) -> CGRect {
            let bw = Double(max(1, maxX - minX + 1)) / wDouble
            let bh = Double(max(1, maxY - minY + 1)) / hDouble
            return CGRect(
                x: Double(minX) / wDouble,
                y: Double(minY) / hDouble,
                width: bw,
                height: bh
            )
        }

        func makeCenter(_ cluster: CarCluster) -> NormalizedPoint {
            NormalizedPoint(
                x: (Double(cluster.sumX) / Double(max(1, cluster.count)) + 0.5) / wDouble,
                y: (Double(cluster.sumY) / Double(max(1, cluster.count)) + 0.5) / hDouble
            )
        }

        func makeBox(_ cluster: CarCluster) -> CGRect {
            makeBox(cluster.minX, cluster.maxX, cluster.minY, cluster.maxY)
        }

        func passesShape(_ cluster: CarCluster) -> Bool {
            guard cluster.count >= effectiveMinBlobPixels else { return false }
            let box = makeBox(cluster)
            let area = box.width * box.height
            let aspectLong = max(box.width / max(box.height, 1e-6), box.height / max(box.width, 1e-6))
            let sampledCols = Double(max(1, (cluster.maxX - cluster.minX + 1 + stride - 1) / stride))
            let sampledRows = Double(max(1, (cluster.maxY - cluster.minY + 1 + stride - 1) / stride))
            let fill = Double(cluster.count) / max(1.0, sampledCols * sampledRows)
            guard area >= 0.00025, area <= 0.35 else { return false }
            guard aspectLong >= 1.0, aspectLong <= 8.0 else { return false }
            return fill >= 0.05
        }

        let mergeGapPx = max(10, Int((Double(max(frame.width, frame.height)) * 0.07).rounded()))

        var allClusters: [CarCluster] = []
        for carIdx in enabledCars.indices {
            guard !perCarCells[carIdx].isEmpty else { continue }
            let raw = makeCluster(from: perCarCells[carIdx], carIdx: carIdx)
            let merged = mergeClusters(raw, maxGap: mergeGapPx)
            for cluster in merged where passesShape(cluster) {
                allClusters.append(cluster)
            }
        }

        // Coverage: a car must account for most of the physical object it sits on.
        // A stripe-only colour on a two-tone car is enclosed by the full-car blob
        // of the actual car profile, so its own pixel count is diluted.
        func isEnclosed(_ inner: CarCluster, in outer: CarCluster) -> Bool {
            guard outer.count > inner.count else { return false }
            let cx = Double(inner.sumX) / Double(max(1, inner.count))
            let cy = Double(inner.sumY) / Double(max(1, inner.count))
            guard cx >= Double(outer.minX) - 2, cx <= Double(outer.maxX) + 2,
                  cy >= Double(outer.minY) - 2, cy <= Double(outer.maxY) + 2 else {
                return false
            }
            let ix0 = Double(max(inner.minX, outer.minX))
            let ix1 = Double(min(inner.maxX, outer.maxX))
            let iy0 = Double(max(inner.minY, outer.minY))
            let iy1 = Double(min(inner.maxY, outer.maxY))
            let iw = max(0, ix1 - ix0 + 1)
            let ih = max(0, iy1 - iy0 + 1)
            let innerArea = Double(max(1, inner.maxX - inner.minX + 1)) * Double(max(1, inner.maxY - inner.minY + 1))
            return (iw * ih) / max(1.0, innerArea) >= 0.70
        }

        func coverageDenominator(for cluster: CarCluster, all: [CarCluster]) -> Int {
            var denominator = cluster.count
            for other in all {
                if other.carIdx == cluster.carIdx,
                   other.minX == cluster.minX, other.maxX == cluster.maxX,
                   other.minY == cluster.minY, other.maxY == cluster.maxY {
                    continue
                }
                if isEnclosed(cluster, in: other), other.count > denominator {
                    denominator = other.count
                }
            }
            return denominator
        }

        // MARK: - Candidate scoring

        // Evaluate the biggest blobs first and bound how many expensive Vision
        // FeaturePrint calls a single frame may trigger (cluttered scenes must
        // not stall the live feed).
        var visualEvaluations = 0
        let maxVisualEvaluations = 3
        allClusters.sort { $0.count > $1.count }

        var candidates: [DetectionCandidate] = []
        candidates.reserveCapacity(allClusters.count)

        // MARK: - Motion-first classification

        // Whole moving blobs are classified as a unit by the nearest colour among
        // the enabled cars. Per-pixel votes (cast in the motion pre-pass) keep the
        // classification robust to roof stickers or partial body coverage; the
        // blob mean colour is a fallback for blobs whose pixels match no enabled
        // car. These candidates merge with the per-car colour candidates below and
        // are deduplicated by the acceptance loop, so dark or achromatic cars stay
        // readable without any captured background reference.
        if motionGating, !motionCells.isEmpty {
            let rawMotion = Self.buildMotionClusters(
                cells: motionCells,
                carCount: carCount,
                gridCols: gridCols,
                gridRows: gridRows
            )
            let mergedMotion = Self.mergeMotionClusters(rawMotion, maxGap: mergeGapPx)
            for cluster in mergedMotion {
                guard cluster.count >= max(effectiveMinBlobPixels, Self.motionMinBlobPixels) else { continue }
                let box = makeBox(cluster.minX, cluster.maxX, cluster.minY, cluster.maxY)
                let area = box.width * box.height
                let aspectLong = max(box.width / max(box.height, 1e-6), box.height / max(box.width, 1e-6))
                let sampledCols = Double(max(1, (cluster.maxX - cluster.minX + 1 + stride - 1) / stride))
                let sampledRows = Double(max(1, (cluster.maxY - cluster.minY + 1 + stride - 1) / stride))
                let fill = Double(cluster.count) / max(1.0, sampledCols * sampledRows)
                guard area >= 0.00025, area <= 0.35 else { continue }
                guard aspectLong >= 1.0, aspectLong <= 8.0 else { continue }
                guard fill >= 0.05 else { continue }

                // Nearest-colour assignment: per-pixel votes first, blob mean
                // colour as fallback when no pixel matched an enabled car. The
                // assigned car must explain most of the moving blob (coverage
                // gate): stray noise pixels inside a wide colour gate would
                // otherwise turn every flickering patch into a phantom car.
                var bestIdx = -1
                var bestVotes = 0
                for idx in 0..<carCount where cluster.carCounts[idx] > bestVotes {
                    bestVotes = cluster.carCounts[idx]
                    bestIdx = idx
                }
                let voteCoverage = Double(bestVotes) / Double(max(1, cluster.count))
                let score: Double
                let colorScore: Double
                if bestIdx >= 0 {
                    guard voteCoverage >= Self.motionVoteCoverage else { continue }
                    colorScore = cluster.carScores[bestIdx] / Double(max(1, bestVotes))
                    score = colorScore
                } else {
                    let avgR = cluster.sumR / Double(max(1, cluster.count))
                    let avgG = cluster.sumG / Double(max(1, cluster.count))
                    let avgB = cluster.sumB / Double(max(1, cluster.count))
                    let meanSample = ColorMath.sample(red: avgR, green: avgG, blue: avgB)
                    var meanSim = 0.0
                    var meanIdx = -1
                    for idx in matchers.indices {
                        let sim = matchers[idx].similarity(for: meanSample)
                        if sim > meanSim {
                            meanSim = sim
                            meanIdx = idx
                        }
                    }
                    guard meanIdx >= 0 else { continue }
                    guard meanSim >= max(Self.motionMeanFallbackConfidence, calibration.minMatchConfidence) else { continue }
                    bestIdx = meanIdx
                    colorScore = meanSim
                    score = meanSim
                }
                guard score >= calibration.minMatchConfidence else { continue }
                let center = NormalizedPoint(
                    x: (Double(cluster.sumX) / Double(max(1, cluster.count)) + 0.5) / wDouble,
                    y: (Double(cluster.sumY) / Double(max(1, cluster.count)) + 0.5) / hDouble
                )
                candidates.append(DetectionCandidate(
                    carIdx: bestIdx,
                    score: score,
                    colorScore: colorScore,
                    visualScore: nil,
                    box: box,
                    center: center,
                    pixelCount: cluster.count
                ))
            }
        }

        for cluster in allClusters {
            let carIdx = cluster.carIdx
            let car = enabledCars[carIdx]
            let box = makeBox(cluster)
            let center = makeCenter(cluster)
            let denominator = coverageDenominator(for: cluster, all: allClusters)
            let coverage = Double(cluster.count) / Double(max(1, denominator))
            guard coverage >= calibration.minBlobCoverage else { continue }
            let meanSim = cluster.scoreSum / Double(max(1, cluster.count))
            let colorScore = min(1.0, coverage * (0.55 + 0.45 * meanSim))

            var score = colorScore
            var visualScore: Double? = nil
            if useML, car.hasVisualModel {
                guard visualEvaluations < maxVisualEvaluations else { continue }
                visualEvaluations += 1
                if let crop = VisualCarMatcher.croppedCIImage(from: frame, normalizedRect: box, padding: 0.012),
                   let obs = VisualCarMatcher.computeObservation(for: crop) {
                    let ml = VisualCarMatcher.bestSimilarity(
                        candidate: obs,
                        referenceSamplesData: car.appearanceSamplesData
                    )
                    visualScore = ml
                    let hasPattern = car.secondaryColor != nil
                        || car.colorProfile?.secondaryColor != nil
                    if ml >= Self.visualVetoThreshold {
                        let w = calibration.mlSimilarityWeight
                        let blended = (1 - w) * colorScore + w * ml
                        // Visual matching can boost a weak colour match, but a
                        // merely average (yet valid) visual score must never drag an
                        // already strong colour match below the gate.
                        score = max(colorScore, blended)
                    } else if hasPattern {
                        // Patterned/two-tone cars need visual confirmation when
                        // their palette matches a lookalike object.
                        continue
                    }
                    // For a single-colour car, FeaturePrint similarity often dips
                    // below the veto gate under motion blur, angle or lighting
                    // changes even though the body colour matches strongly. A low
                    // visual score must not make a real detection flicker; the
                    // colour match and static-object filter still decide.
                }
            }
            guard score >= calibration.minMatchConfidence else { continue }
            candidates.append(DetectionCandidate(
                carIdx: carIdx,
                score: score,
                colorScore: colorScore,
                visualScore: visualScore,
                box: box,
                center: center,
                pixelCount: cluster.count
            ))
        }

        // Foreground/ML proposals: visual recognition can still pick a patterned car
        // when calibrated colour covers only part of its body. Only the two largest
        // plausible, non-overlapping clusters are evaluated with Vision.
        if collectForegroundForML, visualEvaluations < maxVisualEvaluations {
            let rawForeground = buildForegroundClusters(
                counts: fgCounts,
                sumX: fgSumX,
                sumY: fgSumY,
                minX: fgMinX,
                maxX: fgMaxX,
                minY: fgMinY,
                maxY: fgMaxY,
                carCounts: fgCarCounts,
                carScores: fgCarScores,
                carCount: carCount,
                gridCols: gridCols,
                gridRows: gridRows
            )
            var proposals: [ForegroundCluster] = []
            let acceptedBoxes = candidates.map(\.box)
            for cluster in rawForeground {
                guard cluster.count >= effectiveMinBlobPixels else { continue }
                let box = makeBox(cluster.minX, cluster.maxX, cluster.minY, cluster.maxY)
                let area = box.width * box.height
                guard area >= 0.0008, area <= 0.25 else { continue }
                let aspectLong = max(box.width / max(box.height, 1e-6), box.height / max(box.width, 1e-6))
                guard aspectLong >= 1.0, aspectLong <= 8.0 else { continue }
                let capacity = Double(max(1, (cluster.maxX - cluster.minX + 1 + stride - 1) / stride))
                    * Double(max(1, (cluster.maxY - cluster.minY + 1 + stride - 1) / stride))
                let fill = Double(cluster.count) / max(1.0, capacity)
                guard fill >= 0.12 else { continue }
                if acceptedBoxes.contains(where: { overlapFraction($0, box) > 0.45 }) { continue }
                proposals.append(cluster)
            }
            proposals.sort { $0.count > $1.count }
            for cluster in proposals {
                guard visualEvaluations < maxVisualEvaluations else { break }
                visualEvaluations += 1
                let box = makeBox(cluster.minX, cluster.maxX, cluster.minY, cluster.maxY)
                guard let crop = VisualCarMatcher.croppedCIImage(from: frame, normalizedRect: box, padding: 0.012),
                      let obs = VisualCarMatcher.computeObservation(for: crop) else { continue }
                let center = NormalizedPoint(
                    x: (Double(cluster.sumX) / Double(max(1, cluster.count)) + 0.5) / wDouble,
                    y: (Double(cluster.sumY) / Double(max(1, cluster.count)) + 0.5) / hDouble
                )
                for carIdx in enabledCars.indices where enabledCars[carIdx].hasVisualModel {
                    let car = enabledCars[carIdx]
                    let ml = VisualCarMatcher.bestSimilarity(
                        candidate: obs,
                        referenceSamplesData: car.appearanceSamplesData
                    )
                    guard ml >= Self.visualVetoThreshold else { continue }
                    let matched = cluster.carCounts[carIdx]
                    let colorCoverage = Double(matched) / Double(max(1, cluster.count))
                    let meanColor = matched > 0 ? cluster.carScores[carIdx] / Double(matched) : 0
                    let colorScore = min(1.0, colorCoverage * (0.55 + 0.45 * meanColor))
                    let w = calibration.mlSimilarityWeight
                    let score: Double
                    if colorCoverage < 0.05 {
                        // Purely visual proposals need a strong match; otherwise any
                        // foreground blob in a cluttered scene looks like a car.
                        guard ml >= max(0.55, calibration.minMatchConfidence) else { continue }
                        score = ml
                    } else {
                        let blended = (1 - w) * colorScore + w * ml
                        score = max(colorScore, blended)
                    }
                    guard score >= calibration.minMatchConfidence else { continue }
                    candidates.append(DetectionCandidate(
                        carIdx: carIdx,
                        score: score,
                        colorScore: colorScore,
                        visualScore: ml,
                        box: box,
                        center: center,
                        pixelCount: cluster.count
                    ))
                }
            }
        }

        candidates.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount > $1.pixelCount }
            return $0.carIdx < $1.carIdx
        }
        var usedCars = Set<Int>()
        var accepted: [DetectionCandidate] = []
        for cand in candidates {
            guard !usedCars.contains(cand.carIdx) else { continue }
            if accepted.contains(where: { overlapFraction($0.box, cand.box) > 0.45 }) { continue }
            usedCars.insert(cand.carIdx)
            accepted.append(cand)
        }

        var detections: [CarDetection] = []
        detections.reserveCapacity(accepted.count)
        for cand in accepted {
            let car = enabledCars[cand.carIdx]
            detections.append(CarDetection(
                carId: car.id,
                carNumber: car.carNumber,
                center: cand.center,
                boundingBox: cand.box,
                confidence: min(1.0, max(0.0, cand.score)),
                technology: .color,
                colorConfidence: min(1.0, max(0.0, cand.colorScore)),
                visualConfidence: cand.visualScore.map { min(1.0, max(0.0, $0)) }
            ))
            if maskBuffer != nil {
                let colorHSV = car.colorProfile?.primaryColor ?? car.calibratedColor
                let rgb = colorHSV.rgbComponents
                let bx0 = max(0, Int(floor(cand.box.minX * Double(maskWidth))))
                let bx1 = min(maskWidth - 1, Int(ceil(cand.box.maxX * Double(maskWidth))))
                let by0 = max(0, Int(floor(cand.box.minY * Double(maskHeight))))
                let by1 = min(maskHeight - 1, Int(ceil(cand.box.maxY * Double(maskHeight))))
                if bx0 <= bx1, by0 <= by1 {
                    for y in by0...by1 {
                        for x in bx0...bx1 {
                            let mOff = (y * maskWidth + x) * 4
                            if maskBuffer![mOff + 3] > 0 {
                                maskBuffer![mOff] = UInt8(min(255, max(0, Int(rgb.red * 255))))
                                maskBuffer![mOff + 1] = UInt8(min(255, max(0, Int(rgb.green * 255))))
                                maskBuffer![mOff + 2] = UInt8(min(255, max(0, Int(rgb.blue * 255))))
                                maskBuffer![mOff + 3] = 225
                            }
                        }
                    }
                }
            }
        }

        let maskImage: CGImage? = maskBuffer.flatMap { buf in
            makeMaskCGImage(buffer: buf, width: maskWidth, height: maskHeight)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startClock) * 1000.0
        let suppressedRatio: Double? = nil
        return FrameAnalysisResult(
            timestamp: timestamp,
            technology: .color,
            detections: detections,
            processingDurationMs: elapsedMs,
            debugMaskImage: maskImage,
            backgroundSuppressedRatio: suppressedRatio
        )
    }

    // MARK: - Foreground clustering (ML proposals)

    private static func buildForegroundClusters(
        counts: [Int],
        sumX: [Int],
        sumY: [Int],
        minX: [Int],
        maxX: [Int],
        minY: [Int],
        maxY: [Int],
        carCounts: [Int],
        carScores: [Double],
        carCount: Int,
        gridCols: Int,
        gridRows: Int
    ) -> [ForegroundCluster] {
        let gridCount = min(counts.count, gridCols * gridRows)
        guard gridCount > 0 else { return [] }
        var visited = [Bool](repeating: false, count: gridCount)
        var clusters: [ForegroundCluster] = []
        for start in 0..<gridCount where counts[start] > 0 && !visited[start] {
            var queue = [start]
            visited[start] = true
            var qIdx = 0
            var acc = ForegroundCluster(carCount: carCount)
            while qIdx < queue.count {
                let key = queue[qIdx]
                qIdx += 1
                acc.count += counts[key]
                acc.sumX += sumX[key]
                acc.sumY += sumY[key]
                if minX[key] < acc.minX { acc.minX = minX[key] }
                if maxX[key] > acc.maxX { acc.maxX = maxX[key] }
                if minY[key] < acc.minY { acc.minY = minY[key] }
                if maxY[key] > acc.maxY { acc.maxY = maxY[key] }
                let base = key * carCount
                for idx in 0..<carCount {
                    acc.carCounts[idx] += carCounts[base + idx]
                    acc.carScores[idx] += carScores[base + idx]
                }
                let gx = key % gridCols
                let gy = key / gridCols
                let y0 = max(0, gy - 1)
                let y1 = min(gridRows - 1, gy + 1)
                let x0 = max(0, gx - 1)
                let x1 = min(gridCols - 1, gx + 1)
                for ny in y0...y1 {
                    let rowBase = ny * gridCols
                    for nx in x0...x1 {
                        let nKey = rowBase + nx
                        if nKey < gridCount, !visited[nKey], counts[nKey] > 0 {
                            visited[nKey] = true
                            queue.append(nKey)
                        }
                    }
                }
            }
            if acc.count > 0 {
                clusters.append(acc)
            }
        }
        return clusters
    }

    // MARK: - Motion clustering (motion-first classification)

    /// Flood-fills the aggregated motion cells into connected motion-only blobs.
    /// Connectivity mirrors the per-car clustering (one-cell ring neighbourhood).
    private static func buildMotionClusters(
        cells: [Int: MotionCellStat],
        carCount: Int,
        gridCols: Int,
        gridRows: Int
    ) -> [MotionCluster] {
        var visited = Set<Int>()
        var clusters: [MotionCluster] = []
        for start in cells.keys.sorted() where !visited.contains(start) {
            var queue = [start]
            visited.insert(start)
            var qIdx = 0
            var acc = MotionCluster(carCount: carCount)
            while qIdx < queue.count {
                let key = queue[qIdx]
                qIdx += 1
                guard let stat = cells[key] else { continue }
                acc.count += stat.count
                acc.sumX += stat.sumX
                acc.sumY += stat.sumY
                acc.sumR += stat.sumR
                acc.sumG += stat.sumG
                acc.sumB += stat.sumB
                if stat.minX < acc.minX { acc.minX = stat.minX }
                if stat.maxX > acc.maxX { acc.maxX = stat.maxX }
                if stat.minY < acc.minY { acc.minY = stat.minY }
                if stat.maxY > acc.maxY { acc.maxY = stat.maxY }
                for idx in 0..<carCount {
                    acc.carCounts[idx] += stat.carCounts[idx]
                    acc.carScores[idx] += stat.carScores[idx]
                }
                let gx = key % gridCols
                let gy = key / gridCols
                let y0 = max(0, gy - 1)
                let y1 = min(gridRows - 1, gy + 1)
                let x0 = max(0, gx - 1)
                let x1 = min(gridCols - 1, gx + 1)
                var ny = y0
                while ny <= y1 {
                    let rowBase = ny * gridCols
                    var nx = x0
                    while nx <= x1 {
                        let nKey = rowBase + nx
                        if nKey != key, !visited.contains(nKey), cells[nKey] != nil {
                            visited.insert(nKey)
                            queue.append(nKey)
                        }
                        nx += 1
                    }
                    ny += 1
                }
            }
            if acc.count > 0 {
                clusters.append(acc)
            }
        }
        return clusters
    }

    /// Merges motion blobs whose bounding boxes sit within the same gap used for
    /// per-car clusters, so one car split across grid cells stays a single blob.
    private static func mergeMotionClusters(
        _ clusters: [MotionCluster],
        maxGap: Int
    ) -> [MotionCluster] {
        guard clusters.count > 1 else { return clusters }
        var parent = Array(0..<clusters.count)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r {
                parent[r] = parent[parent[r]]
                r = parent[r]
            }
            return r
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }
        for i in 0..<clusters.count {
            for j in (i + 1)..<clusters.count {
                let a = clusters[i]
                let b = clusters[j]
                let gapX = max(a.minX - b.maxX - 1, b.minX - a.maxX - 1)
                let gapY = max(a.minY - b.maxY - 1, b.minY - a.maxY - 1)
                let horizontallyAdjacent = gapX >= 0 && gapX <= maxGap && gapY <= 0
                let verticallyAdjacent = gapY >= 0 && gapY <= maxGap && gapX <= 0
                if horizontallyAdjacent || verticallyAdjacent {
                    if find(i) != find(j) { union(i, j) }
                }
            }
        }
        var merged: [Int: MotionCluster] = [:]
        for i in 0..<clusters.count {
            let root = find(i)
            let c = clusters[i]
            if var acc = merged[root] {
                acc.count += c.count
                acc.sumX += c.sumX
                acc.sumY += c.sumY
                acc.sumR += c.sumR
                acc.sumG += c.sumG
                acc.sumB += c.sumB
                acc.minX = min(acc.minX, c.minX)
                acc.maxX = max(acc.maxX, c.maxX)
                acc.minY = min(acc.minY, c.minY)
                acc.maxY = max(acc.maxY, c.maxY)
                for idx in 0..<acc.carCounts.count {
                    acc.carCounts[idx] += c.carCounts[idx]
                    acc.carScores[idx] += c.carScores[idx]
                }
                merged[root] = acc
            } else {
                merged[root] = c
            }
        }
        return merged.keys.sorted().compactMap { merged[$0] }
    }

    // MARK: - Helpers

    public static func corridorBoundingBox(calibration: CalibrationConfig, halfWidth: Double? = nil) -> CGRect {
        let pad = (halfWidth ?? calibration.corridorHalfWidth) + 0.05
        let minX = max(0.0, min(calibration.finishLineStart.x, calibration.finishLineEnd.x) - pad)
        let maxX = min(1.0, max(calibration.finishLineStart.x, calibration.finishLineEnd.x) + pad)
        let minY = max(0.0, min(calibration.finishLineStart.y, calibration.finishLineEnd.y) - pad)
        let maxY = min(1.0, max(calibration.finishLineStart.y, calibration.finishLineEnd.y) + pad)
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    private static func emptyResult(timestamp: Double) -> FrameAnalysisResult {
        FrameAnalysisResult(
            timestamp: timestamp,
            technology: .color,
            detections: [],
            processingDurationMs: 0,
            debugMaskImage: nil,
            backgroundSuppressedRatio: nil
        )
    }

    private static func overlapFraction(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull else { return 0 }
        let areaA = a.width * a.height
        let areaB = b.width * b.height
        let minArea = min(areaA, areaB)
        guard minArea > 1e-9 else { return 0 }
        return Double(inter.width * inter.height) / Double(minArea)
    }

    /// Adaptive motion noise floor. The median per-channel difference between the
    /// current frame and the baseline frame absorbs global exposure drift and sensor
    /// noise, so the motion gate sits clearly above that floor while still catching
    /// real movement. A higher floor prevents parked objects/noise from registering.
    private static func estimateMotionThreshold(
        frame: PixelFrame,
        reference: PixelFrame
    ) -> Double {
        let step = max(2, min(frame.width, frame.height) / 40)
        var diffs: [Double] = []
        diffs.reserveCapacity(4096)
        frame.withUnsafeBytes { ptr, bpr, isBGRA in
            reference.withUnsafeBytes { refPtr, refBpr, refIsBGRA in
                var y = 0
                while y < frame.height {
                    let row = ptr + y * bpr
                    let refRow = refPtr + y * refBpr
                    var x = 0
                    while x < frame.width {
                        let (r, g, b) = readRGB(row: row, off: x * 4, isBGRA: isBGRA)
                        let (rr, rg, rb) = readRGB(row: refRow, off: x * 4, isBGRA: refIsBGRA)
                        diffs.append(max(abs(r - rr), max(abs(g - rg), abs(b - rb))))
                        x += step
                    }
                    y += step
                }
            }
        }
        guard diffs.count >= 16 else { return 0.05 }
        diffs.sort()
        let median = diffs[diffs.count / 2]
        return min(0.35, max(0.05, median * 1.6 + 0.02))
    }

    private static func subsample(_ samples: [HSVColor], maxCount: Int) -> [HSVColor] {
        guard samples.count > maxCount, maxCount > 0 else { return samples }
        var out: [HSVColor] = []
        out.reserveCapacity(maxCount)
        let step = Double(samples.count) / Double(maxCount)
        for i in 0..<maxCount {
            let idx = min(samples.count - 1, Int(Double(i) * step))
            out.append(samples[idx])
        }
        return out
    }

    private static func readRGB(row: UnsafePointer<UInt8>, off: Int, isBGRA: Bool) -> (Double, Double, Double) {
        if isBGRA {
            return (Double(row[off + 2]) / 255.0, Double(row[off + 1]) / 255.0, Double(row[off]) / 255.0)
        } else {
            return (Double(row[off]) / 255.0, Double(row[off + 1]) / 255.0, Double(row[off + 2]) / 255.0)
        }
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
