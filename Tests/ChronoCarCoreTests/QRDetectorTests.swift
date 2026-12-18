// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import Testing
@testable import ChronoCarCore

@Suite("Micro-QR ROI Detector")
struct QRDetectorTests {
    private func renderFrameWithMicroQR(
        width: Int = 960,
        height: Int = 540,
        carCenter: NormalizedPoint,
        qrPixelSize: Int,
        payload: String,
        angleDeg: Double = 0
    ) throws -> CGImage {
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
        ctx.setFillColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let matrix = try MicroQREncoder.encodeMicroQR(payload: payload)
        let qrImg = try MicroQREncoder.renderCGImage(matrix: matrix, moduleSizePx: 8, quietZoneModules: 2)

        // Car body around QR
        let carW = Double(qrPixelSize) * 1.8
        let carH = Double(qrPixelSize) * 1.15
        let cx = carCenter.x * Double(width)
        let cy = (1.0 - carCenter.y) * Double(height)

        ctx.setFillColor(red: 0.82, green: 0.12, blue: 0.14, alpha: 1.0)
        ctx.fill(CGRect(x: cx - carW * 0.5, y: cy - carH * 0.5, width: carW, height: carH))

        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: angleDeg * .pi / 180.0)
        ctx.interpolationQuality = .high
        ctx.draw(qrImg, in: CGRect(
            x: -Double(qrPixelSize) * 0.5,
            y: -Double(qrPixelSize) * 0.5,
            width: Double(qrPixelSize),
            height: Double(qrPixelSize)
        ))
        ctx.restoreGState()
        return ctx.makeImage()!
    }

    @Test("Detects small 26px 1:43 Micro QR inside finish-line ROI and maps to matching car")
    func detectsSmallMicroQRInFinishCorridor() throws {
        let roster = CarProfile.defaultRoster(activeCount: 6)
        let frame = try renderFrameWithMicroQR(
            carCenter: NormalizedPoint(x: 0.50, y: 0.45),
            qrPixelSize: 28,
            payload: roster[3].qrPayload
        )
        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.08,
            qrUpscaleFactor: 2.5,
            qrRequireFinishCorridor: true
        )

        let detections = QRDetector.detect(in: frame, cars: roster, calibration: calibration)
        #expect(detections.count == 1)
        #expect(detections.first?.carId == roster[3].id)
        #expect(detections.first?.carNumber == 4)
        #expect(abs((detections.first?.center.x ?? 0) - 0.50) < 0.03)
        #expect(abs((detections.first?.center.y ?? 0) - 0.45) < 0.03)
    }

    @Test("Rectangle-crop fallback decodes tiny rotated Micro QR at 1080p")
    func rectFallbackDecodesTinyRotatedMicroQR() throws {
        let roster = CarProfile.defaultRoster(activeCount: 6)
        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.08,
            qrUpscaleFactor: 2.5,
            qrRequireFinishCorridor: true
        )

        let rotatedFrame = try renderFrameWithMicroQR(
            width: 1280,
            height: 720,
            carCenter: NormalizedPoint(x: 0.50, y: 0.45),
            qrPixelSize: 36,
            payload: roster[2].qrPayload,
            angleDeg: 135
        )
        let rotated = QRDetector.detect(in: rotatedFrame, cars: roster, calibration: calibration)
        #expect(rotated.count == 1)
        #expect(rotated.first?.carNumber == 3)

        let hdFrame = try renderFrameWithMicroQR(
            width: 1920,
            height: 1080,
            carCenter: NormalizedPoint(x: 0.50, y: 0.45),
            qrPixelSize: 26,
            payload: roster[4].qrPayload,
            angleDeg: 45
        )
        let hd = QRDetector.detect(in: hdFrame, cars: roster, calibration: calibration)
        #expect(hd.count == 1)
        #expect(hd.first?.carNumber == 5)
    }

    @Test("FrameProcessor hot-switches between Color and MicroQR on the same frame")
    func frameProcessorSwitchesModesCleanly() throws {
        let roster = CarProfile.defaultRoster(activeCount: 4)
        let frame = try renderFrameWithMicroQR(
            carCenter: NormalizedPoint(x: 0.50, y: 0.50),
            qrPixelSize: 32,
            payload: roster[0].qrPayload // Car 1 is Red body + "C1" MicroQR
        )
        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.50, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.50, y: 0.85),
            corridorHalfWidth: 0.08,
            minBlobPixelCount: 25,
            qrUpscaleFactor: 2.0
        )

        var processor = FrameProcessor()
        let qrRes = processor.process(
            cgImage: frame,
            timestamp: 1.0,
            cars: roster,
            calibration: calibration,
            technology: .microQR
        )
        #expect(qrRes.analysis.detections.first?.carNumber == 1)
        #expect(qrRes.analysis.detections.first?.technology == .microQR)

        let colorRes = processor.process(
            cgImage: frame,
            timestamp: 1.1,
            cars: roster,
            calibration: calibration,
            technology: .color
        )
        #expect(colorRes.analysis.detections.first?.carNumber == 1)
        #expect(colorRes.analysis.detections.first?.technology == .color)
    }
}
