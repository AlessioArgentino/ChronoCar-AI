// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import Testing
@testable import ChronoCarCore

@Suite("Calibration & Detection Regressions")
struct RegressionTests {
    private typealias SceneRect = (rect: CGRect, color: RGBColor)

    private func renderScene(
        width: Int = 640,
        height: Int = 360,
        background: RGBColor = RGBColor(red: 0.16, green: 0.16, blue: 0.18),
        brightness: Double = 1.0,
        rects: [SceneRect] = []
    ) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(
            red: min(1, background.red * brightness),
            green: min(1, background.green * brightness),
            blue: min(1, background.blue * brightness),
            alpha: 1.0
        )
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for item in rects {
            let pxRect = CGRect(
                x: item.rect.minX * Double(width),
                y: (1.0 - item.rect.maxY) * Double(height),
                width: item.rect.width * Double(width),
                height: item.rect.height * Double(height)
            )
            ctx.setFillColor(
                red: min(1, item.color.red * brightness),
                green: min(1, item.color.green * brightness),
                blue: min(1, item.color.blue * brightness),
                alpha: 1.0
            )
            ctx.fill(pxRect)
        }
        return ctx.makeImage()!
    }

    private func baseCalibration() -> CalibrationConfig {
        CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.10,
            minBlobPixelCount: 25
        )
    }

    private func calibratedRedCar(appearanceSamplesData: [Data] = []) -> (CarProfile, [HSVColor]) {
        let samples = [
            HSVColor(hue: 357, saturation: 0.85, value: 0.96),
            HSVColor(hue: 355, saturation: 0.93, value: 1.0),
            HSVColor(hue: 357, saturation: 0.70, value: 0.98),
            HSVColor(hue: 2, saturation: 0.62, value: 0.88),
            HSVColor(hue: 356, saturation: 0.90, value: 1.0)
        ]
        let profile = CarColorProfile(primarySamples: samples, secondarySamples: [], passes: 2)
        let car = CarProfile(
            carNumber: 1,
            name: "Rosso",
            driverName: "Pilota 1",
            calibratedColor: profile.primaryColor ?? samples[0],
            appearanceSamplesData: appearanceSamplesData,
            qrPayload: "C1",
            isEnabled: true,
            colorProfile: profile
        )
        return (car, samples)
    }

    private func dissimilarVisualReference() throws -> Data {
        let green = HSVColor(hue: 120, saturation: 0.88, value: 0.85)
        let yellow = HSVColor(hue: 50, saturation: 0.94, value: 0.95)
        let frame = renderScene(rects: [
            (rect: CGRect(x: 0.20, y: 0.20, width: 0.20, height: 0.50), color: green.rgbComponents),
            (rect: CGRect(x: 0.45, y: 0.25, width: 0.15, height: 0.35), color: yellow.rgbComponents)
        ])
        return try #require(VisualCarMatcher.extractFeaturePrintData(
            from: PixelFrame(cgImage: frame),
            normalizedRect: CGRect(x: 0.20, y: 0.20, width: 0.40, height: 0.50)
        ))
    }

    @Test("Orange cone is never detected as the red car across all sensitivity presets, while warm-lit red car still matches")
    func redCarVersusOrangeConeAndWarmLight() {
        let redCar = CarProfile.defaultRoster()[0]
        let cone = HSVColor(hue: 26, saturation: 0.95, value: 0.96)
        let coneFrame = renderScene(rects: [
            (rect: CGRect(x: 0.45, y: 0.43, width: 0.09, height: 0.09), color: cone.rgbComponents)
        ])
        let red = redCar.calibratedColor.rgbComponents
        let warmRed = RGBColor(red: red.red * 0.95, green: red.green * 0.86, blue: red.blue * 0.70)
        let warmCarFrame = renderScene(rects: [
            (rect: CGRect(x: 0.44, y: 0.42, width: 0.10, height: 0.09), color: warmRed)
        ])

        var calibration = baseCalibration()
        for sensitivity in CalibrationSensitivity.allCases {
            calibration.sensitivity = sensitivity
            let coneResult = ColorDetector.detect(in: coneFrame, cars: [redCar], calibration: calibration)
            #expect(coneResult.detections.isEmpty, "cone must not match red car with \(sensitivity.displayName)")

            let warmResult = ColorDetector.detect(in: warmCarFrame, cars: [redCar], calibration: calibration)
            #expect(warmResult.detections.count == 1, "warm-lit red car must match with \(sensitivity.displayName)")
            #expect(warmResult.detections.first?.carNumber == 1)
        }
    }

    @Test("Luminance/shadow scaling preserves car identity for chromatic paints")
    func shadowedCarStillMatches() {
        let redCar = CarProfile.defaultRoster()[0]
        let orangeCar = CarProfile.defaultRoster()[4]
        let redRGB = redCar.calibratedColor.rgbComponents
        // Shadowed red car: same chromaticity, ~55% brightness.
        let shadowed = renderScene(
            background: RGBColor(red: 0.08, green: 0.08, blue: 0.09),
            rects: [(rect: CGRect(x: 0.44, y: 0.42, width: 0.10, height: 0.09), color: RGBColor(red: redRGB.red * 0.55, green: redRGB.green * 0.55, blue: redRGB.blue * 0.55))]
        )
        let calibration = baseCalibration()
        let result = ColorDetector.detect(in: shadowed, cars: [redCar, orangeCar], calibration: calibration)
        #expect(result.detections.count == 1)
        #expect(result.detections.first?.carNumber == 1)
    }

    @Test("Static car-coloured object is suppressed after hold time and never counts a lap")
    func staticConeSuppressedAndNeverLaps() {
        let redCar = CarProfile.defaultRoster()[0]
        let red = redCar.calibratedColor.rgbComponents
        let staticFrame = renderScene(rects: [
            (rect: CGRect(x: 0.47, y: 0.43, width: 0.06, height: 0.08), color: red)
        ])
        var calibration = baseCalibration()
        calibration.staticObjectSeconds = 0.5
        var processor = FrameProcessor()
        var earlyDetections = 0
        var lateDetections = 0
        var crossings = 0
        var step = 0
        while step <= 100 {
            let t = Double(step) / 60.0
            let output = processor.process(
                frame: PixelFrame(cgImage: staticFrame),
                timestamp: t,
                cars: [redCar],
                calibration: calibration,
                technology: .color
            )
            crossings += output.crossings.count
            if t < 0.25 { earlyDetections += output.analysis.detections.count }
            if t > 0.75 { lateDetections += output.analysis.detections.count }
            step += 1
        }
        #expect(earlyDetections > 0, "the object must first be visible so the test is meaningful")
        #expect(lateDetections == 0, "a parked object must be suppressed after the hold time")
        #expect(crossings == 0, "a static object must never trigger a lap")
    }

    @Test("Exposure shift keeps both cars detected without any background reference")
    func exposureShiftKeepsCarsDetected() {
        let redCar = CarProfile.defaultRoster()[0]
        let blueCar = CarProfile.defaultRoster()[1]
        let kerb = redCar.calibratedColor.rgbComponents
        let blue = blueCar.calibratedColor.rgbComponents

        // Track with a painted kerb patch + a real blue car, all brighter by ~18%.
        let shiftedFrame = renderScene(brightness: 1.18, rects: [
            (rect: CGRect(x: 0.445, y: 0.46, width: 0.055, height: 0.08), color: kerb),
            (rect: CGRect(x: 0.54, y: 0.42, width: 0.09, height: 0.09), color: blue)
        ])
        let calibration = baseCalibration()

        let result = ColorDetector.detect(
            in: shiftedFrame,
            cars: [redCar, blueCar],
            calibration: calibration
        )
        #expect(Set(result.detections.map(\.carNumber)) == Set([1, 2]))
    }

    @Test("Median frame from a burst removes moving cars and persistence round-trips the background")
    func medianBackgroundBurstAndPersistence() throws {
        let red = CarProfile.defaultRoster()[0].calibratedColor.rgbComponents
        let frames = (0..<5).map { i -> PixelFrame in
            let x = 0.12 + Double(i) * 0.12
            let image = renderScene(rects: [
                (rect: CGRect(x: x, y: 0.35, width: 0.06, height: 0.30), color: red)
            ])
            return PixelFrame(cgImage: image)
        }
        let median = try #require(PixelFrame.medianFrame(from: frames))
        let bytes = try #require(median.rgbaBytes())
        // Center of the first car position is only covered in 1 of 5 frames.
        let px = Int(0.15 * Double(median.width))
        let py = Int(0.50 * Double(median.height))
        let off = (py * median.width + px) * 4
        #expect(Int(bytes[off]) < 100, "median must keep the grey background, not the transient red car")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChronoCarBackgroundTests-\(UUID().uuidString)")
        let store = ProfileStore(directoryURL: dir)
        #expect(store.loadBackground() == nil)

        let stored = try #require(StoredBackgroundReference(
            frame: PixelFrame(cgImage: renderScene()),
            maxDimension: 320,
            cameraID: "simulator"
        ))
        #expect(stored.width <= 320 && stored.height <= 320)
        #expect(stored.originalWidth == 640 && stored.originalHeight == 360)
        #expect(stored.pixelFrame?.width == stored.width)
        #expect(stored.pixelFrame?.height == stored.height)

        try store.saveBackground(stored)
        #expect(store.loadBackground() == stored)

        store.clearBackground()
        #expect(store.loadBackground() == nil)
        try? FileManager.default.removeItem(at: dir)
    }

    @Test("Metallic grey car remains detected across highlights and shadows on a black track")
    func metallicGreyCarOnBlackTrack() {
        let greySamples: [HSVColor] = [0.18, 0.26, 0.36, 0.46, 0.56, 0.66, 0.76, 0.86, 0.94].map { value in
            HSVColor(red: value, green: value * 0.99, blue: value * 1.02)
        }
        let profile = CarColorProfile(primarySamples: greySamples, secondarySamples: [], passes: 3)
        let car = CarProfile(
            carNumber: 2,
            name: "Grigio Metallizzato",
            driverName: "Pilota 2",
            calibratedColor: HSVColor(red: 0.52, green: 0.515, blue: 0.54),
            qrPayload: "C2",
            isEnabled: true,
            colorProfile: profile
        )
        let darkTrack = RGBColor(red: 0.015, green: 0.015, blue: 0.02)
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false
        calibration.hueTolerance = 8.68
        calibration.sensitivity = .prudent
        calibration.minBlobCoverage = 0.45
        calibration.minBlobPixelCount = 64

        for shade in [0.22, 0.38, 0.52, 0.68, 0.85] {
            let frame = renderScene(background: darkTrack, rects: [
                (rect: CGRect(x: 0.40, y: 0.42, width: 0.14, height: 0.12),
                 color: RGBColor(red: shade, green: shade * 0.99, blue: shade * 1.02))
            ])
            let result = ColorDetector.detect(in: frame, cars: [car], calibration: calibration)
            #expect(result.detections.count == 1, "metallic grey shade \(shade) must be detected on a dark track")
        }

        // Specular gradient / highlights: adjacent panels with different brightness.
        let gradientFrame = renderScene(background: darkTrack, rects: [
            (rect: CGRect(x: 0.40, y: 0.42, width: 0.035, height: 0.12), color: RGBColor(red: 0.26, green: 0.26, blue: 0.28)),
            (rect: CGRect(x: 0.435, y: 0.42, width: 0.035, height: 0.12), color: RGBColor(red: 0.46, green: 0.46, blue: 0.48)),
            (rect: CGRect(x: 0.47, y: 0.42, width: 0.035, height: 0.12), color: RGBColor(red: 0.66, green: 0.66, blue: 0.68)),
            (rect: CGRect(x: 0.505, y: 0.42, width: 0.035, height: 0.12), color: RGBColor(red: 0.86, green: 0.86, blue: 0.88))
        ])
        let gradientResult = ColorDetector.detect(in: gradientFrame, cars: [car], calibration: calibration)
        #expect(gradientResult.detections.count == 1)

        // The dark track alone must not be swallowed into a phantom grey blob.
        let emptyTrack = renderScene(background: darkTrack, rects: [])
        let emptyResult = ColorDetector.detect(in: emptyTrack, cars: [car], calibration: calibration)
        #expect(emptyResult.detections.isEmpty)
    }

    @Test("Achromatic cars (white, silver, black) are matched only by their own brightness")
    func achromaticCarsDistinguished() {
        let white = CarProfile(
            carNumber: 1, name: "Bianca",
            calibratedColor: HSVColor(red: 0.92, green: 0.92, blue: 0.92),
            qrPayload: "C1", isEnabled: true
        )
        let silver = CarProfile(
            carNumber: 2, name: "Argento",
            calibratedColor: HSVColor(red: 0.62, green: 0.63, blue: 0.65),
            qrPayload: "C2", isEnabled: true
        )
        let black = CarProfile(
            carNumber: 3, name: "Nera",
            calibratedColor: HSVColor(red: 0.06, green: 0.06, blue: 0.07),
            qrPayload: "C3", isEnabled: true
        )
        let roster = [white, silver, black]
        let calibration = baseCalibration()

        let cases: [(RGBColor, Int)] = [
            (RGBColor(red: 0.92, green: 0.92, blue: 0.92), 1),
            (RGBColor(red: 0.62, green: 0.63, blue: 0.65), 2),
            (RGBColor(red: 0.06, green: 0.06, blue: 0.07), 3)
        ]
        for (rgb, expected) in cases {
            let frame = renderScene(rects: [
                (rect: CGRect(x: 0.44, y: 0.42, width: 0.09, height: 0.09), color: rgb)
            ])
            let result = ColorDetector.detect(in: frame, cars: roster, calibration: calibration)
            #expect(result.detections.count == 1)
            #expect(result.detections.first?.carNumber == expected)
        }
    }

    @Test("Visual ML veto rejects a colour lookalike that would otherwise be detected")
    func visualMLRejectsLookalike() throws {
        let green = HSVColor(hue: 120, saturation: 0.88, value: 0.85)
        let yellow = HSVColor(hue: 50, saturation: 0.94, value: 0.95)
        let referenceFrame = renderScene(rects: [
            (rect: CGRect(x: 0.46, y: 0.46, width: 0.08, height: 0.08), color: green.rgbComponents),
            (rect: CGRect(x: 0.485, y: 0.46, width: 0.03, height: 0.08), color: yellow.rgbComponents)
        ])
        let calibrationRect = CGRect(x: 0.44, y: 0.44, width: 0.12, height: 0.12)
        let sample = try #require(ColorDetector.sampleCalibration(
            from: PixelFrame(cgImage: referenceFrame),
            normalizedRect: calibrationRect
        ))
        let fingerprint = try #require(sample.sample.featurePrintData)

        let patternedCar = CarProfile(
            carNumber: 1,
            name: "Bicolore",
            calibratedColor: sample.sample.primaryColor,
            secondaryColor: sample.sample.secondaryColor,
            appearanceSamplesData: [fingerprint],
            qrPayload: "C1",
            isEnabled: true
        )

        // Colour lookalike: same green/yellow palette but a very different shape/pattern.
        let lookalikeFrame = renderScene(rects: [
            (rect: CGRect(x: 0.20, y: 0.47, width: 0.60, height: 0.06), color: green.rgbComponents),
            (rect: CGRect(x: 0.30, y: 0.40, width: 0.04, height: 0.20), color: yellow.rgbComponents),
            (rect: CGRect(x: 0.66, y: 0.40, width: 0.04, height: 0.20), color: yellow.rgbComponents)
        ])

        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false
        let colorOnly = ColorDetector.detect(in: lookalikeFrame, cars: [patternedCar], calibration: calibration)
        #expect(colorOnly.detections.count == 1, "without visual matching the colour lookalike is detected")

        calibration.useVisualMLMatching = true
        let withVisual = ColorDetector.detect(in: lookalikeFrame, cars: [patternedCar], calibration: calibration)
        #expect(withVisual.detections.isEmpty, "visual matching must veto the lookalike")
    }

    @Test("Wide-spread visual references never turn black-and-white foreground into a phantom car")
    func wideSpreadReferencesDoNotPhantomMatch() throws {
        let referenceScenes: [[SceneRect]] = [
            [(rect: CGRect(x: 0.15, y: 0.15, width: 0.70, height: 0.25), color: RGBColor(red: 0.90, green: 0.10, blue: 0.10))],
            [
                (rect: CGRect(x: 0.20, y: 0.20, width: 0.25, height: 0.60), color: RGBColor(red: 0.10, green: 0.85, blue: 0.15)),
                (rect: CGRect(x: 0.55, y: 0.30, width: 0.25, height: 0.40), color: RGBColor(red: 0.95, green: 0.90, blue: 0.10))
            ],
            [
                (rect: CGRect(x: 0.30, y: 0.10, width: 0.40, height: 0.15), color: RGBColor(red: 0.10, green: 0.20, blue: 0.95)),
                (rect: CGRect(x: 0.10, y: 0.55, width: 0.80, height: 0.20), color: RGBColor(red: 0.95, green: 0.95, blue: 0.95))
            ],
            [(rect: CGRect(x: 0.10, y: 0.10, width: 0.80, height: 0.80), color: RGBColor(red: 0.05, green: 0.40, blue: 0.35))],
            [(rect: CGRect(x: 0.25, y: 0.25, width: 0.50, height: 0.50), color: RGBColor(red: 0.95, green: 0.50, blue: 0.05))]
        ]
        let fullRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        var references: [Data] = []
        for rects in referenceScenes {
            let frame = PixelFrame(cgImage: renderScene(width: 320, height: 180, rects: rects))
            references.append(try #require(VisualCarMatcher.extractFeaturePrintData(from: frame, normalizedRect: fullRect)))
        }

        // Sanity: a reference still matches the car's own stored snapshots strongly.
        let firstReference = try #require(VisualCarMatcher.decodeObservation(from: references[0]))
        #expect(VisualCarMatcher.bestSimilarity(candidate: firstReference, referenceSamplesData: references) > 0.8)

        // Black-and-white checker foreground: has no red pixels, only visual proposals could fire.
        var checkerRects: [SceneRect] = []
        for row in 0..<8 {
            for col in 0..<8 where (row + col) % 2 == 0 {
                checkerRects.append((
                    rect: CGRect(x: 0.40 + Double(col) * 0.022, y: 0.34 + Double(row) * 0.022, width: 0.022, height: 0.022),
                    color: RGBColor(red: 0.05, green: 0.05, blue: 0.05)
                ))
            }
        }
        let checkerFrame = renderScene(width: 640, height: 360, rects: checkerRects)
        let checkerCrop = CGRect(x: 0.40, y: 0.34, width: 0.176, height: 0.176)
        let candidateData = try #require(VisualCarMatcher.extractFeaturePrintData(from: PixelFrame(cgImage: checkerFrame), normalizedRect: checkerCrop))
        let candidate = try #require(VisualCarMatcher.decodeObservation(from: candidateData))
        let similarity = VisualCarMatcher.bestSimilarity(candidate: candidate, referenceSamplesData: references)
        #expect(similarity < 0.28, "diverse stored snapshots must not inflate an unrelated object's similarity")

        let phantomCar = CarProfile(
            carNumber: 1,
            name: "Rosso",
            calibratedColor: HSVColor(hue: 357, saturation: 0.9, value: 0.42),
            appearanceSamplesData: references,
            qrPayload: "C1",
            isEnabled: true
        )
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = true
        let result = ColorDetector.detect(
            in: PixelFrame(cgImage: checkerFrame),
            timestamp: 1.0,
            cars: [phantomCar],
            calibration: calibration
        )
        #expect(result.detections.isEmpty, "a black-and-white foreground blob must never become the red car")
    }

    @Test("Multi-sample colour profile keeps every real body shade matched, not just the median")
    func multiSampleProfileCoversBodyShades() throws {
        let (car, samples) = calibratedRedCar()
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false
        calibration.hueTolerance = 8.68
        calibration.sensitivity = .prudent
        calibration.minMatchConfidence = 0.602
        calibration.minBlobCoverage = 0.45
        calibration.minBlobPixelCount = 64

        for (idx, sample) in samples.enumerated() {
            let frame = renderScene(rects: [
                (rect: CGRect(x: 0.40, y: 0.44, width: 0.10, height: 0.12), color: sample.rgbComponents)
            ])
            let result = ColorDetector.detect(in: frame, cars: [car], calibration: calibration)
            #expect(
                result.detections.count == 1,
                "stored body shade #\(idx) must stay detected instead of flickering"
            )
        }
    }

    @Test("Single-colour car with weak visual similarity stays detected on a strong colour match")
    func weakVisualScoreDoesNotVetoSingleColourCar() throws {
        let refData = try dissimilarVisualReference()
        let (car, _) = calibratedRedCar(appearanceSamplesData: [refData])
        let red = HSVColor(hue: 357, saturation: 0.85, value: 0.96)
        let frame = renderScene(rects: [
            (rect: CGRect(x: 0.40, y: 0.44, width: 0.10, height: 0.12), color: red.rgbComponents)
        ])

        var calibration = baseCalibration()
        calibration.useVisualMLMatching = true
        calibration.hueTolerance = 8.68
        calibration.sensitivity = .prudent
        calibration.mlSimilarityWeight = 0.642
        calibration.minMatchConfidence = 0.602
        calibration.minBlobCoverage = 0.45
        calibration.minBlobPixelCount = 64

        let result = ColorDetector.detect(in: frame, cars: [car], calibration: calibration)
        let detection = try #require(result.detections.first)
        let visual = try #require(detection.visualConfidence)
        #expect(visual < 0.28, "the stored visual reference is intentionally dissimilar")
    }

    @Test("Calibrated car remains visible while stationary beyond the static hold")
    func calibratedStationaryCarIsNotSuppressed() {
        let (car, _) = calibratedRedCar()
        let red = HSVColor(hue: 357, saturation: 0.85, value: 0.96)
        let frame = renderScene(rects: [
            (rect: CGRect(x: 0.40, y: 0.44, width: 0.10, height: 0.12), color: red.rgbComponents)
        ])
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false
        calibration.minMatchConfidence = 0.50
        calibration.staticObjectSeconds = 0.5
        var processor = FrameProcessor()
        var lateVisible = 0
        var crossings = 0
        var step = 0
        while step <= 150 {
            let t = Double(step) / 60.0
            let output = processor.process(
                frame: PixelFrame(cgImage: frame),
                timestamp: t,
                cars: [car],
                calibration: calibration,
                technology: .color
            )
            if t > 0.75 && !output.analysis.detections.isEmpty {
                lateVisible += 1
            }
            crossings += output.crossings.count
            step += 1
        }
        #expect(lateVisible > 0, "a calibrated car must not vanish as if it were a parked cone")
        #expect(crossings == 0, "a stationary car must still never count a lap")
    }

    @Test("Very slow calibrated car crossing the line stays visible and registers the lap")
    func slowCalibratedCrossingRegistersLap() throws {
        let (car, _) = calibratedRedCar()
        let red = HSVColor(hue: 357, saturation: 0.85, value: 0.96)
        var calibration = baseCalibration()
        calibration.finishLineStart = NormalizedPoint(x: 0.50, y: 0.20)
        calibration.finishLineEnd = NormalizedPoint(x: 0.50, y: 0.80)
        calibration.corridorHalfWidth = 0.10
        calibration.useVisualMLMatching = false
        calibration.hueTolerance = 8.68
        calibration.sensitivity = .prudent
        calibration.minMatchConfidence = 0.602
        calibration.minBlobCoverage = 0.45
        calibration.minBlobPixelCount = 64
        calibration.staticObjectSeconds = 0.5
        calibration.minLapIntervalSeconds = 1.0

        var processor = FrameProcessor()
        var visibleFrames = 0
        var totalFrames = 0
        var crossings = 0
        // 0.01 normalized units/s: only 0.0055 movement during the 0.55s static hold.
        var t = 0.0
        while t <= 8.0 {
            let x = 0.54 - 0.01 * t
            let frame = renderScene(rects: [
                (rect: CGRect(x: x - 0.05, y: 0.44, width: 0.10, height: 0.12), color: red.rgbComponents)
            ])
            let output = processor.process(
                frame: PixelFrame(cgImage: frame),
                timestamp: t,
                cars: [car],
                calibration: calibration,
                technology: .color
            )
            totalFrames += 1
            if !output.analysis.detections.isEmpty { visibleFrames += 1 }
            crossings += output.crossings.count
            t += 1.0 / 30.0
        }
        #expect(visibleFrames == totalFrames, "slow movement must not trigger periodic static suppression")
        #expect(crossings == 1, "the slow pass across the finish line must count exactly one lap")
    }

    @Test("Noisy colour profile samples do not widen matching to a distant red object")
    func noisyProfileSpreadDoesNotWidenThreshold() {
        let target = HSVColor(hue: 357, saturation: 0.9, value: 0.42)
        let bright = HSVColor(hue: 357, saturation: 0.9, value: 0.95)
        let samples = Array(repeating: target, count: 7) + Array(repeating: bright, count: 3)
        let profile = CarColorProfile(primarySamples: samples, secondarySamples: [], passes: 1)
        #expect(profile.spreadLab > 16)

        let car = CarProfile(
            carNumber: 1,
            name: "Rosso",
            calibratedColor: target,
            qrPayload: "C1",
            isEnabled: true,
            colorProfile: profile
        )
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false

        let rim = HSVColor(hue: 11, saturation: 0.805, value: 0.75)
        let distance = ColorMath.chromaticDistance(
            ColorMath.chromatic(from: target),
            ColorMath.chromatic(from: rim)
        )
        #expect(distance > 30 && distance < 33.5, "distance must sit between the tight and widened thresholds")

        let rimFrame = renderScene(rects: [
            (rect: CGRect(x: 0.455, y: 0.43, width: 0.09, height: 0.09), color: rim.rgbComponents)
        ])
        #expect(ColorDetector.detect(in: rimFrame, cars: [car], calibration: calibration).detections.isEmpty)

        let nearFrame = renderScene(rects: [
            (rect: CGRect(x: 0.455, y: 0.43, width: 0.09, height: 0.09), color: target.rgbComponents)
        ])
        let nearResult = ColorDetector.detect(in: nearFrame, cars: [car], calibration: calibration)
        #expect(nearResult.detections.count == 1)
    }

    @Test("Every stored reference snapshot stays above the visual veto gate")
    func diverseReferenceSnapshotsStayAboveVetoGate() throws {
        let referenceScenes: [[SceneRect]] = [
            [(rect: CGRect(x: 0.15, y: 0.15, width: 0.70, height: 0.25), color: RGBColor(red: 0.90, green: 0.10, blue: 0.10))],
            [
                (rect: CGRect(x: 0.20, y: 0.20, width: 0.25, height: 0.60), color: RGBColor(red: 0.10, green: 0.85, blue: 0.15)),
                (rect: CGRect(x: 0.55, y: 0.30, width: 0.25, height: 0.40), color: RGBColor(red: 0.95, green: 0.90, blue: 0.10))
            ],
            [
                (rect: CGRect(x: 0.30, y: 0.10, width: 0.40, height: 0.15), color: RGBColor(red: 0.10, green: 0.20, blue: 0.95)),
                (rect: CGRect(x: 0.10, y: 0.55, width: 0.80, height: 0.20), color: RGBColor(red: 0.95, green: 0.95, blue: 0.95))
            ],
            [(rect: CGRect(x: 0.10, y: 0.10, width: 0.80, height: 0.80), color: RGBColor(red: 0.05, green: 0.40, blue: 0.35))],
            [(rect: CGRect(x: 0.25, y: 0.25, width: 0.50, height: 0.50), color: RGBColor(red: 0.95, green: 0.50, blue: 0.05))]
        ]
        let fullRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        var references: [Data] = []
        for rects in referenceScenes {
            let frame = PixelFrame(cgImage: renderScene(width: 320, height: 180, rects: rects))
            references.append(try #require(VisualCarMatcher.extractFeaturePrintData(from: frame, normalizedRect: fullRect)))
        }

        for data in references {
            let snapshot = try #require(VisualCarMatcher.decodeObservation(from: data))
            let similarity = VisualCarMatcher.bestSimilarity(candidate: snapshot, referenceSamplesData: references)
            #expect(similarity >= 0.28, "a car's own diverse calibration snapshots must never be vetoed")
        }
    }

    @Test("A strong colour match is not rejected by a mediocre visual similarity")
    func strongColorMatchSurvivesMediocreVisualScore() throws {
        let redHSV = HSVColor(hue: 4, saturation: 0.92, value: 0.92)
        let red = redHSV.rgbComponents
        let carRect = CGRect(x: 0.44, y: 0.42, width: 0.10, height: 0.09)
        let referenceFrame = renderScene(rects: [(rect: carRect, color: red)])
        let referenceData = try #require(VisualCarMatcher.extractFeaturePrintData(
            from: PixelFrame(cgImage: referenceFrame),
            normalizedRect: carRect
        ))
        let car = CarProfile(
            carNumber: 1,
            name: "Rosso",
            calibratedColor: redHSV,
            appearanceSamplesData: [referenceData],
            qrPayload: "C1",
            isEnabled: true
        )

        var calibration = baseCalibration()
        calibration.useVisualMLMatching = true
        calibration.hueTolerance = 8.68
        calibration.sensitivity = .prudent
        calibration.mlSimilarityWeight = 0.642
        calibration.minMatchConfidence = 0.6825

        let frame = renderScene(rects: [(rect: carRect, color: red)])
        let result = ColorDetector.detect(in: frame, cars: [car], calibration: calibration)
        let detection = try #require(result.detections.first)
        let colorConfidence = try #require(detection.colorConfidence)
        let visualConfidence = try #require(detection.visualConfidence)
        #expect(colorConfidence >= calibration.minMatchConfidence)
        #expect(visualConfidence < calibration.minMatchConfidence, "the visual score is deliberately mediocre")
    }

    @Test("Slowly moving car refreshes its anchor and is never treated as static")
    func slowMovingCarIsNotSuppressed() {
        let car = CarProfile.defaultRoster()[0]
        var suppressor = StaticObjectSuppressor()
        var kept = 0
        let total = 72
        // 0.04 normalized units/second, matching a very slow car crossing the line.
        for step in 0..<total {
            let t = Double(step) / 60.0
            let detection = CarDetection(
                carId: car.id,
                carNumber: car.carNumber,
                center: NormalizedPoint(x: 0.50 + 0.04 * t, y: 0.50),
                boundingBox: CGRect(x: 0.46, y: 0.46, width: 0.08, height: 0.08),
                confidence: 0.95,
                technology: .color
            )
            kept += suppressor.filter(detections: [detection], timestamp: t, holdSeconds: 0.5).count
        }
        #expect(kept == total, "a slow car must remain visible instead of being suppressed as a parked object")
    }

    @Test("Static suppressor keeps suppressing an object across detection drop-outs")
    func staticSuppressorHandlesFlicker() {
        let car = CarProfile.defaultRoster()[0]
        let detection = CarDetection(
            carId: car.id,
            carNumber: car.carNumber,
            center: NormalizedPoint(x: 0.50, y: 0.50),
            boundingBox: CGRect(x: 0.46, y: 0.46, width: 0.08, height: 0.08),
            confidence: 0.95,
            technology: .color
        )
        var suppressor = StaticObjectSuppressor()
        let first = suppressor.filter(detections: [detection], timestamp: 0.0, holdSeconds: 0.5)
        #expect(first.count == 1)
        #expect(suppressor.filter(detections: [detection], timestamp: 1.0, holdSeconds: 0.5).isEmpty)
        // Flicker with a 1.5 s gap: the old 0.75 s history window treated this as a new object.
        #expect(suppressor.filter(detections: [detection], timestamp: 2.5, holdSeconds: 0.5).isEmpty)
        #expect(suppressor.filter(detections: [detection], timestamp: 4.0, holdSeconds: 0.5).isEmpty)
    }

    @Test("Legacy persisted JSON without new fields migrates with safe defaults")
    func legacyJSONMigration() throws {
        let legacyCalibration = """
        {"finishLineStart":{"x":0.5,"y":0.2},"finishLineEnd":{"x":0.5,"y":0.8},"corridorHalfWidth":0.06,"crossingDirection":"forward","minLapIntervalSeconds":2.5,"hueTolerance":14,"saturationTolerance":0.36,"valueTolerance":0.44,"minBlobPixelCount":35,"useBackgroundSubtraction":true,"backgroundSensitivity":0.16,"useVisualMLMatching":true,"mlSimilarityWeight":0.5,"minMatchConfidence":0.35,"qrUpscaleFactor":2.5,"qrRequireFinishCorridor":true}
        """
        let calibration = try JSONDecoder().decode(CalibrationConfig.self, from: Data(legacyCalibration.utf8))
        #expect(abs(calibration.finishLineStart.y - 0.2) < 1e-9)
        #expect(calibration.sensitivity == .balanced)
        #expect(calibration.excludedColors.isEmpty)
        #expect(abs(calibration.minBlobCoverage - 0.45) < 1e-9)
        #expect(abs(calibration.staticObjectSeconds - 1.0) < 1e-9)

        let legacyCar = """
        {"id":"00000000-0000-0000-0000-000000000001","carNumber":1,"name":"Legacy","calibratedColor":{"hue":4,"saturation":0.9,"value":0.9},"qrPayload":"C1"}
        """
        let car = try JSONDecoder().decode(CarProfile.self, from: Data(legacyCar.utf8))
        #expect(car.driverName == "")
        #expect(car.isEnabled)
        #expect(car.colorProfile == nil)
        #expect(car.appearanceSamplesData.isEmpty)
    }

    @Test("CarColorProfile merges passes and exposes a robust median colour with tight spread")
    func colorProfileMergesSamples() {
        var profile = CarColorProfile(
            primarySamples: [
                HSVColor(hue: 2, saturation: 0.90, value: 0.90),
                HSVColor(hue: 6, saturation: 0.92, value: 0.88)
            ],
            passes: 1
        )
        let before = profile.primarySamples.count
        profile.merge(CarColorProfile(
            primarySamples: [HSVColor(hue: 4, saturation: 0.91, value: 0.90)],
            passes: 1
        ))
        #expect(profile.primarySamples.count == before + 1)
        #expect(profile.passes == 2)
        #expect(profile.spreadLab < 8)
        let median = profile.primaryColor!
        #expect(median.hueDistance(to: HSVColor(hue: 4, saturation: 0.91, value: 0.90)) < 6)
    }

    @Test("Sparse colour pixels inside a moving blob never become a phantom car")
    func sparseColourPixelsDoNotBecomePhantomCar() {
        let (car, _) = calibratedRedCar()
        var calibration = baseCalibration()
        calibration.useVisualMLMatching = false

        let grey = RGBColor(red: 0.50, green: 0.50, blue: 0.52)
        let redPatch = car.calibratedColor.rgbComponents

        var processor = FrameProcessor()
        var detections = 0
        // The grey blob drifts across the corridor while a few red pixels sit
        // inside it. The red pixels cast sparse votes but cannot explain the
        // moving blob, so the coverage gate must reject the whole candidate
        // instead of reporting "auto #1" at the blob's centre.
        var t = 0.0
        var frameIndex = 0
        while t <= 0.4 {
            let bx = 0.42 + 0.004 * Double(frameIndex)
            let frame = renderScene(rects: [
                (rect: CGRect(x: bx, y: 0.42, width: 0.19, height: 0.19), color: grey),
                (rect: CGRect(x: bx + 0.07, y: 0.49, width: 4.0 / 640.0, height: 4.0 / 360.0), color: redPatch)
            ])
            let output = processor.process(
                frame: PixelFrame(cgImage: frame),
                timestamp: t,
                cars: [car],
                calibration: calibration,
                technology: .color
            )
            detections += output.analysis.detections.count
            frameIndex += 1
            t += 1.0 / 30.0
        }
        #expect(
            detections == 0,
            "a blob whose pixels mostly do not match any car colour must not be assigned to a car"
        )
    }
}
