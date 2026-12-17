// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreImage
import CoreVideo

/// Deterministic 1:43 oval track geometry in normalized [0...1] frame space (y grows downward).
public struct TrackGeometry: Equatable, Sendable {
    public let centerX: Double
    public let centerY: Double
    public let semiAxisA: Double
    public let semiAxisB: Double
    public let trackWidthNormalized: Double

    public init(
        centerX: Double = 0.5,
        centerY: Double = 0.52,
        semiAxisA: Double = 0.36,
        semiAxisB: Double = 0.30,
        trackWidthNormalized: Double = 0.09
    ) {
        self.centerX = centerX
        self.centerY = centerY
        self.semiAxisA = semiAxisA
        self.semiAxisB = semiAxisB
        self.trackWidthNormalized = trackWidthNormalized
    }

    /// Position on the track centerline for a polar angle (radians).
    public func point(atTheta theta: Double) -> NormalizedPoint {
        NormalizedPoint(
            x: centerX + semiAxisA * cos(theta),
            y: centerY + semiAxisB * sin(theta)
        )
    }

    /// Travel direction (unit vector in normalized space) for theta increasing (counterclockwise in math coords).
    public func tangent(atTheta theta: Double) -> (dx: Double, dy: Double) {
        let dx = -semiAxisA * sin(theta)
        let dy = semiAxisB * cos(theta)
        let len = max(1e-9, sqrt(dx * dx + dy * dy))
        return (dx / len, dy / len)
    }

    /// Finish line: vertical segment crossing the track at the bottom of the oval.
    public var finishLineStart: NormalizedPoint {
        NormalizedPoint(x: centerX, y: centerY + semiAxisB - trackWidthNormalized / 2)
    }

    public var finishLineEnd: NormalizedPoint {
        NormalizedPoint(x: centerX, y: centerY + semiAxisB + trackWidthNormalized / 2)
    }

    /// Polar angle of the finish-line crossing point (bottom of the oval).
    public var finishTheta: Double { .pi / 2 }
}

/// Renders synthetic 1:43 race frames: oval track, up to 8 cars with distinct body colors
/// and Micro QR roof stickers, tangent-aligned rotation, subtle lighting variation.
/// Deterministic: same (cars, time) always yields the same frame, so end-to-end tests
/// can assert exact lap counts.
public final class TrackSimulator: @unchecked Sendable {
    public let cars: [CarProfile]
    public let frameWidth: Int
    public let frameHeight: Int
    public let geometry: TrackGeometry
    /// Lap period in seconds per car (index-aligned with `cars`).
    public let lapSeconds: [Double]

    /// Pre-rendered QR stickers (with quiet zone) keyed by car id.
    private let stickers: [UUID: CGImage]

    public init(
        cars: [CarProfile],
        frameWidth: Int = 640,
        frameHeight: Int = 400,
        qrModuleSizePx: Int = 2,
        lapSecondsPerCar: [Double]? = nil,
        geometry: TrackGeometry = TrackGeometry()
    ) {
        self.cars = cars
        self.frameWidth = max(160, frameWidth)
        self.frameHeight = max(120, frameHeight)
        self.geometry = geometry
        // Default staggered lap periods: 4.00, 4.25, ... well above the 2.0 s cooldown.
        self.lapSeconds = lapSecondsPerCar ?? (0..<cars.count).map { 4.0 + 0.25 * Double($0) }

        var rendered: [UUID: CGImage] = [:]
        for car in cars where car.isEnabled {
            if let matrix = try? MicroQREncoder.encode(payload: car.qrPayload, format: .microQR) {
                if let image = try? MicroQREncoder.renderCGImage(
                    matrix: matrix,
                    moduleSizePx: qrModuleSizePx,
                    quietZoneModules: 2
                ) {
                    rendered[car.id] = image
                }
            }
        }
        self.stickers = rendered
    }

    public var enabledCars: [CarProfile] { cars.filter(\.isEnabled) }

    /// Calibration aligned with the simulated track: finish line at the bottom of the oval.
    public func defaultCalibration() -> CalibrationConfig {
        CalibrationConfig(
            finishLineStart: geometry.finishLineStart,
            finishLineEnd: geometry.finishLineEnd,
            corridorHalfWidth: 0.065,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0,
            hueTolerance: 18.0,
            saturationTolerance: 0.35,
            valueTolerance: 0.42,
            minBlobPixelCount: 25,
            qrUpscaleFactor: 2.5,
            qrRequireFinishCorridor: true
        )
    }

    /// Normalized center position of a car at simulation time `t` (seconds).
    public func carPosition(carId: UUID, at time: Double) -> NormalizedPoint? {
        guard let idx = cars.firstIndex(where: { $0.id == carId && $0.isEnabled }) else { return nil }
        return position(at: time, carIndex: idx)
    }

    public func position(at time: Double, carIndex: Int) -> NormalizedPoint {
        let period = lapSeconds[min(carIndex, lapSeconds.count - 1)]
        let startTheta = startTheta(carIndex: carIndex)
        let theta = startTheta + 2.0 * .pi * time / period
        return geometry.point(atTheta: theta)
    }

    /// Travel direction angle (radians) of a car at simulation time, in image space (y down).
    public func carHeading(carIndex: Int, at time: Double) -> Double {
        let period = lapSeconds[min(carIndex, lapSeconds.count - 1)]
        let theta = startTheta(carIndex: carIndex) + 2.0 * .pi * time / period
        let t = geometry.tangent(atTheta: theta)
        // Image space y is flipped relative to math coords.
        return atan2(-t.dy * Double(frameHeight), t.dx * Double(frameWidth))
    }

    /// Cars start half a slot past the finish line, so nobody begins exactly on the line
    /// (which would make the tracker's fast-pass branch count a phantom lap at t=0).
    private func startTheta(carIndex: Int) -> Double {
        geometry.finishTheta + 2.0 * .pi * (Double(carIndex) + 0.5) / Double(max(1, cars.count))
    }

    /// Renders one frame as a CGImage (RGBA, top-left origin in normalized coords).
    public func renderFrame(at time: Double) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bpr = frameWidth * 4
        var data = [UInt8](repeating: 0, count: bpr * frameHeight)
        guard let ctx = CGContext(
            data: &data,
            width: frameWidth,
            height: frameHeight,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw SimulatorError.renderFailed
        }

        // Canvas coordinates: y flipped (CGContext origin is bottom-left).
        let W = Double(frameWidth)
        let H = Double(frameHeight)
        func canvas(_ p: NormalizedPoint) -> CGPoint { CGPoint(x: p.x * W, y: (1.0 - p.y) * H) }

        // Background: dark infield/outfield.
        ctx.setFillColor(gray: 0.10, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

        // Track ring: stroked oval centerline.
        let g = geometry
        ctx.addEllipse(in: CGRect(
            x: (g.centerX - g.semiAxisA) * W,
            y: (1.0 - (g.centerY + g.semiAxisB)) * H,
            width: 2 * g.semiAxisA * W,
            height: 2 * g.semiAxisB * H
        ))
        ctx.setStrokeColor(red: 0.34, green: 0.34, blue: 0.36, alpha: 1.0)
        ctx.setLineWidth(g.trackWidthNormalized * H)
        ctx.strokePath()

        // Finish line: white dashed segment across the track at the bottom.
        let flStart = canvas(g.finishLineStart)
        let flEnd = canvas(g.finishLineEnd)
        ctx.setStrokeColor(gray: 0.95, alpha: 1.0)
        ctx.setLineWidth(3.0)
        ctx.setLineDash(phase: 0, lengths: [6.0, 6.0])
        ctx.move(to: flStart)
        ctx.addLine(to: flEnd)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        // Cars bunch at the finish line when lap periods differ, so sprites overlap.
        // Draw farther-from-finish-line cars first so the car closest to the line
        // (i.e. the one crossing right now) ends up on top: its color blob and roof
        // QR sticker stay fully visible to the detectors, while neighbors remain
        // as visible slivers well above minBlobPixelCount. Each car's crossing is
        // recorded at the instant it is closest to the line, which is exactly when
        // it is drawn on top.
        let drawOrder = cars.enumerated()
            .filter { $0.element.isEnabled }
            .map { idx, car in (idx: idx, car: car, dist: abs(position(at: time, carIndex: idx).x - geometry.centerX)) }
            .sorted { $0.dist > $1.dist }

        for entry in drawOrder {
            let pos = position(at: time, carIndex: entry.idx)
            let heading = carHeading(carIndex: entry.idx, at: time)
            drawCar(ctx: ctx, car: entry.car, center: canvas(pos), heading: heading, sticker: stickers[entry.car.id])
        }

        // Subtle deterministic lighting variation (±4%, slow sinusoid).
        let gain = 1.0 + 0.04 * sin(2.0 * .pi * 0.5 * time)
        if gain < 1.0 {
            ctx.setFillColor(gray: 0.0, alpha: 1.0 - gain)
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        } else if gain > 1.0 {
            ctx.setFillColor(gray: 1.0, alpha: gain - 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        }

        guard let image = ctx.makeImage() else { throw SimulatorError.renderFailed }
        return image
    }

    /// Renders one frame as a BGRA `CVPixelBuffer` (camera-pipeline compatible).
    public func renderPixelBuffer(at time: Double) throws -> CVPixelBuffer {
        let cgImage = try renderFrame(at: time)
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            nil,
            frameWidth,
            frameHeight,
            kCVPixelFormatType_32BGRA,
            nil,
            &buffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else {
            throw SimulatorError.pixelBufferFailed
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw SimulatorError.pixelBufferFailed
        }
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let dst = base.assumingMemoryBound(to: UInt8.self)

        // Source RGBA via CGContext draw, then swap R/B into BGRA order.
        var src = [UInt8](repeating: 0, count: bpr * frameHeight)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let srcCtx = CGContext(
            data: &src,
            width: frameWidth,
            height: frameHeight,
            bitsPerComponent: 8,
            bytesPerRow: frameWidth * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw SimulatorError.renderFailed
        }
        srcCtx.draw(cgImage, in: CGRect(x: 0, y: 0, width: frameWidth, height: frameHeight))

        for row in 0..<frameHeight {
            for col in 0..<frameWidth {
                let s = row * frameWidth * 4 + col * 4
                let d = row * bpr + col * 4
                dst[d] = src[s + 2]     // B
                dst[d + 1] = src[s + 1] // G
                dst[d + 2] = src[s]     // R
                dst[d + 3] = 255        // A
            }
        }
        return pixelBuffer
    }

    private func drawCar(
        ctx: CGContext,
        car: CarProfile,
        center: CGPoint,
        heading: Double,
        sticker: CGImage?
    ) {
        let rgb = car.calibratedColor.rgbComponents
        let lengthPx = max(30.0, Double(frameWidth) * 0.080)   // ~51 px at 640
        let widthPx = max(22.0, Double(frameHeight) * 0.100)   // ~40 px at 400

        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: heading)

        // Body: rounded rectangle aligned with the track tangent.
        let bodyRect = CGRect(x: -lengthPx / 2, y: -widthPx / 2, width: lengthPx, height: widthPx)
        ctx.setFillColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
        let radius = min(widthPx / 2, lengthPx / 4)
        ctx.addPath(CGPath(roundedRect: bodyRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()

        // Roof Micro QR sticker (white quiet-zone square included by the renderer).
        if let sticker {
            // Native sticker size (no resampling) so tiny QR modules stay crisp.
            let side = min(lengthPx, widthPx)
            ctx.draw(
                sticker,
                in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
            )
        }
        ctx.restoreGState()
    }
}

public enum SimulatorError: Error {
    case renderFailed
    case pixelBufferFailed
}