import Foundation

public struct CrossingEvent: Equatable, Sendable {
    public let carId: UUID
    public let carNumber: Int
    public let timestamp: Double
    public let technology: RecognitionTechnology
    public let confidence: Double

    public init(
        carId: UUID,
        carNumber: Int,
        timestamp: Double,
        technology: RecognitionTechnology,
        confidence: Double
    ) {
        self.carId = carId
        self.carNumber = carNumber
        self.timestamp = timestamp
        self.technology = technology
        self.confidence = confidence
    }
}

public struct LineCrossingTracker: Sendable {
    private struct TrackedCarState: Sendable {
        var lastSignedDistance: Double
        var lastSeenTimestamp: Double
        var lastCrossingTimestamp: Double?
        var observationCount: Int
        var lastCenter: NormalizedPoint
        var originCenter: NormalizedPoint
    }

    private var states: [UUID: TrackedCarState] = [:]

    /// Maximum gap between observations that can still be considered the same
    /// continuous pass across the line.
    private let maxObservationGap: Double = 1.2
    /// Minimum displacement between two observations to accept a sign change;
    /// rejects sub-pixel centroid jitter from static objects (cones, signs...).
    private let minCrossingDisplacement: Double = 0.004

    public init() {}

    public mutating func reset() {
        states.removeAll()
    }

    public mutating func process(
        detections: [CarDetection],
        timestamp: Double,
        calibration: CalibrationConfig
    ) -> [CrossingEvent] {
        var events: [CrossingEvent] = []
        let trackingHalfWidth = calibration.corridorHalfWidth * 2.2

        for detection in detections {
            let geom = calibration.geometry(for: detection.center, segmentMargin: 0.14)
            let inTrackingZone = geom.projectionT >= -0.14
                && geom.projectionT <= 1.14
                && abs(geom.signedDistance) <= trackingHalfWidth

            guard inTrackingZone else { continue }

            var state = states[detection.carId] ?? TrackedCarState(
                lastSignedDistance: geom.signedDistance,
                lastSeenTimestamp: timestamp - 999.0,
                lastCrossingTimestamp: nil,
                observationCount: 0,
                lastCenter: detection.center,
                originCenter: detection.center
            )

            let gap = timestamp - state.lastSeenTimestamp
            let isContinuous = gap >= 0 && gap <= maxObservationGap && state.observationCount > 0

            let cooldownOK: Bool
            if let lastCross = state.lastCrossingTimestamp {
                cooldownOK = (timestamp - lastCross) >= calibration.minLapIntervalSeconds
            } else {
                cooldownOK = true
            }

            var triggered = false
            if cooldownOK && isContinuous && state.observationCount >= 1 {
                let prev = state.lastSignedDistance
                let curr = geom.signedDistance
                let displacement = hypot(
                    detection.center.x - state.lastCenter.x,
                    detection.center.y - state.lastCenter.y
                )
                let movementSinceOrigin = hypot(
                    detection.center.x - state.originCenter.x,
                    detection.center.y - state.originCenter.y
                )
                let crossedForward = prev < 0 && curr >= 0
                let crossedReverse = prev > 0 && curr <= 0
                let directional: Bool
                switch calibration.crossingDirection {
                case .forward: directional = crossedForward
                case .reverse: directional = crossedReverse
                case .either: directional = crossedForward || crossedReverse
                }
                // The car must have really moved during this continuous pass: a single
                // isolated detection or sub-pixel jitter near the line never counts.
                // Centroid quantisation can make one frame's step tiny, so total
                // displacement since the pass began is accepted as well.
                let moved = displacement >= minCrossingDisplacement
                    || (state.observationCount >= 2 && movementSinceOrigin >= minCrossingDisplacement * 2)
                if directional && moved {
                    triggered = true
                }
            }

            if isContinuous {
                state.observationCount = min(10_000, state.observationCount + 1)
            } else {
                state.observationCount = 1
                state.originCenter = detection.center
            }
            state.lastSignedDistance = geom.signedDistance
            state.lastSeenTimestamp = timestamp
            state.lastCenter = detection.center

            if triggered {
                state.originCenter = detection.center
                state.lastCrossingTimestamp = timestamp
                events.append(
                    CrossingEvent(
                        carId: detection.carId,
                        carNumber: detection.carNumber,
                        timestamp: timestamp,
                        technology: detection.technology,
                        confidence: detection.confidence
                    )
                )
            }
            states[detection.carId] = state
        }

        return events
    }
}
