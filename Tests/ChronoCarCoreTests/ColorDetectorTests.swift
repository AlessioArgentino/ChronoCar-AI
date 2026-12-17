// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import Testing
@testable import ChronoCarCore

@Suite("Color Detector & Calibration")
struct ColorDetectorTests {
    private func renderTrackFrame(
        width: Int = 640,
        height: Int = 360,
        carRects: [(CGRect, RGBColor)]
    ) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // Dark asphalt background (gray 0.16)
        ctx.setFillColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // White start/finish line at x = 0.5
        ctx.setFillColor(red: 0.92, green: 0.92, blue: 0.92, alpha: 1.0)
        ctx.fill(CGRect(x: Double(width) * 0.496, y: Double(height) * 0.15, width: 4, height: Double(height) * 0.70))

        for (normRect, rgb) in carRects {
            // Convert top-left normalized rect into CGContext bottom-left pixel rect
            let pxRect = CGRect(
                x: normRect.minX * Double(width),
                y: (1.0 - normRect.maxY) * Double(height),
                width: normRect.width * Double(width),
                height: normRect.height * Double(height)
            )
            ctx.setFillColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
            ctx.fill(pxRect)
        }
        return ctx.makeImage()!
    }

    @Test("Eyedropper sampling extracts accurate circular-averaged HSV color including red hue wrap")
    func eyedropperSamplingExtractsCalibratedHSV() {
        let redRGB = RGBColor(red: 0.92, green: 0.06, blue: 0.08)
        let frame = renderTrackFrame(carRects: [
            (CGRect(x: 0.46, y: 0.45, width: 0.08, height: 0.05), redRGB)
        ])

        let sampled = ColorDetector.sampleColor(
            from: frame,
            normalizedCenter: NormalizedPoint(x: 0.50, y: 0.475),
            sampleRadiusRatio: 0.015
        )
        #expect(sampled != nil)
        let expected = HSVColor(red: redRGB.red, green: redRGB.green, blue: redRGB.blue)
        #expect(sampled!.hueDistance(to: expected) < 5.0)
        #expect(abs(sampled!.saturation - expected.saturation) < 0.08)
    }

    @Test("Detects multiple 1:43 colored cars inside finish corridor and ignores cars outside corridor")
    func detectsMultipleCarsInCorridorAndIgnoresOutside() {
        let roster = Array(CarProfile.defaultRoster(activeCount: 3))
        // Car 1 (Red) at x=0.50, y=0.35 (inside corridor)
        // Car 2 (Blue) at x=0.51, y=0.65 (inside corridor)
        // Car 3 (Yellow) at x=0.20, y=0.50 (OUTSIDE corridor)
        let frame = renderTrackFrame(carRects: [
            (CGRect(x: 0.48, y: 0.33, width: 0.05, height: 0.03), roster[0].calibratedColor.rgbComponents),
            (CGRect(x: 0.49, y: 0.63, width: 0.05, height: 0.03), roster[1].calibratedColor.rgbComponents),
            (CGRect(x: 0.18, y: 0.48, width: 0.05, height: 0.03), roster[2].calibratedColor.rgbComponents)
        ])

        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.07,
            hueTolerance: 18,
            saturationTolerance: 0.35,
            valueTolerance: 0.40,
            minBlobPixelCount: 25
        )

        let result = ColorDetector.detect(
            in: frame,
            cars: roster,
            calibration: calibration,
            includeDebugMask: true
        )

        #expect(result.detections.count == 2)
        let detectedNums = Set(result.detections.map(\.carNumber))
        #expect(detectedNums == Set([1, 2]))
        #expect(result.debugMaskImage != nil)

        let redDet = result.detections.first { $0.carNumber == 1 }!
        #expect(abs(redDet.center.x - 0.505) < 0.02)
        #expect(abs(redDet.center.y - 0.345) < 0.02)
    }

    @Test("Two-tone green car with blue stripe is NOT confused with solid blue car")
    func twoToneCarNotConfusedWithSecondaryColorCar() {
        let green = HSVColor(hue: 120, saturation: 0.90, value: 0.88)
        let blue = HSVColor(hue: 220, saturation: 0.92, value: 0.90)

        let greenBlueCar = CarProfile(
            carNumber: 1,
            name: "Verde+Blu #1",
            calibratedColor: green,
            secondaryColor: blue,
            qrPayload: "C1",
            isEnabled: true
        )
        let solidBlueCar = CarProfile(
            carNumber: 2,
            name: "Blu #2",
            calibratedColor: blue,
            secondaryColor: nil,
            qrPayload: "C2",
            isEnabled: true
        )

        // Render ONE physical car at x=0.50, y=0.50: 72% green body + 28% blue roof stripe
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let width = 640, height = 360
        let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let gRGB = green.rgbComponents
        ctx.setFillColor(red: gRGB.red, green: gRGB.green, blue: gRGB.blue, alpha: 1.0)
        ctx.fill(CGRect(x: 0.46 * Double(width), y: 0.45 * Double(height), width: 0.08 * Double(width), height: 0.06 * Double(height)))

        let bRGB = blue.rgbComponents
        ctx.setFillColor(red: bRGB.red, green: bRGB.green, blue: bRGB.blue, alpha: 1.0)
        ctx.fill(CGRect(x: 0.48 * Double(width), y: 0.47 * Double(height), width: 0.04 * Double(width), height: 0.02 * Double(height)))

        let frame = ctx.makeImage()!
        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.08,
            minBlobPixelCount: 25
        )

        let result = ColorDetector.detect(in: frame, cars: [greenBlueCar, solidBlueCar], calibration: calibration)
        #expect(result.detections.count == 1)
        #expect(result.detections.first?.carNumber == 1)
    }

    @Test("Region sampling + Visual ML FeaturePrint identifies patterned car even with background subtraction")
    func regionSamplingAndVisualMLIdentifiesCar() throws {
        let green = HSVColor(hue: 120, saturation: 0.88, value: 0.85)
        let yellow = HSVColor(hue: 50, saturation: 0.94, value: 0.95)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let width = 640, height = 360

        func makeScene(withCar: Bool, offsetX: Double = 0.0) -> CGImage {
            let ctx = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if withCar {
                let cx = (0.50 + offsetX) * Double(width)
                let cy = 0.50 * Double(height)
                let gRGB = green.rgbComponents
                ctx.setFillColor(red: gRGB.red, green: gRGB.green, blue: gRGB.blue, alpha: 1.0)
                ctx.fill(CGRect(x: cx - 26, y: cy - 14, width: 52, height: 28))
                let yRGB = yellow.rgbComponents
                ctx.setFillColor(red: yRGB.red, green: yRGB.green, blue: yRGB.blue, alpha: 1.0)
                ctx.fill(CGRect(x: cx - 10, y: cy - 14, width: 20, height: 28))
            }
            return ctx.makeImage()!
        }

        let emptyTrack = makeScene(withCar: false)
        let calibrationFrame = makeScene(withCar: true, offsetX: -0.02)

        let sampleRect = CGRect(x: 0.43, y: 0.44, width: 0.10, height: 0.12)
        let sample = ColorDetector.sampleCarRegion(from: PixelFrame(cgImage: calibrationFrame), normalizedRect: sampleRect)
        #expect(sample != nil)
        #expect(sample?.featurePrintData != nil)
        #expect(sample?.secondaryColor != nil)

        let car1 = CarProfile(
            carNumber: 1,
            name: "Bicolore #1",
            calibratedColor: sample!.primaryColor,
            secondaryColor: sample!.secondaryColor,
            appearanceSamplesData: sample!.featurePrintData.map { [$0] } ?? [],
            qrPayload: "C1",
            isEnabled: true
        )
        let car2 = CarProfile(
            carNumber: 2,
            name: "Giallo #2",
            calibratedColor: yellow,
            qrPayload: "C2",
            isEnabled: true
        )

        let raceFrame = makeScene(withCar: true, offsetX: 0.01)
        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.08,
            minBlobPixelCount: 25,
            useBackgroundSubtraction: true,
            useVisualMLMatching: true
        )

        let result = ColorDetector.detect(
            in: PixelFrame(cgImage: raceFrame),
            timestamp: 1.0,
            cars: [car1, car2],
            calibration: calibration,
            backgroundFrame: PixelFrame(cgImage: emptyTrack)
        )
        #expect(result.detections.count == 1)
        #expect(result.detections.first?.carNumber == 1)
    }

    @Test("Yellow and Green cars are cleanly distinguished without cross-swapping")
    func yellowAndGreenDistinguishedCleanly() {
        let yellow = HSVColor(hue: 52, saturation: 0.92, value: 0.94)
        let green = HSVColor(hue: 105, saturation: 0.85, value: 0.85)

        let yellowCar = CarProfile(carNumber: 1, name: "Gialla #1", calibratedColor: yellow, qrPayload: "C1", isEnabled: true)
        let greenCar = CarProfile(carNumber: 2, name: "Verde #2", calibratedColor: green, qrPayload: "C2", isEnabled: true)

        let onlyYellowFrame = renderTrackFrame(carRects: [
            (CGRect(x: 0.47, y: 0.45, width: 0.06, height: 0.04), yellow.rgbComponents)
        ])
        let onlyGreenFrame = renderTrackFrame(carRects: [
            (CGRect(x: 0.47, y: 0.45, width: 0.06, height: 0.04), green.rgbComponents)
        ])

        let cal = CalibrationConfig()
        let yRes = ColorDetector.detect(in: onlyYellowFrame, cars: [yellowCar, greenCar], calibration: cal)
        #expect(yRes.detections.count == 1)
        #expect(yRes.detections.first?.carNumber == 1)

        let gRes = ColorDetector.detect(in: onlyGreenFrame, cars: [yellowCar, greenCar], calibration: cal)
        #expect(gRes.detections.count == 1)
        #expect(gRes.detections.first?.carNumber == 2)
    }

    @Test("Colorless moving shadow does NOT trigger false positives even with background subtraction and ML enabled")
    func colorlessShadowDoesNotTriggerFalsePositives() {
        let pink = HSVColor(hue: 325, saturation: 0.78, value: 0.90)
        let lightBlue = HSVColor(hue: 195, saturation: 0.75, value: 0.88)

        let width = 640, height = 360
        let cs = CGColorSpaceCreateDeviceRGB()

        func renderCarPatch(_ hsv: HSVColor) -> CGImage {
            let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red: 0.45, green: 0.44, blue: 0.43, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let rgb = hsv.rgbComponents
            ctx.setFillColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
            ctx.fill(CGRect(x: 280, y: 150, width: 60, height: 32))
            return ctx.makeImage()!
        }

        let pinkSample = ColorDetector.sampleCarRegion(from: PixelFrame(cgImage: renderCarPatch(pink)), normalizedRect: CGRect(x: 0.43, y: 0.41, width: 0.10, height: 0.10))!
        let blueSample = ColorDetector.sampleCarRegion(from: PixelFrame(cgImage: renderCarPatch(lightBlue)), normalizedRect: CGRect(x: 0.43, y: 0.41, width: 0.10, height: 0.10))!

        let pinkCar = CarProfile(
            carNumber: 1, name: "Rosa #1", calibratedColor: pinkSample.primaryColor,
            appearanceSamplesData: pinkSample.featurePrintData.map { [$0] } ?? [], qrPayload: "C1", isEnabled: true
        )
        let blueCar = CarProfile(
            carNumber: 2, name: "Azzurra #2", calibratedColor: blueSample.primaryColor,
            appearanceSamplesData: blueSample.featurePrintData.map { [$0] } ?? [], qrPayload: "C2", isEnabled: true
        )

        // Empty track (light gray indoor surface)
        let bgCtx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bgCtx.setFillColor(red: 0.45, green: 0.44, blue: 0.43, alpha: 1.0)
        bgCtx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let bgFrame = bgCtx.makeImage()!

        // Shadow frame: same track darkened by ~45% in the finish corridor (no car color!)
        let shCtx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        shCtx.setFillColor(red: 0.45, green: 0.44, blue: 0.43, alpha: 1.0)
        shCtx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        shCtx.setFillColor(red: 0.22, green: 0.215, blue: 0.21, alpha: 1.0)
        shCtx.fill(CGRect(x: 290, y: 140, width: 70, height: 45))
        let shadowFrame = shCtx.makeImage()!

        let cal = CalibrationConfig(
            useBackgroundSubtraction: true,
            backgroundSensitivity: 0.16,
            useVisualMLMatching: true,
            mlSimilarityWeight: 0.55,
            minMatchConfidence: 0.35
        )

        let res = ColorDetector.detect(
            in: PixelFrame(cgImage: shadowFrame),
            timestamp: 1.0,
            cars: [pinkCar, blueCar],
            calibration: cal,
            backgroundFrame: PixelFrame(cgImage: bgFrame)
        )
        #expect(res.detections.isEmpty)
    }
}
