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
    ///
    /// FeaturePrint distances vary with how diverse a car's stored calibration
    /// snapshots are (observed ~0.4-1.2 between snapshots of the same car). The
    /// normalisation scale follows the reference spread so genuine snapshots stay
    /// above the visual veto gate, while a small bounded factor keeps unrelated
    /// objects just outside a noisy reference set from being inflated into matches.
    public static func bestSimilarity(
        candidate: VNFeaturePrintObservation,
        referenceSamplesData: [Data]
    ) -> Double {
        guard !referenceSamplesData.isEmpty else { return 0.0 }
        let references = cachedReferences(referenceSamplesData)
        guard !references.observations.isEmpty else { return 0.0 }

        var minDistance = Float.greatestFiniteMagnitude
        var compared = false
        for ref in references.observations {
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

        // Keep a floor for single-shot references, and scale with the reference
        // spread (1.4x) so every stored snapshot scores ~0.29+ against its own set
        // (never vetoed), while objects outside the spread stay below the veto gate.
        let scale = Double(max(0.68, references.maxSpread * 1.4))
        let similarity = 1.0 - Double(minDistance) / scale
        return max(0.0, min(1.0, similarity))
    }

    private struct ReferenceKey: Hashable {
        let count: Int
        let fingerprint: UInt64
    }

    private struct CachedReferences {
        let observations: [VNFeaturePrintObservation]
        let maxSpread: Float
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var referenceCache: [ReferenceKey: CachedReferences] = [:]

    /// FNV-1a over the ENTIRE content of every sample. Archived FeaturePrint blobs
    /// share identical plist headers/trailers and (for same-sized crops) identical
    /// byte counts, so hashing only the prefix/suffix collided across genuinely
    /// different reference sets and served stale cached observations. Hashing the
    /// full payload makes each distinct set produce a distinct key.
    private static func referenceKey(for dataArray: [Data]) -> ReferenceKey {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for data in dataArray {
            hash ^= UInt64(data.count)
            hash = hash &* 1_099_511_628_211
            data.withUnsafeBytes { raw in
                for byte in raw {
                    hash ^= UInt64(byte)
                    hash = hash &* 1_099_511_628_211
                }
            }
        }
        return ReferenceKey(count: dataArray.count, fingerprint: hash)
    }

    private static func cachedReferences(_ dataArray: [Data]) -> CachedReferences {
        let key = referenceKey(for: dataArray)
        cacheLock.lock()
        if let cached = referenceCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        var observations: [VNFeaturePrintObservation] = []
        observations.reserveCapacity(dataArray.count)
        for data in dataArray {
            if let obs = decodeObservation(from: data) {
                observations.append(obs)
            }
        }
        var maxSpread: Float = 0
        if observations.count > 1 {
            for i in 0..<observations.count {
                for j in (i + 1)..<observations.count {
                    var dist: Float = 0
                    if (try? observations[i].computeDistance(&dist, to: observations[j])) != nil {
                        maxSpread = max(maxSpread, dist)
                    }
                }
            }
        }
        let entry = CachedReferences(observations: observations, maxSpread: maxSpread)
        cacheLock.lock()
        if referenceCache.count > 64 { referenceCache.removeAll(keepingCapacity: true) }
        referenceCache[key] = entry
        cacheLock.unlock()
        return entry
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
