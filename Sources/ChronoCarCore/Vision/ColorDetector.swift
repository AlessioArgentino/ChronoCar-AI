// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics

public enum ColorDetector {
    /// Samples median/circular-averaged HSV color around a normalized top-left point in a CGImage or PixelFrame.
    public static func sampleColor(
        from cgImage: CGImage,
        normalizedCenter: NormalizedPoint,
        sampleRadiusRatio: Double = 0.015
    ) -> HSVColor? {
        sampleColor(from: PixelFrame(cgImage: cgImage), normalizedCenter: normalizedCenter, sampleRadiusRatio: sampleRadiusRatio)
    }

    public static func sampleColor(
        from frame: PixelFrame,
        normalizedCenter: NormalizedPoint,
        sampleRadiusRatio: Double = 0.015
    ) -> HSVColor? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        let cx = Int(round(normalizedCenter.x * Double(frame.width - 1)))
        let cy = Int(round(normalizedCenter.y * Double(frame.height - 1)))
        let radius = max(2, Int(round(sampleRadiusRatio * Double(min(frame.width, frame.height)))))

        let minX = max(0, cx - radius)
        let maxX = min(frame.width - 1, cx + radius)
        let minY = max(0, cy - radius)
        let maxY = min(frame.height - 1, cy + radius)

        return frame.withUnsafeBytes { ptr, bpr, isBGRA in
            var sinSum = 0.0
            var cosSum = 0.0
            var sats: [Double] = []
            var vals: [Double] = []
            let totalCapacity = (maxX - minX + 1) * (maxY - minY + 1)
            sats.reserveCapacity(totalCapacity)
            vals.reserveCapacity(totalCapacity)

            for y in minY...maxY {
                let row = ptr + y * bpr
                for x in minX...maxX {
                    let off = x * 4
                    let r: Double
                    let g: Double
                    let b: Double
                    if isBGRA {
                        b = Double(row[off]) / 255.0
                        g = Double(row[off + 1]) / 255.0
                        r = Double(row[off + 2]) / 255.0
                    } else {
                        r = Double(row[off]) / 255.0
                        g = Double(row[off + 1]) / 255.0
                        b = Double(row[off + 2]) / 255.0
                    }
                    let hsv = fastRGBToHSV(r: r, g: g, b: b)
                    let rad = hsv.hue * .pi / 180.0
                    let weight = max(0.05, hsv.saturation)
                    sinSum += sin(rad) * weight
                    cosSum += cos(rad) * weight
                    sats.append(hsv.saturation)
                    vals.append(hsv.value)
                }
            }

            guard !sats.isEmpty else { return nil }
            var meanHue = atan2(sinSum, cosSum) * 180.0 / .pi
            if meanHue < 0 { meanHue += 360.0 }
            sats.sort()
            vals.sort()
            let medSat = sats[sats.count / 2]
            let medVal = vals[vals.count / 2]
            return HSVColor(hue: meanHue, saturation: medSat, value: medVal)
        } ?? nil
    }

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
        includeDebugMask: Bool = false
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

        let roi = corridorBoundingBox(calibration: calibration)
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
        }

        // Per-car spatial grid of matching pixels
        var carGrids = Array(repeating: [Int: CellStat](), count: enabledCars.count)
        let carRGBs = enabledCars.map(\.calibratedColor.rgbComponents)

        var maskBuffer: [UInt8]? = includeDebugMask
            ? [UInt8](repeating: 0, count: frame.width * frame.height * 4)
            : nil

        let wDouble = Double(frame.width)
        let hDouble = Double(frame.height)

        // Precompute segment geometry constants for fast inner loop
        let ax = calibration.finishLineStart.x
        let ay = calibration.finishLineStart.y
        let dx = calibration.finishLineEnd.x - ax
        let dy = calibration.finishLineEnd.y - ay
        let lenSq = dx * dx + dy * dy
        let len = sqrt(max(1e-12, lenSq))

        frame.withUnsafeBytes { ptr, bpr, isBGRA in
            for y in minY...maxY {
                let ny = (Double(y) + 0.5) / hDouble
                let py = ny - ay
                let row = ptr + y * bpr

                for x in minX...maxX {
                    let nx = (Double(x) + 0.5) / wDouble
                    let px = nx - ax

                    let t = (px * dx + py * dy) / max(1e-12, lenSq)
                    if t < -0.08 || t > 1.08 { continue }
                    let dist = abs((-dy * px + dx * py) / len)
                    if dist > calibration.corridorHalfWidth { continue }

                    let off = x * 4
                    let r: Double
                    let g: Double
                    let b: Double
                    if isBGRA {
                        b = Double(row[off]) / 255.0
                        g = Double(row[off + 1]) / 255.0
                        r = Double(row[off + 2]) / 255.0
                    } else {
                        r = Double(row[off]) / 255.0
                        g = Double(row[off + 1]) / 255.0
                        b = Double(row[off + 2]) / 255.0
                    }

                    let hsv = fastRGBToHSV(r: r, g: g, b: b)

                    var bestIdx: Int?
                    var bestScore = Double.greatestFiniteMagnitude

                    for idx in 0..<enabledCars.count {
                        let target = enabledCars[idx].calibratedColor
                        // Guard against neutral asphalt/shadow false matches when target is colorful
                        if target.saturation > 0.25 && hsv.saturation < 0.16 { continue }
                        if target.value > 0.25 && hsv.value < 0.14 { continue }

                        let dH = circularHueDist(hsv.hue, target.hue)
                        if dH > calibration.hueTolerance { continue }
                        let dS = abs(hsv.saturation - target.saturation)
                        if dS > calibration.saturationTolerance { continue }
                        let dV = abs(hsv.value - target.value)
                        if dV > calibration.valueTolerance { continue }

                        let score = (dH / calibration.hueTolerance) * 0.65
                            + (dS / calibration.saturationTolerance) * 0.20
                            + (dV / calibration.valueTolerance) * 0.15
                        if score < bestScore {
                            bestScore = score
                            bestIdx = idx
                        }
                    }

                    guard let matchedIdx = bestIdx else { continue }

                    let cellKey = (y / cellSize) * gridCols + (x / cellSize)
                    var cell = carGrids[matchedIdx][cellKey] ?? CellStat()
                    cell.count += 1
                    cell.sumX += x
                    cell.sumY += y
                    if x < cell.minX { cell.minX = x }
                    if x > cell.maxX { cell.maxX = x }
                    if y < cell.minY { cell.minY = y }
                    if y > cell.maxY { cell.maxY = y }
                    carGrids[matchedIdx][cellKey] = cell

                    if maskBuffer != nil {
                        let mOff = (y * frame.width + x) * 4
                        let rgb = carRGBs[matchedIdx]
                        maskBuffer![mOff] = UInt8(min(255, max(0, Int(rgb.red * 255))))
                        maskBuffer![mOff + 1] = UInt8(min(255, max(0, Int(rgb.green * 255))))
                        maskBuffer![mOff + 2] = UInt8(min(255, max(0, Int(rgb.blue * 255))))
                        maskBuffer![mOff + 3] = 200
                    }
                }
            }
        }

        // Connected-component clustering across grid cells per car to reject isolated specular noise
        var detections: [CarDetection] = []
        for idx in 0..<enabledCars.count {
            let cells = carGrids[idx]
            guard !cells.isEmpty else { continue }

            var visited = Set<Int>()
            var bestClusterCount = 0
            var bestSumX = 0
            var bestSumY = 0
            var bestMinX = Int.max
            var bestMaxX = Int.min
            var bestMinY = Int.max
            var bestMaxY = Int.min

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

                    let gx = key % gridCols
                    let gy = key / gridCols
                    for ny in max(0, gy - 1)...min(gridRows - 1, gy + 1) {
                        for nx in max(0, gx - 1)...min(gridCols - 1, gx + 1) {
                            let nKey = ny * gridCols + nx
                            if cells[nKey] != nil && !visited.contains(nKey) {
                                visited.insert(nKey)
                                queue.append(nKey)
                            }
                        }
                    }
                }

                if cCount > bestClusterCount {
                    bestClusterCount = cCount
                    bestSumX = cSumX
                    bestSumY = cSumY
                    bestMinX = cMinX
                    bestMaxX = cMaxX
                    bestMinY = cMinY
                    bestMaxY = cMaxY
                }
            }

            guard bestClusterCount >= calibration.minBlobPixelCount else { continue }

            let cx = (Double(bestSumX) / Double(bestClusterCount) + 0.5) / wDouble
            let cy = (Double(bestSumY) / Double(bestClusterCount) + 0.5) / hDouble
            let box = CGRect(
                x: Double(bestMinX) / wDouble,
                y: Double(bestMinY) / hDouble,
                width: Double(max(1, bestMaxX - bestMinX + 1)) / wDouble,
                height: Double(max(1, bestMaxY - bestMinY + 1)) / hDouble
            )
            let confidence = min(1.0, Double(bestClusterCount) / Double(max(1, calibration.minBlobPixelCount * 3)))
            let car = enabledCars[idx]
            detections.append(
                CarDetection(
                    carId: car.id,
                    carNumber: car.carNumber,
                    center: NormalizedPoint(x: cx, y: cy),
                    boundingBox: box,
                    confidence: confidence,
                    technology: .color
                )
            )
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

    public static func corridorBoundingBox(calibration: CalibrationConfig) -> CGRect {
        let pad = calibration.corridorHalfWidth + 0.05
        let minX = max(0.0, min(calibration.finishLineStart.x, calibration.finishLineEnd.x) - pad)
        let maxX = min(1.0, max(calibration.finishLineStart.x, calibration.finishLineEnd.x) + pad)
        let minY = max(0.0, min(calibration.finishLineStart.y, calibration.finishLineEnd.y) - pad)
        let maxY = min(1.0, max(calibration.finishLineStart.y, calibration.finishLineEnd.y) + pad)
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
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
