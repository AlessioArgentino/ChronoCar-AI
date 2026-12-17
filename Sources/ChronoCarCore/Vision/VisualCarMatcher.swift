import Foundation
import CoreGraphics
import CoreImage
import Vision

public enum VisualCarMatcher {
    /// Extracts a serialized `VNFeaturePrintObservation` from a normalized top-left crop of `frame`.
    public static func extractFeaturePrintData(
        from frame: PixelFrame,
        normalizedRect: CGRect
    ) -> Data? {
        guard let ciImage = croppedCIImage(from: frame, normalizedRect: normalizedRect) else {
            return nil
        }
        return extractFeaturePrintData(from: ciImage)
    }

    public static func extractFeaturePrintData(from ciImage: CIImage) -> Data? {
        guard let observation = computeObservation(for: ciImage) else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: observation, requiringSecureCoding: true)
    }

    public static func computeObservation(for ciImage: CIImage) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first
        } catch {
            return nil
        }
    }

    public static func decodeObservation(from data: Data) -> VNFeaturePrintObservation? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data)
    }

    /// Returns similarity in [0, 1] between a candidate observation and a car's stored reference samples.
    public static func bestSimilarity(
        candidate: VNFeaturePrintObservation,
        referenceSamplesData: [Data]
    ) -> Double {
        var minDistance = Float.greatestFiniteMagnitude
        var compared = false

        for data in referenceSamplesData {
            guard let ref = decodeObservation(from: data) else { continue }
            var dist: Float = 0
            do {
                try candidate.computeDistance(&dist, to: ref)
                if dist < minDistance {
                    minDistance = dist
                }
                compared = true
            } catch {
                continue
            }
        }

        guard compared else { return 0.0 }
        // VNFeaturePrint distance: 0 = identical, ~4-10 = same car under shift/angle, ~18+ = different object
        return max(0.0, min(1.0, exp(-Double(minDistance) * 0.11)))
    }

    public static func croppedCIImage(from frame: PixelFrame, normalizedRect: CGRect, padding: Double = 0.0) -> CIImage? {
        guard let base = frame.makeCIImage() else { return nil }
        let extent = base.extent
        let rx = max(0.0, normalizedRect.minX - padding)
        let ry = max(0.0, normalizedRect.minY - padding)
        let rw = min(1.0 - rx, normalizedRect.width + padding * 2)
        let rh = min(1.0 - ry, normalizedRect.height + padding * 2)
        guard rw > 0.005, rh > 0.005 else { return nil }

        let cropRect = CGRect(
            x: extent.minX + rx * extent.width,
            y: extent.minY + (1.0 - (ry + rh)) * extent.height,
            width: rw * extent.width,
            height: rh * extent.height
        ).integral

        guard cropRect.width >= 4, cropRect.height >= 4 else { return nil }
        return base
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
    }
}
