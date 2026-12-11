// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreImage
import Vision

public enum QRDetector {
    private static let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

    public static func detect(
        in cgImage: CGImage,
        cars: [CarProfile],
        calibration: CalibrationConfig
    ) -> [CarDetection] {
        detect(in: PixelFrame(cgImage: cgImage), cars: cars, calibration: calibration)
    }

    public static func detect(
        in frame: PixelFrame,
        cars: [CarProfile],
        calibration: CalibrationConfig
    ) -> [CarDetection] {
        let enabledCars = cars.filter(\.isEnabled)
        guard frame.width > 0, frame.height > 0, !enabledCars.isEmpty,
              let baseCI = frame.makeCIImage() else {
            return []
        }

        // Map car payloads (case-insensitive)
        var payloadToCar: [String: CarProfile] = [:]
        for car in enabledCars {
            let key = car.qrPayload.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if !key.isEmpty {
                payloadToCar[key] = car
            }
        }
        guard !payloadToCar.isEmpty else { return [] }

        let extent = baseCI.extent
        let roiNorm: CGRect
        if calibration.qrRequireFinishCorridor {
            let pad = max(0.06, calibration.corridorHalfWidth * 1.4)
            let minX = max(0.0, min(calibration.finishLineStart.x, calibration.finishLineEnd.x) - pad)
            let maxX = min(1.0, max(calibration.finishLineStart.x, calibration.finishLineEnd.x) + pad)
            let minY = max(0.0, min(calibration.finishLineStart.y, calibration.finishLineEnd.y) - pad)
            let maxY = min(1.0, max(calibration.finishLineStart.y, calibration.finishLineEnd.y) + pad)
            roiNorm = CGRect(x: minX, y: minY, width: max(0.02, maxX - minX), height: max(0.02, maxY - minY))
        } else {
            roiNorm = CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        // Convert top-left normalized roiNorm to CIImage bottom-left pixel rect
        let cropRect = CGRect(
            x: extent.minX + roiNorm.minX * extent.width,
            y: extent.minY + (1.0 - roiNorm.maxY) * extent.height,
            width: roiNorm.width * extent.width,
            height: roiNorm.height * extent.height
        ).integral

        guard cropRect.width >= 8, cropRect.height >= 8 else { return [] }

        var processedCI = baseCI
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))

        let scale = calibration.qrUpscaleFactor
        if scale > 1.05 {
            if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                lanczos.setValue(processedCI, forKey: kCIInputImageKey)
                lanczos.setValue(scale, forKey: kCIInputScaleKey)
                lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                if let scaled = lanczos.outputImage {
                    processedCI = scaled
                }
            }
            if let unsharp = CIFilter(name: "CIUnsharpMask") {
                unsharp.setValue(processedCI, forKey: kCIInputImageKey)
                unsharp.setValue(1.1, forKey: kCIInputRadiusKey)
                unsharp.setValue(0.55, forKey: kCIInputIntensityKey)
                if let sharpened = unsharp.outputImage {
                    processedCI = sharpened
                }
            }
        }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.microQR, .qr]

        let handler = VNImageRequestHandler(ciImage: processedCI, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        var detections: [CarDetection] = []
        var seenCarIds = Set<UUID>()

        for obs in observations {
            guard let rawPayload = obs.payloadStringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased(),
                let car = payloadToCar[rawPayload] else {
                continue
            }
            if seenCarIds.contains(car.id) { continue }

            // Vision boundingBox is bottom-left normalized inside processedCI
            let vb = obs.boundingBox
            let cropTopY = 1.0 - (vb.minY + vb.height)
            let fullX = roiNorm.minX + vb.minX * roiNorm.width
            let fullY = roiNorm.minY + cropTopY * roiNorm.height
            let fullW = vb.width * roiNorm.width
            let fullH = vb.height * roiNorm.height

            let center = NormalizedPoint(x: fullX + fullW * 0.5, y: fullY + fullH * 0.5)
            if calibration.qrRequireFinishCorridor {
                let geom = calibration.geometry(for: center, segmentMargin: 0.12)
                if !geom.isInsideCorridor { continue }
            }

            seenCarIds.insert(car.id)
            detections.append(
                CarDetection(
                    carId: car.id,
                    carNumber: car.carNumber,
                    center: center,
                    boundingBox: CGRect(x: fullX, y: fullY, width: fullW, height: fullH),
                    confidence: Double(obs.confidence),
                    technology: .microQR,
                    decodedPayload: obs.payloadStringValue
                )
            )
        }

        return detections
    }
}
