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
        var roster = Array(CarProfile.defaultRoster(activeCount: 3))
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
}
