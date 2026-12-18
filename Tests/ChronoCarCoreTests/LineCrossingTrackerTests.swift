// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import Testing
@testable import ChronoCarCore

@Suite("Line Crossing Tracker")
struct LineCrossingTrackerTests {
    private func makeDetection(car: CarProfile, x: Double, y: Double) -> CarDetection {
        CarDetection(
            carId: car.id,
            carNumber: car.carNumber,
            center: NormalizedPoint(x: x, y: y),
            boundingBox: CGRect(x: x - 0.02, y: y - 0.02, width: 0.04, height: 0.04),
            confidence: 0.95,
            technology: .color
        )
    }

    @Test("Triggers crossing once when moving forward across finish line")
    func forwardCrossingTriggersOnce() {
        let car = CarProfile.defaultRoster()[0]
        // Line A(0.5, 0.2) -> B(0.5, 0.8). Normal points left (-x):
        // x=0.55 => signedDist = -0.05; x=0.45 => signedDist = +0.05
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .forward,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()

        // Move from negative signedDist (x=0.56) -> positive (x=0.44) = forward normal direction
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 1.0, calibration: config).isEmpty)
        let crossings = tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 1.05, calibration: config)
        #expect(crossings.count == 1)
        #expect(crossings.first?.carId == car.id)
    }

    @Test("Ignores reverse movement when direction is forward only")
    func ignoresReverseCrossingWhenForwardOnly() {
        let car = CarProfile.defaultRoster()[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .forward,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()

        // Move positive -> negative (reverse)
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 1.0, calibration: config).isEmpty)
        let crossings = tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 1.05, calibration: config)
        #expect(crossings.isEmpty)
    }

    @Test("Enforces minimum lap cooldown when car jitters on finish line")
    func cooldownPreventsDoubleCount() {
        let car = CarProfile.defaultRoster()[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.5
        )
        var tracker = LineCrossingTracker()

        _ = tracker.process(detections: [makeDetection(car: car, x: 0.55, y: 0.5)], timestamp: 1.0, calibration: config)
        let first = tracker.process(detections: [makeDetection(car: car, x: 0.45, y: 0.5)], timestamp: 1.1, calibration: config)
        #expect(first.count == 1)

        // Jitter back and forth at t=1.5 and t=2.0 (within 2.5s cooldown)
        let jitter1 = tracker.process(detections: [makeDetection(car: car, x: 0.55, y: 0.5)], timestamp: 1.5, calibration: config)
        let jitter2 = tracker.process(detections: [makeDetection(car: car, x: 0.45, y: 0.5)], timestamp: 2.0, calibration: config)
        #expect(jitter1.isEmpty)
        #expect(jitter2.isEmpty)

        // Valid crossing after cooldown (t=4.0)
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.55, y: 0.5)], timestamp: 3.9, calibration: config)
        let second = tracker.process(detections: [makeDetection(car: car, x: 0.45, y: 0.5)], timestamp: 4.0, calibration: config)
        #expect(second.count == 1)
    }

    @Test("Ignores isolated single-frame detection on the finish line (no fast-pass counting)")
    func singleFrameDetectionIsNotCounted() {
        let car = CarProfile.defaultRoster()[1]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.06,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()

        // A single detection right on the line must not create a phantom lap.
        let hits = tracker.process(detections: [makeDetection(car: car, x: 0.502, y: 0.5)], timestamp: 3.0, calibration: config)
        #expect(hits.isEmpty)
    }

    @Test("Moving across the finish line still counts even with a tiny centroid step on the crossing frame")
    func continuousPassWithQuantizedStepStillCounts() {
        let car = CarProfile.defaultRoster()[1]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()
        // Car approaches the line over several frames...
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.54, y: 0.5)], timestamp: 1.00, calibration: config).isEmpty)
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.52, y: 0.5)], timestamp: 1.02, calibration: config).isEmpty)
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.5005, y: 0.5)], timestamp: 1.04, calibration: config).isEmpty)
        // ...then a quantised centroid step of <0.004 crosses the line.
        let hits = tracker.process(detections: [makeDetection(car: car, x: 0.499, y: 0.5)], timestamp: 1.06, calibration: config)
        #expect(hits.count == 1)
    }

    @Test("Sub-threshold centroid jitter across the finish line never fires a crossing")
    func centroidJitterAcrossLineDoesNotTrigger() {
        let car = CarProfile.defaultRoster()[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 1.0
        )
        var tracker = LineCrossingTracker()
        var crossings = 0
        for step in 0..<120 {
            // Flickers back and forth ±0.002 around the line (0.004 total movement,
            // below the movement gate but above a detector's raw pixel noise).
            let x = step % 2 == 0 ? 0.502 : 0.498
            let t = Double(step) / 30.0
            crossings += tracker.process(
                detections: [makeDetection(car: car, x: x, y: 0.5)],
                timestamp: t,
                calibration: config
            ).count
        }
        #expect(crossings == 0)
    }

    @Test("Ignores detections outside the finish line segment corridor")
    func ignoresOutsideCorridor() {
        let car = CarProfile.defaultRoster()[2]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.05,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()

        // Above finish line segment (y=0.05)
        let outY = tracker.process(detections: [makeDetection(car: car, x: 0.5, y: 0.05)], timestamp: 1.0, calibration: config)
        // Too far horizontally from finish line (x=0.7)
        let outX = tracker.process(detections: [makeDetection(car: car, x: 0.7, y: 0.5)], timestamp: 2.0, calibration: config)
        #expect(outY.isEmpty)
        #expect(outX.isEmpty)
    }

    @Test("Triggers crossing when fast car steps from inside corridor to outside opposite side on next frame")
    func fastCarCrossesAcrossCorridorBoundary() {
        let car = CarProfile.defaultRoster()[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.05,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()

        // Frame 1: inside corridor on right side (x=0.53 -> signedDist = -0.03)
        let step1 = tracker.process(detections: [makeDetection(car: car, x: 0.53, y: 0.5)], timestamp: 1.0, calibration: config)
        #expect(step1.isEmpty)

        // Frame 2: fast car already stepped just past corridor on left side (x=0.43 -> signedDist = +0.07 > 0.05)
        let step2 = tracker.process(detections: [makeDetection(car: car, x: 0.43, y: 0.5)], timestamp: 1.033, calibration: config)
        #expect(step2.count == 1)
    }

    @Test("Consecutive fast laps within the cooldown both count after the car goes away and returns")
    func consecutiveFastLapsWithinCooldownBothCount() {
        let car = CarProfile.defaultRoster()[0]
        // Field-like config: wide corridor and a short lap-interval cooldown that is
        // LONGER than the car's true lap period, the exact setup that used to swallow
        // every other fast lap.
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.2,
            crossingDirection: .either,
            minLapIntervalSeconds: 1.03
        )
        var tracker = LineCrossingTracker()

        // Lap 1: approach from the right and cross forward.
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 0.90, calibration: config)
        let first = tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 0.95, calibration: config)
        #expect(first.count == 1)

        // The car completes a full lap: it disappears, then re-enters on the RIGHT side
        // (opposite of where lap 1 left it) and approaches the line smoothly.
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.72, y: 0.5)], timestamp: 1.80, calibration: config)
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.62, y: 0.5)], timestamp: 1.85, calibration: config)
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 1.90, calibration: config)

        // Lap 2: cross forward again only 1.00s after lap 1 — inside the 1.03s cooldown,
        // but genuine because the car went away and came back on the opposite side.
        let second = tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 1.95, calibration: config)
        #expect(second.count == 1)
    }

    @Test("Slow car crossing during a detection gap still registers one lap")
    func slowCarCrossingAfterDetectionGapStillCounts() {
        let car = CarProfile.defaultRoster()[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 1.0
        )
        var tracker = LineCrossingTracker()

        // Approaching from the right, then detection drops out for 0.9 s while the
        // slow car finishes crossing and is re-seen on the left.
        #expect(tracker.process(detections: [makeDetection(car: car, x: 0.54, y: 0.5)], timestamp: 1.0, calibration: config).isEmpty)
        let crossings = tracker.process(detections: [makeDetection(car: car, x: 0.46, y: 0.5)], timestamp: 1.9, calibration: config)
        #expect(crossings.count == 1)
    }

    @Test("Fast reverse laps within the cooldown also register every pass")
    func consecutiveFastReverseLapsBothCount() {
        let car = CarProfile.defaultRoster()[1]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.2,
            crossingDirection: .either,
            minLapIntervalSeconds: 1.03
        )
        var tracker = LineCrossingTracker()

        // Lap 1: cross reverse (left side + -> right side -).
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 0.90, calibration: config)
        let first = tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 0.95, calibration: config)
        #expect(first.count == 1)

        // Full lap returns on the opposite side (left), inside the cooldown.
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.28, y: 0.5)], timestamp: 1.80, calibration: config)
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.38, y: 0.5)], timestamp: 1.85, calibration: config)
        _ = tracker.process(detections: [makeDetection(car: car, x: 0.44, y: 0.5)], timestamp: 1.90, calibration: config)

        let second = tracker.process(detections: [makeDetection(car: car, x: 0.56, y: 0.5)], timestamp: 1.95, calibration: config)
        #expect(second.count == 1)
    }

    private func makeQRDetection(car: CarProfile, x: Double, y: Double = 0.5) -> CarDetection {
        CarDetection(
            carId: car.id,
            carNumber: car.carNumber,
            center: NormalizedPoint(x: x, y: y),
            boundingBox: CGRect(x: x - 0.02, y: y - 0.02, width: 0.04, height: 0.04),
            confidence: 0.9,
            technology: .microQR,
            decodedPayload: car.qrPayload
        )
    }

    @Test("Sparse Micro-QR detections on the same side of the line count every lap")
    func sparseQRSameSideDetectionsCountEveryLap() {
        let car = CarProfile.defaultRoster(activeCount: 1)[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()
        var events: [CrossingEvent] = []

        // One decoded frame per lap, always just left of the line (the sticker
        // is only readable from one angle on the real camera).
        for lap in 0..<5 {
            let t = 1.0 + Double(lap) * 4.0
            events.append(contentsOf: tracker.process(
                detections: [makeQRDetection(car: car, x: 0.51)],
                timestamp: t,
                calibration: config
            ))
        }

        #expect(events.count == 5)
        #expect(events.allSatisfy { $0.technology == .microQR && $0.carId == car.id })
    }

    @Test("Dense Micro-QR detections across one pass count only once")
    func denseQRPassCountsOnce() {
        let car = CarProfile.defaultRoster(activeCount: 1)[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()
        var events: [CrossingEvent] = []
        var t = 1.0
        while t <= 1.3 {
            events.append(contentsOf: tracker.process(
                detections: [makeQRDetection(car: car, x: 0.52 - (t - 1.0) * 0.15)],
                timestamp: t,
                calibration: config
            ))
            t += 1.0 / 30.0
        }
        #expect(events.count == 1)
    }

    @Test("Micro-QR fallback counts a pass when the sticker is only seen away from the line")
    func qrFallbackCountsPassSeenAtCorridorEdge() {
        let car = CarProfile.defaultRoster(activeCount: 1)[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.20,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()
        // x=0.62 => signed distance -0.12: inside corridor, outside the narrow
        // 0.05 gate where timing is precise.
        let direct = tracker.process(
            detections: [makeQRDetection(car: car, x: 0.62)],
            timestamp: 1.0,
            calibration: config
        )
        #expect(direct.isEmpty)

        // Once the car has been gone long enough, the pending pass flushes.
        let flushed = tracker.process(
            detections: [],
            timestamp: 1.7,
            calibration: config
        )
        #expect(flushed.count == 1)
        #expect(abs((flushed.first?.timestamp ?? 0) - 1.0) < 0.001)
    }

    @Test("Micro-QR gate ignores detections outside the finish corridor")
    func qrIgnoresOutsideCorridor() {
        let car = CarProfile.defaultRoster(activeCount: 1)[0]
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.08,
            crossingDirection: .either,
            minLapIntervalSeconds: 2.0
        )
        var tracker = LineCrossingTracker()
        for step in 0..<30 {
            let events = tracker.process(
                detections: [makeQRDetection(car: car, x: 0.70)],
                timestamp: Double(step) / 30.0,
                calibration: config
            )
            #expect(events.isEmpty)
        }
    }

    @Test("Fast lap faster than the cooldown still registers every pass in a simulated run")
    func fastLapFasterThanCooldownRegistersEveryPass() {
        let roster = CarProfile.defaultRoster(activeCount: 1)
        let sim = TrackSimulator(cars: roster, lapSecondsPerCar: [1.0])
        var calibration = sim.defaultCalibration()
        calibration.corridorHalfWidth = 0.2
        // Cooldown deliberately longer than the 1.0s lap period.
        calibration.minLapIntervalSeconds = 1.03
        var processor = FrameProcessor()

        var laps = 0
        var t = 0.0
        let totalTime = 5.0
        while t <= totalTime + 1e-9 {
            let cgImage = try! sim.renderFrame(at: t)
            let output = processor.process(
                cgImage: cgImage, timestamp: t, cars: roster,
                calibration: calibration, technology: .color
            )
            laps += output.crossings.count
            t += 1.0 / 60.0
        }
        // Over 5s a 1.0s-lap car crosses ~5 times; every pass must register.
        #expect(laps >= 4)
    }
}
