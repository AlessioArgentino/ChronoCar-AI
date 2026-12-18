// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreImage
import Vision

public enum QRDetector {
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

        // Map car payloads (case-insensitive).
        var payloadToCar: [String: CarProfile] = [:]
        for car in enabledCars {
            let key = normalizedPayload(car.qrPayload)
            if !key.isEmpty {
                payloadToCar[key] = car
            }
        }
        guard !payloadToCar.isEmpty else { return [] }

        let extent = baseCI.extent
        let roiNorm: CGRect
        if calibration.qrRequireFinishCorridor {
            // Keep the scan region around the finish line, but cap the padding:
            // a wide corridor must not turn every frame into a huge upscale.
            let pad = max(0.05, min(0.18, calibration.corridorHalfWidth * 1.3))
            let minX = max(0.0, min(calibration.finishLineStart.x, calibration.finishLineEnd.x) - pad)
            let maxX = min(1.0, max(calibration.finishLineStart.x, calibration.finishLineEnd.x) + pad)
            let minY = max(0.0, min(calibration.finishLineStart.y, calibration.finishLineEnd.y) - pad)
            let maxY = min(1.0, max(calibration.finishLineStart.y, calibration.finishLineEnd.y) + pad)
            roiNorm = CGRect(x: minX, y: minY, width: max(0.02, maxX - minX), height: max(0.02, maxY - minY))
        } else {
            roiNorm = CGRect(x: 0, y: 0, width: 1, height: 1)
        }

        // Convert top-left normalized roiNorm to CIImage bottom-left pixel rect.
        let cropRect = CGRect(
            x: extent.minX + roiNorm.minX * extent.width,
            y: extent.minY + (1.0 - roiNorm.maxY) * extent.height,
            width: roiNorm.width * extent.width,
            height: roiNorm.height * extent.height
        ).integral

        guard cropRect.width >= 8, cropRect.height >= 8 else { return [] }

        let roiImage = baseCI
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))

        var detections: [CarDetection] = []
        var seenCarIds = Set<UUID>()

        func appendDetection(
            observationBox: CGRect,
            confidence: Double,
            payload: String,
            car: CarProfile
        ) {
            guard !seenCarIds.contains(car.id) else { return }

            // Vision boundingBox is bottom-left normalized inside the ROI.
            let cropTopY = 1.0 - (observationBox.minY + observationBox.height)
            let fullX = roiNorm.minX + observationBox.minX * roiNorm.width
            let fullY = roiNorm.minY + cropTopY * roiNorm.height
            let fullW = observationBox.width * roiNorm.width
            let fullH = observationBox.height * roiNorm.height
            let center = NormalizedPoint(x: fullX + fullW * 0.5, y: fullY + fullH * 0.5)

            if calibration.qrRequireFinishCorridor {
                let geom = calibration.geometry(for: center, segmentMargin: 0.12)
                guard geom.isInsideCorridor else { return }
            }

            seenCarIds.insert(car.id)
            detections.append(
                CarDetection(
                    carId: car.id,
                    carNumber: car.carNumber,
                    center: center,
                    boundingBox: CGRect(x: fullX, y: fullY, width: fullW, height: fullH),
                    confidence: confidence,
                    technology: .microQR,
                    decodedPayload: payload
                )
            )
        }

        // Fast path: decode codes at native resolution. This handles large,
        // crisp stickers without any upscale cost.
        for observation in barcodeObservations(in: roiImage) {
            guard let rawPayload = observation.payloadStringValue,
                  let car = payloadToCar[normalizedPayload(rawPayload)] else {
                continue
            }
            appendDetection(
                observationBox: observation.boundingBox,
                confidence: Double(observation.confidence),
                payload: rawPayload,
                car: car
            )
        }

        // Robust fallback for the real world: a 1:43 roof sticker is tiny,
        // often rotated and slightly blurred. Vision can still find its square
        // outline with the rectangle detector even when the barcode decoder
        // fails. Perspective-correct, enlarge and sharpen each candidate, then
        // decode it. This is what keeps very small / diagonal stickers readable.
        if seenCarIds.count < min(2, payloadToCar.count) {
            for rectangle in rectangleObservations(in: roiImage) {
                if seenCarIds.count >= payloadToCar.count { break }
                guard isPlausibleQRCandidate(rectangle, extent: roiImage.extent) else { continue }
                guard let decoded = decodeBarcode(in: rectangle, image: roiImage) else { continue }
                guard let car = payloadToCar[normalizedPayload(decoded.payload)] else { continue }
                appendDetection(
                    observationBox: rectangle.boundingBox,
                    confidence: decoded.confidence,
                    payload: decoded.payload,
                    car: car
                )
            }
        }

        return detections
    }

    // MARK: - Vision passes

    private static func barcodeObservations(in image: CIImage) -> [VNBarcodeObservation] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.microQR, .qr]
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return request.results ?? []
    }

    private static func rectangleObservations(in image: CIImage) -> [VNRectangleObservation] {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.30
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.004
        request.minimumConfidence = 0.18
        request.quadratureTolerance = 50
        request.maximumObservations = 20
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return request.results ?? []
    }

    private static func decodeBarcode(
        in rectangle: VNRectangleObservation,
        image: CIImage
    ) -> (payload: String, confidence: Double)? {
        guard let correction = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        let extent = image.extent
        func pixelPoint(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: extent.minX + point.x * extent.width,
                y: extent.minY + point.y * extent.height
            )
        }

        correction.setValue(image, forKey: kCIInputImageKey)
        correction.setValue(CIVector(cgPoint: pixelPoint(rectangle.topLeft)), forKey: "inputTopLeft")
        correction.setValue(CIVector(cgPoint: pixelPoint(rectangle.topRight)), forKey: "inputTopRight")
        correction.setValue(CIVector(cgPoint: pixelPoint(rectangle.bottomLeft)), forKey: "inputBottomLeft")
        correction.setValue(CIVector(cgPoint: pixelPoint(rectangle.bottomRight)), forKey: "inputBottomRight")

        guard var crop = correction.outputImage else { return nil }
        let cropExtent = crop.extent
        guard cropExtent.width >= 2, cropExtent.height >= 2 else { return nil }
        crop = crop.transformed(by: CGAffineTransform(translationX: -cropExtent.minX, y: -cropExtent.minY))

        // Enlarge the tiny sticker to a size where the 13/15/21 modules are
        // comfortably above one pixel each. The target scales with the user's
        // existing QR upscale preference.
        let targetSide = 240.0
        let side = max(crop.extent.width, crop.extent.height)
        if side < targetSide {
            let scale = min(12.0, targetSide / max(1.0, side))
            if let lanczos = CIFilter(name: "CILanczosScaleTransform") {
                lanczos.setValue(crop, forKey: kCIInputImageKey)
                lanczos.setValue(scale, forKey: kCIInputScaleKey)
                lanczos.setValue(1.0, forKey: kCIInputAspectRatioKey)
                if let scaled = lanczos.outputImage {
                    crop = scaled
                }
            }
        }
        if let unsharp = CIFilter(name: "CIUnsharpMask") {
            unsharp.setValue(crop, forKey: kCIInputImageKey)
            unsharp.setValue(1.5, forKey: kCIInputRadiusKey)
            unsharp.setValue(0.8, forKey: kCIInputIntensityKey)
            if let sharpened = unsharp.outputImage {
                crop = sharpened
            }
        }

        guard let observation = barcodeObservations(in: crop).first,
              let payload = observation.payloadStringValue else {
            return nil
        }
        return (payload, Double(observation.confidence))
    }

    private static func isPlausibleQRCandidate(
        _ observation: VNRectangleObservation,
        extent: CGRect
    ) -> Bool {
        // Measure geometry in PIXEL space, not ROI-normalized space: a narrow
        // finish-line ROI stretches the normalized axes and can make a square
        // sticker look like a thin sliver. Real pixel dimensions are truthful.
        let box = observation.boundingBox
        let pixelWidth = box.width * extent.width
        let pixelHeight = box.height * extent.height
        let minSide = min(pixelWidth, pixelHeight)
        let maxSide = max(pixelWidth, pixelHeight)
        guard maxSide > 4.0 else { return false }
        guard minSide / maxSide >= 0.30 else { return false }
        // Avoid spending time on giant false rectangles (track edges, screens).
        let areaFraction = (pixelWidth / extent.width) * (pixelHeight / extent.height)
        guard areaFraction <= 0.30 else { return false }
        return true
    }

    private static func normalizedPayload(_ payload: String) -> String {
        payload.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
