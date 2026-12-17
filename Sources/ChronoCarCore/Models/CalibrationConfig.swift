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

/// Single user-facing precision control replacing the raw HSV tolerance sliders.
/// Internally scales the Lab distance gate; existing HSV fields remain as advanced overrides.
public enum CalibrationSensitivity: String, Codable, CaseIterable, Sendable, Identifiable {
    case prudent
    case balanced
    case permissive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .prudent: return "Prudente"
        case .balanced: return "Bilanciata"
        case .permissive: return "Permissiva"
        }
    }

    public var subtitle: String {
        switch self {
        case .prudent: return "Massima affidabilità: ignora colori solo vagamente simili"
        case .balanced: return "Equilibrata per la maggior parte delle piste (consigliata)"
        case .permissive: return "Accetta variazioni di luce/colore più ampie, più falsi positivi"
        }
    }

    /// Multiplier applied to the perceptual colour distance threshold.
    public var distanceFactor: Double {
        switch self {
        case .prudent: return 0.75
        case .balanced: return 1.0
        case .permissive: return 1.25
        }
    }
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

    // Color & Foreground detection tuning
    public var hueTolerance: Double
    public var saturationTolerance: Double
    public var valueTolerance: Double
    public var minBlobPixelCount: Int
    public var useBackgroundSubtraction: Bool
    public var backgroundSensitivity: Double
    public var useVisualMLMatching: Bool
    public var mlSimilarityWeight: Double
    public var minMatchConfidence: Double
    /// Global precision preset (drives the perceptual Lab distance gate).
    public var sensitivity: CalibrationSensitivity
    /// Minimum fraction of a blob's matched pixels that must belong to the assigned car.
    public var minBlobCoverage: Double
    /// Objects that stay within a tiny radius for this many seconds are treated as static and ignored.
    public var staticObjectSeconds: Double
    /// Learned "this is not a car" colour swatches (cones, flags, track decorations...).
    public var excludedColors: [HSVColor]

    // Micro-QR detection tuning
    public var qrUpscaleFactor: Double
    public var qrRequireFinishCorridor: Bool

    public init(
        finishLineStart: NormalizedPoint = NormalizedPoint(x: 0.50, y: 0.16),
        finishLineEnd: NormalizedPoint = NormalizedPoint(x: 0.50, y: 0.84),
        corridorHalfWidth: Double = 0.065,
        crossingDirection: CrossingDirection = .either,
        minLapIntervalSeconds: Double = 2.0,
        hueTolerance: Double = 14.0,
        saturationTolerance: Double = 0.36,
        valueTolerance: Double = 0.44,
        minBlobPixelCount: Int = 35,
        useBackgroundSubtraction: Bool = true,
        backgroundSensitivity: Double = 0.16,
        useVisualMLMatching: Bool = true,
        mlSimilarityWeight: Double = 0.50,
        minMatchConfidence: Double = 0.35,
        sensitivity: CalibrationSensitivity = .balanced,
        minBlobCoverage: Double = 0.45,
        staticObjectSeconds: Double = 1.0,
        excludedColors: [HSVColor] = [],
        qrUpscaleFactor: Double = 2.5,
        qrRequireFinishCorridor: Bool = true
    ) {
        self.finishLineStart = finishLineStart
        self.finishLineEnd = finishLineEnd
        self.corridorHalfWidth = min(0.25, max(0.015, corridorHalfWidth))
        self.crossingDirection = crossingDirection
        self.minLapIntervalSeconds = min(30.0, max(0.3, minLapIntervalSeconds))
        self.hueTolerance = min(65.0, max(3.0, hueTolerance))
        self.saturationTolerance = min(0.9, max(0.05, saturationTolerance))
        self.valueTolerance = min(0.9, max(0.05, valueTolerance))
        self.minBlobPixelCount = max(5, minBlobPixelCount)
        self.useBackgroundSubtraction = useBackgroundSubtraction
        self.backgroundSensitivity = min(0.5, max(0.05, backgroundSensitivity))
        self.useVisualMLMatching = useVisualMLMatching
        self.mlSimilarityWeight = min(1.0, max(0.0, mlSimilarityWeight))
        self.minMatchConfidence = min(0.85, max(0.10, minMatchConfidence))
        self.sensitivity = sensitivity
        self.minBlobCoverage = min(0.95, max(0.10, minBlobCoverage))
        self.staticObjectSeconds = min(10.0, max(0.25, staticObjectSeconds))
        self.excludedColors = Array(excludedColors.prefix(8))
        self.qrUpscaleFactor = min(4.0, max(1.0, qrUpscaleFactor))
        self.qrRequireFinishCorridor = qrRequireFinishCorridor
    }

    private enum CodingKeys: String, CodingKey {
        case finishLineStart, finishLineEnd, corridorHalfWidth, crossingDirection, minLapIntervalSeconds
        case hueTolerance, saturationTolerance, valueTolerance, minBlobPixelCount
        case useBackgroundSubtraction, backgroundSensitivity, useVisualMLMatching, mlSimilarityWeight, minMatchConfidence
        case sensitivity, minBlobCoverage, staticObjectSeconds, excludedColors
        case qrUpscaleFactor, qrRequireFinishCorridor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CalibrationConfig()
        finishLineStart = try c.decodeIfPresent(NormalizedPoint.self, forKey: .finishLineStart) ?? defaults.finishLineStart
        finishLineEnd = try c.decodeIfPresent(NormalizedPoint.self, forKey: .finishLineEnd) ?? defaults.finishLineEnd
        corridorHalfWidth = try c.decodeIfPresent(Double.self, forKey: .corridorHalfWidth) ?? defaults.corridorHalfWidth
        crossingDirection = try c.decodeIfPresent(CrossingDirection.self, forKey: .crossingDirection) ?? defaults.crossingDirection
        minLapIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .minLapIntervalSeconds) ?? defaults.minLapIntervalSeconds
        hueTolerance = try c.decodeIfPresent(Double.self, forKey: .hueTolerance) ?? defaults.hueTolerance
        saturationTolerance = try c.decodeIfPresent(Double.self, forKey: .saturationTolerance) ?? defaults.saturationTolerance
        valueTolerance = try c.decodeIfPresent(Double.self, forKey: .valueTolerance) ?? defaults.valueTolerance
        minBlobPixelCount = try c.decodeIfPresent(Int.self, forKey: .minBlobPixelCount) ?? defaults.minBlobPixelCount
        useBackgroundSubtraction = try c.decodeIfPresent(Bool.self, forKey: .useBackgroundSubtraction) ?? defaults.useBackgroundSubtraction
        backgroundSensitivity = try c.decodeIfPresent(Double.self, forKey: .backgroundSensitivity) ?? defaults.backgroundSensitivity
        useVisualMLMatching = try c.decodeIfPresent(Bool.self, forKey: .useVisualMLMatching) ?? defaults.useVisualMLMatching
        mlSimilarityWeight = try c.decodeIfPresent(Double.self, forKey: .mlSimilarityWeight) ?? defaults.mlSimilarityWeight
        minMatchConfidence = try c.decodeIfPresent(Double.self, forKey: .minMatchConfidence) ?? defaults.minMatchConfidence
        sensitivity = try c.decodeIfPresent(CalibrationSensitivity.self, forKey: .sensitivity) ?? defaults.sensitivity
        minBlobCoverage = try c.decodeIfPresent(Double.self, forKey: .minBlobCoverage) ?? defaults.minBlobCoverage
        staticObjectSeconds = try c.decodeIfPresent(Double.self, forKey: .staticObjectSeconds) ?? defaults.staticObjectSeconds
        excludedColors = try c.decodeIfPresent([HSVColor].self, forKey: .excludedColors) ?? defaults.excludedColors
        qrUpscaleFactor = try c.decodeIfPresent(Double.self, forKey: .qrUpscaleFactor) ?? defaults.qrUpscaleFactor
        qrRequireFinishCorridor = try c.decodeIfPresent(Bool.self, forKey: .qrRequireFinishCorridor) ?? defaults.qrRequireFinishCorridor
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
