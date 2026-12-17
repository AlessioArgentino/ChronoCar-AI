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

    /// Extracts several FeaturePrint snapshots over the whole calibration rectangle
    /// (exact, slightly expanded and slightly shrunk) so matching tolerates small
    /// framing differences between calibration and live blob crops.
    public static func extractFeaturePrintVariants(
        from frame: PixelFrame,
        normalizedRect: CGRect
    ) -> [Data] {
        let variants: [CGRect] = [
            normalizedRect,
            normalizedRect.insetBy(dx: -0.015, dy: -0.015),
            normalizedRect.insetBy(dx: 0.015, dy: 0.015)
        ]
        var results: [Data] = []
        for rect in variants {
            guard rect.width >= 0.01, rect.height >= 0.01 else { continue }
            let clamped = CGRect(
                x: max(0, rect.minX),
                y: max(0, rect.minY),
                width: min(1.0 - max(0, rect.minX), rect.width),
                height: min(1.0 - max(0, rect.minY), rect.height)
            )
            guard clamped.width >= 0.01, clamped.height >= 0.01 else { continue }
            if let data = extractFeaturePrintData(from: frame, normalizedRect: clamped) {
                results.append(data)
            }
        }
        return results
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
    /// FeaturePrint distances are normalised against the spread of the car's own reference snapshots
    /// (variants extracted from the same calibration box), so the gate adapts to the imagery:
    /// a slightly shifted live crop stays close to the references, while a different object with a
    /// similar palette sits far outside the reference spread.
    public static func bestSimilarity(
        candidate: VNFeaturePrintObservation,
        referenceSamplesData: [Data]
    ) -> Double {
        var refs: [VNFeaturePrintObservation] = []
        refs.reserveCapacity(referenceSamplesData.count)
        for data in referenceSamplesData {
            if let ref = decodeObservation(from: data) {
                refs.append(ref)
            }
        }
        guard !refs.isEmpty else { return 0.0 }

        var minDistance = Float.greatestFiniteMagnitude
        var compared = false
        for ref in refs {
            var dist: Float = 0
            do {
                try candidate.computeDistance(&dist, to: ref)
                if dist < minDistance { minDistance = dist }
                compared = true
            } catch {
                continue
            }
        }
        guard compared else { return 0.0 }

        var maxSpread: Float = 0
        if refs.count > 1 {
            for i in 0..<refs.count {
                for j in (i + 1)..<refs.count {
                    var dist: Float = 0
                    if (try? refs[i].computeDistance(&dist, to: refs[j])) != nil {
                        maxSpread = max(maxSpread, dist)
                    }
                }
            }
        }
        // Small floor keeps the gate meaningful when only a single snapshot exists.
        let scale = Double(max(0.5, maxSpread * 3.0))
        let similarity = 1.0 - Double(minDistance) / scale
        return max(0.0, min(1.0, similarity))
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
