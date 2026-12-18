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
        var originSignedDistance: Double
        /// Set when the car leaves the tracking zone (observation gap) after a crossing
        /// and is seen again. That proves it travelled a full lap and came back, so the
        /// lap-interval cooldown must NOT block the next crossing (fast cars).
        var awaySinceLastCross: Bool
        /// Direction of the last counted crossing: +1 forward (- to +), -1 reverse.
        /// A re-entry after a completed lap always lands on the side the car
        /// approached from, i.e. opposite to this direction.
        var lastCrossingDirection: Int
    }

    /// Dedicated gate state for decoded roof QR stickers. A QR code is only
    /// decoded while the car passes the finish line, so observations are sparse
    /// and often all land on the same side of the line (or just one frame per
    /// lap). The colour tracker's two-sided continuous-pass logic would swallow
    /// those laps completely. The gate state counts one crossing per pass,
    /// using detections close to the line for accurate timing and the last
    /// in-corridor detection as a fallback when the sticker was only readable
    /// once.
    private struct QRGateState: Sendable {
        var lastSeenTimestamp: Double
        var lastCountedTimestamp: Double?
        var armed: Bool
        var lastCenter: NormalizedPoint
        var lastSignedDistance: Double
        var pendingEvent: CrossingEvent?
    }

    private var states: [UUID: TrackedCarState] = [:]
    private var qrStates: [UUID: QRGateState] = [:]

    /// Maximum gap between observations that can still be considered the same
    /// continuous pass across the line.
    private let maxObservationGap: Double = 0.75
    /// Minimum displacement between two observations to accept a sign change;
    /// rejects sub-pixel centroid jitter from static objects (cones, signs...)
    /// while still accepting fast passes that the corridor only catches in 2 frames.
    private let minCrossingDisplacement: Double = 0.006
    /// Displacement (normalized units) that proves a car travelled away and came back
    /// on the opposite side of the line: a genuine new lap. Ordinary per-frame motion
    /// near the line is far below this, so jitter and single-frame crossings never
    /// qualify, while a completed lap (which spans the whole track) always does.
    private let awayJumpThreshold: Double = 0.20
    /// Absence longer than this re-arms the QR gate for a new pass.
    private let qrRearmGap: Double = 0.60

    public init() {}

    public mutating func reset() {
        states.removeAll()
        qrStates.removeAll()
    }

    public mutating func process(
        detections: [CarDetection],
        timestamp: Double,
        calibration: CalibrationConfig
    ) -> [CrossingEvent] {
        var events = flushStaleQRGates(at: timestamp, calibration: calibration)
        let trackingHalfWidth = calibration.corridorHalfWidth * 2.2

        for detection in detections {
            if detection.technology == .microQR {
                events.append(contentsOf: processQRDetection(
                    detection,
                    timestamp: timestamp,
                    calibration: calibration
                ))
                continue
            }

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
                originCenter: detection.center,
                originSignedDistance: geom.signedDistance,
                awaySinceLastCross: false,
                lastCrossingDirection: 0
            )

            let gap = timestamp - state.lastSeenTimestamp
            let isContinuous = gap >= 0 && gap <= maxObservationGap && state.observationCount > 0

            let currSD = geom.signedDistance
            let prevSD = state.lastSignedDistance
            let stepDisplacement = hypot(
                detection.center.x - state.lastCenter.x,
                detection.center.y - state.lastCenter.y
            )

            // A genuine new lap: after a crossing the car was last seen on one side of the
            // line, and it is now seen on the OPPOSITE side after being away (an observation
            // gap or a large positional jump). That proves it travelled a full lap and came
            // back, so the lap-interval cooldown must NOT block the next crossing. This is
            // what lets very fast cars register every lap instead of every other. Keying off
            // the side change (not just the gap) keeps this robust when the zone-exit gap
            // lands exactly on maxObservationGap.
            let crossedForward = prevSD < 0 && currSD >= 0
            let crossedReverse = prevSD > 0 && currSD <= 0
            let sideFlipped = crossedForward || crossedReverse
            let flipDirection = crossedForward ? 1 : (crossedReverse ? -1 : 0)
            let hasPriorCross = state.lastCrossingTimestamp != nil
            let wentAway = !isContinuous || stepDisplacement >= awayJumpThreshold
            // Coming back on the approach side is the opposite side flip from the
            // previous crossing (a full lap return). A same-direction flip across
            // a gap is a crossing that happened while the car was briefly unseen.
            let isLapReturnSide = state.lastCrossingDirection != 0
                && flipDirection != state.lastCrossingDirection
            let reenteredAfterLap = hasPriorCross && sideFlipped && wentAway && isLapReturnSide

            let cooldownOK: Bool
            if reenteredAfterLap {
                cooldownOK = true
            } else if let lastCross = state.lastCrossingTimestamp {
                if state.awaySinceLastCross {
                    // The car left the tracking zone and came back: a genuine new lap,
                    // even if it happens sooner than the configured lap interval.
                    cooldownOK = true
                } else {
                    cooldownOK = (timestamp - lastCross) >= calibration.minLapIntervalSeconds
                }
            } else {
                cooldownOK = true
            }

            var triggered = false
            var crossingDirection = 0
            // Continuous passes count normally. A side flip across a gap also
            // counts when it follows the same travel direction as the previous
            // crossing (the lap completed while detection flickered/occluded),
            // but never when it is the opposite-side return of a fast lap.
            let canEvaluateCrossing = isContinuous || (sideFlipped && wentAway)
            if cooldownOK && canEvaluateCrossing && state.observationCount >= 1 && !reenteredAfterLap {
                let movementSinceOrigin = hypot(
                    detection.center.x - state.originCenter.x,
                    detection.center.y - state.originCenter.y
                )
                let signedTravelSinceOrigin = abs(currSD - state.originSignedDistance)
                let directional: Bool
                switch calibration.crossingDirection {
                case .forward: directional = crossedForward
                case .reverse: directional = crossedReverse
                case .either: directional = sideFlipped
                }
                // The car must have really moved during this continuous pass: a single
                // isolated detection or sub-pixel jitter near the line never counts.
                // Centroid quantisation can make one frame's step tiny, so total
                // displacement since the pass began is accepted as well.
                let moved = stepDisplacement >= minCrossingDisplacement
                    || (state.observationCount >= 2
                        && (movementSinceOrigin >= minCrossingDisplacement * 2
                            || signedTravelSinceOrigin >= minCrossingDisplacement * 2))
                if directional && moved {
                    triggered = true
                    crossingDirection = crossedForward ? 1 : -1
                }
            }

            if reenteredAfterLap {
                // The re-entry frame is NOT a crossing (the car is still approaching the
                // line). Reset the measurement baseline so the NEXT crossing is measured
                // from this re-entry point, and let it bypass the cooldown.
                state.awaySinceLastCross = true
                state.observationCount = 1
                state.originCenter = detection.center
                state.originSignedDistance = currSD
            } else if isContinuous {
                state.observationCount = min(10_000, state.observationCount + 1)
            } else {
                if state.lastCrossingTimestamp != nil {
                    // Gap since the previous crossing: the car was away (a full lap or a
                    // long occlusion). Remember it so the cooldown can be bypassed.
                    state.awaySinceLastCross = true
                }
                state.observationCount = 1
                state.originCenter = detection.center
                state.originSignedDistance = currSD
            }
            state.lastSignedDistance = currSD
            state.lastSeenTimestamp = timestamp
            state.lastCenter = detection.center

            if triggered {
                state.originCenter = detection.center
                state.originSignedDistance = geom.signedDistance
                state.lastCrossingTimestamp = timestamp
                state.lastCrossingDirection = crossingDirection
                state.awaySinceLastCross = false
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

    // MARK: - QR gate tracking

    /// Flushes a QR pass whose sticker was seen inside the corridor but never
    /// got close enough to the line to be counted immediately. Once the car
    /// has been absent long enough, the remembered in-corridor observation is
    /// emitted so the lap is not lost.
    private mutating func flushStaleQRGates(
        at timestamp: Double,
        calibration: CalibrationConfig
    ) -> [CrossingEvent] {
        var events: [CrossingEvent] = []
        for (carId, var state) in qrStates {
            guard let pending = state.pendingEvent,
                  timestamp - state.lastSeenTimestamp > qrRearmGap else {
                continue
            }
            if qrCooldownAllows(
                candidateTimestamp: pending.timestamp,
                lastCountedTimestamp: state.lastCountedTimestamp,
                calibration: calibration
            ) {
                events.append(pending)
                state.lastCountedTimestamp = pending.timestamp
            }
            state.pendingEvent = nil
            state.armed = false
            qrStates[carId] = state
        }
        return events
    }

    private mutating func processQRDetection(
        _ detection: CarDetection,
        timestamp: Double,
        calibration: CalibrationConfig
    ) -> [CrossingEvent] {
        var events: [CrossingEvent] = []
        let geom = calibration.geometry(for: detection.center, segmentMargin: 0.14)
        let withinSegment = geom.projectionT >= -0.14 && geom.projectionT <= 1.14
        guard withinSegment else { return events }

        let insideCorridor = abs(geom.signedDistance) <= calibration.corridorHalfWidth
        var state = qrStates[detection.carId] ?? QRGateState(
            lastSeenTimestamp: timestamp - 999.0,
            lastCountedTimestamp: nil,
            armed: true,
            lastCenter: detection.center,
            lastSignedDistance: geom.signedDistance,
            pendingEvent: nil
        )

        let gap = timestamp - state.lastSeenTimestamp
        if gap > qrRearmGap {
            // Start of a new pass. A previous pass that never got a close
            // observation is flushed first, in chronological order.
            if let pending = state.pendingEvent,
               qrCooldownAllows(
                   candidateTimestamp: pending.timestamp,
                   lastCountedTimestamp: state.lastCountedTimestamp,
                   calibration: calibration
               ) {
                events.append(pending)
                state.lastCountedTimestamp = pending.timestamp
            }
            state.pendingEvent = nil
            state.armed = true
        }

        if !insideCorridor {
            // A detection outside the gate proves the previous in-corridor
            // observation belongs to a completed pass.
            if let pending = state.pendingEvent,
               qrCooldownAllows(
                   candidateTimestamp: pending.timestamp,
                   lastCountedTimestamp: state.lastCountedTimestamp,
                   calibration: calibration
               ) {
                events.append(pending)
                state.lastCountedTimestamp = pending.timestamp
            }
            state.pendingEvent = nil
            state.armed = true
        } else if insideQRLineGate(geom, calibration: calibration) {
            if state.armed,
               qrCooldownAllows(
                   candidateTimestamp: timestamp,
                   lastCountedTimestamp: state.lastCountedTimestamp,
                   calibration: calibration
               ) {
                events.append(
                    CrossingEvent(
                        carId: detection.carId,
                        carNumber: detection.carNumber,
                        timestamp: timestamp,
                        technology: detection.technology,
                        confidence: detection.confidence
                    )
                )
                state.lastCountedTimestamp = timestamp
                state.armed = false
                state.pendingEvent = nil
            }
        } else if state.armed {
            // Inside the finish corridor but not close enough to the line for
            // a precise timestamp: remember it as a fallback for this pass.
            state.pendingEvent = CrossingEvent(
                carId: detection.carId,
                carNumber: detection.carNumber,
                timestamp: timestamp,
                technology: detection.technology,
                confidence: detection.confidence
            )
        }

        state.lastSeenTimestamp = timestamp
        state.lastCenter = detection.center
        state.lastSignedDistance = geom.signedDistance
        qrStates[detection.carId] = state
        return events
    }

    private func insideQRLineGate(
        _ geom: PointLineGeometry,
        calibration: CalibrationConfig
    ) -> Bool {
        let gateHalfWidth = min(0.05, max(0.025, calibration.corridorHalfWidth * 0.30))
        return geom.projectionT >= -0.02
            && geom.projectionT <= 1.02
            && abs(geom.signedDistance) <= gateHalfWidth
    }

    private func qrCooldownAllows(
        candidateTimestamp: Double,
        lastCountedTimestamp: Double?,
        calibration: CalibrationConfig
    ) -> Bool {
        guard let lastCounted = lastCountedTimestamp else { return true }
        let elapsed = candidateTimestamp - lastCounted
        let minimumInterval = calibration.minLapIntervalSeconds
        // A QR gate observation arrives only near the finish line; being absent
        // long enough means the car left and completed another lap, so fast
        // laps still count even when the configured cooldown is longer.
        let awayGap = max(qrRearmGap, min(1.0, minimumInterval))
        return elapsed >= minimumInterval || elapsed >= awayGap
    }
}
