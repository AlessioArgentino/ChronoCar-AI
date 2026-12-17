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
}
