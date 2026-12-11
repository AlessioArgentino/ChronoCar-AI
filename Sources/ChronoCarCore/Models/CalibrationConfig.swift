// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public struct NormalizedPoint: Codable, Equatable, Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = min(1.0, max(0.0, x))
        self.y = min(1.0, max(0.0, y))
    }
}

public enum CrossingDirection: String, Codable, CaseIterable, Sendable {
    case forward
    case reverse
    case either
}

public struct PointLineGeometry: Equatable, Sendable {
    /// Signed perpendicular distance in normalized [0..1] frame space.
    /// Positive on the left-hand normal side of segment A -> B.
    public let signedDistance: Double
    /// Projection factor along segment A -> B (0 = start, 1 = end).
    public let projectionT: Double
    /// True if within [0, 1] segment bounds (with small padding) and inside corridorHalfWidth.
    public let isInsideCorridor: Bool
}

public struct CalibrationConfig: Codable, Equatable, Sendable {
    public var finishLineStart: NormalizedPoint
    public var finishLineEnd: NormalizedPoint
    public var corridorHalfWidth: Double
    public var crossingDirection: CrossingDirection
    public var minLapIntervalSeconds: Double

    // Color detection tuning
    public var hueTolerance: Double
    public var saturationTolerance: Double
    public var valueTolerance: Double
    public var minBlobPixelCount: Int

    // Micro-QR detection tuning
    public var qrUpscaleFactor: Double
    public var qrRequireFinishCorridor: Bool

    public init(
        finishLineStart: NormalizedPoint = NormalizedPoint(x: 0.50, y: 0.16),
        finishLineEnd: NormalizedPoint = NormalizedPoint(x: 0.50, y: 0.84),
        corridorHalfWidth: Double = 0.065,
        crossingDirection: CrossingDirection = .either,
        minLapIntervalSeconds: Double = 2.0,
        hueTolerance: Double = 18.0,
        saturationTolerance: Double = 0.35,
        valueTolerance: Double = 0.42,
        minBlobPixelCount: Int = 40,
        qrUpscaleFactor: Double = 2.5,
        qrRequireFinishCorridor: Bool = true
    ) {
        self.finishLineStart = finishLineStart
        self.finishLineEnd = finishLineEnd
        self.corridorHalfWidth = min(0.25, max(0.015, corridorHalfWidth))
        self.crossingDirection = crossingDirection
        self.minLapIntervalSeconds = min(30.0, max(0.3, minLapIntervalSeconds))
        self.hueTolerance = min(60.0, max(3.0, hueTolerance))
        self.saturationTolerance = min(0.8, max(0.05, saturationTolerance))
        self.valueTolerance = min(0.8, max(0.05, valueTolerance))
        self.minBlobPixelCount = max(5, minBlobPixelCount)
        self.qrUpscaleFactor = min(4.0, max(1.0, qrUpscaleFactor))
        self.qrRequireFinishCorridor = qrRequireFinishCorridor
    }

    public func geometry(for point: NormalizedPoint, segmentMargin: Double = 0.08) -> PointLineGeometry {
        let dx = finishLineEnd.x - finishLineStart.x
        let dy = finishLineEnd.y - finishLineStart.y
        let lengthSq = dx * dx + dy * dy
        guard lengthSq > 1e-10 else {
            return PointLineGeometry(signedDistance: 0, projectionT: 0, isInsideCorridor: false)
        }
        let length = sqrt(lengthSq)
        let px = point.x - finishLineStart.x
        let py = point.y - finishLineStart.y

        let t = (px * dx + py * dy) / lengthSq
        // Left-hand normal (-dy, dx) / length
        let signedDist = (-dy * px + dx * py) / length
        let insideSegment = t >= -segmentMargin && t <= (1.0 + segmentMargin)
        let insideWidth = abs(signedDist) <= corridorHalfWidth

        return PointLineGeometry(
            signedDistance: signedDist,
            projectionT: t,
            isInsideCorridor: insideSegment && insideWidth
        )
    }
}
