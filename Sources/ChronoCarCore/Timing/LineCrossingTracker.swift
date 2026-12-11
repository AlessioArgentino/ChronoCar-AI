// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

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
    }

    private var states: [UUID: TrackedCarState] = [:]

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

        for detection in detections {
            let geom = calibration.geometry(for: detection.center)
            guard geom.isInsideCorridor else {
                // Keep track of approach side just outside the corridor if close enough
                if abs(geom.signedDistance) <= calibration.corridorHalfWidth * 2.2,
                   geom.projectionT >= -0.15 && geom.projectionT <= 1.15 {
                    var state = states[detection.carId] ?? TrackedCarState(
                        lastSignedDistance: geom.signedDistance,
                        lastSeenTimestamp: timestamp,
                        lastCrossingTimestamp: nil
                    )
                    state.lastSignedDistance = geom.signedDistance
                    state.lastSeenTimestamp = timestamp
                    states[detection.carId] = state
                }
                continue
            }

            var state = states[detection.carId] ?? TrackedCarState(
                lastSignedDistance: geom.signedDistance,
                lastSeenTimestamp: timestamp - 999.0,
                lastCrossingTimestamp: nil
            )

            let cooldownOK: Bool
            if let lastCross = state.lastCrossingTimestamp {
                cooldownOK = (timestamp - lastCross) >= calibration.minLapIntervalSeconds
            } else {
                cooldownOK = true
            }

            var triggered = false
            if cooldownOK {
                let hasRecentObservation = (timestamp - state.lastSeenTimestamp) <= 1.2
                if hasRecentObservation {
                    let prev = state.lastSignedDistance
                    let curr = geom.signedDistance
                    let crossedForward = prev < 0 && curr >= 0
                    let crossedReverse = prev > 0 && curr <= 0

                    switch calibration.crossingDirection {
                    case .forward:
                        triggered = crossedForward
                    case .reverse:
                        triggered = crossedReverse
                    case .either:
                        triggered = crossedForward || crossedReverse
                    }
                } else {
                    // Single-frame fast pass directly through the central trigger strip
                    let centralBand = calibration.corridorHalfWidth * 0.45
                    if calibration.crossingDirection == .either && abs(geom.signedDistance) <= centralBand {
                        triggered = true
                    }
                }
            }

            state.lastSignedDistance = geom.signedDistance
            state.lastSeenTimestamp = timestamp
            if triggered {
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
