// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreVideo
import Testing
@testable import ChronoCarCore

/// Drives synthetic 60 fps track frames through the real FrameProcessor -> tracker -> RaceEngine
/// pipeline in both recognition modes and asserts exact lap counts and ordering.
@Suite("End-to-End Track Simulation")
struct EndToEndSimulationTests {
    private static let frameRate = 60.0
    private static let totalTime = 14.0

    /// 6 active cars, lap periods 4.00...5.25 s, staggered start: each completes exactly
    /// 3 finish-line crossings inside 14 s (first crossing only sets the lap reference
    /// in Free Practice/Qualifying, so 2 recorded laps per car).
    private func runSimulation(
        technology: RecognitionTechnology,
        until time: Double,
        processor: inout FrameProcessor,
        engine: RaceEngine,
        calibration: CalibrationConfig
    ) -> [UUID: Int] {
        let roster = engine.snapshot.standings.map(\.car)
        let sim = TrackSimulator(cars: roster)
        var crossings: [UUID: Int] = [:]
        var t = 0.0
        while t <= time + 1e-9 {
            let cgImage = try! sim.renderFrame(at: t)
            let output = processor.process(
                cgImage: cgImage,
                timestamp: t,
                cars: roster,
                calibration: calibration,
                technology: technology
            )
            for crossing in output.crossings {
                crossings[crossing.carId, default: 0] += 1
                engine.recordCrossing(carId: crossing.carId, at: crossing.timestamp)
            }
            engine.tick(currentTime: t)
            t += 1.0 / Self.frameRate
        }
        return crossings
    }

    @Test("Color mode E2E: 60fps frames yield exactly 3 crossings per car and Qualifying ranks by fastest lap")
    func colorModeEndToEnd() throws {
        let roster = CarProfile.defaultRoster(activeCount: 6)
        let sim = TrackSimulator(cars: roster)
        let calibration = sim.defaultCalibration()
        var processor = FrameProcessor()
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .qualifying, recognitionTechnology: .color, sessionDurationSeconds: 60)
        )
        engine.startSession(at: 0)

        let crossings = runSimulation(
            technology: .color,
            until: Self.totalTime,
            processor: &processor,
            engine: engine,
            calibration: calibration
        )

        for car in roster where car.isEnabled {
            #expect(crossings[car.id] == 3, "car \(car.carNumber) must cross exactly 3 times")
        }

        let snapshot = engine.snapshot
        #expect(snapshot.standings.map(\.position) == Array(1...6))
        #expect(snapshot.standings.map(\.car.carNumber) == [1, 2, 3, 4, 5, 6])
        for standing in snapshot.standings {
            #expect(standing.completedLaps == 2)
        }
        #expect(snapshot.overallBestLap?.carNumber == 1)
        #expect(snapshot.status == .running)
    }

    @Test("MicroQR mode E2E: Vision decodes simulated roof stickers and counts exact laps")
    func microQREndToEnd() throws {
        let roster = CarProfile.defaultRoster(activeCount: 6)
        let sim = TrackSimulator(cars: roster)
        let calibration = sim.defaultCalibration()
        var processor = FrameProcessor()
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .qualifying, recognitionTechnology: .microQR, sessionDurationSeconds: 60)
        )
        engine.startSession(at: 0)

        let crossings = runSimulation(
            technology: .microQR,
            until: Self.totalTime,
            processor: &processor,
            engine: engine,
            calibration: calibration
        )

        for car in roster where car.isEnabled {
            #expect(crossings[car.id] == 3, "car \(car.carNumber) must cross exactly 3 times")
        }

        let snapshot = engine.snapshot
        #expect(snapshot.standings.map(\.car.carNumber) == [1, 2, 3, 4, 5, 6])
        #expect(snapshot.overallBestLap?.carNumber == 1)
        #expect(snapshot.overallBestLap?.technology == .microQR)
    }

    @Test("Hot-switch color to microQR mid-session preserves roster, laps and timing")
    func hotSwitchMidSessionPreservesLaps() throws {
        let roster = CarProfile.defaultRoster(activeCount: 6)
        let sim = TrackSimulator(cars: roster)
        let calibration = sim.defaultCalibration()
        var processor = FrameProcessor()
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .freePractice, recognitionTechnology: .color, sessionDurationSeconds: 60)
        )
        engine.startSession(at: 0)

        let phase1 = runSimulation(
            technology: .color,
            until: 7.0,
            processor: &processor,
            engine: engine,
            calibration: calibration
        )
        let lapsBefore = engine.snapshot.standings.reduce(0) { $0 + $1.completedLaps }

        engine.setRecognitionTechnology(.microQR)
        let phase2 = runSimulation(
            technology: .microQR,
            until: Self.totalTime,
            processor: &processor,
            engine: engine,
            calibration: calibration
        )

        let snapshot = engine.snapshot
        #expect(snapshot.technology == .microQR)
        #expect(snapshot.status == .running)
        let lapsAfter = snapshot.standings.reduce(0) { $0 + $1.completedLaps }
        #expect(lapsAfter >= lapsBefore, "laps must never reset on hot-switch")
        #expect(phase2.values.reduce(0, +) > 0, "microQR phase must keep detecting crossings")
        #expect(phase1.values.reduce(0, +) > 0)
    }

    @Test("TrackSimulator positions repeat after one lap period and render frames at requested size")
    func simulatorGeometryAndRendering() throws {
        let roster = CarProfile.defaultRoster(activeCount: 3)
        let sim = TrackSimulator(cars: roster, frameWidth: 320, frameHeight: 200)

        let p0 = sim.position(at: 0, carIndex: 0)
        let p1 = sim.position(at: sim.lapSeconds[0], carIndex: 0)
        #expect(abs(p0.x - p1.x) < 1e-6)
        #expect(abs(p0.y - p1.y) < 1e-6)

        for car in roster where car.isEnabled {
            let pos = sim.carPosition(carId: car.id, at: 2.5)
            #expect(pos != nil)
            #expect(pos!.x >= 0 && pos!.x <= 1)
            #expect(pos!.y >= 0 && pos!.y <= 1)
        }

        let image = try sim.renderFrame(at: 1.0)
        #expect(image.width == 320)
        #expect(image.height == 200)

        let buffer = try sim.renderPixelBuffer(at: 1.0)
        #expect(CVPixelBufferGetWidth(buffer) == 320)
        #expect(CVPixelBufferGetHeight(buffer) == 200)
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
    }

    @Test("ProfileStore round-trips roster, calibration and config; defaults when empty")
    func profileStorePersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChronoCarProfileStoreTests-\(UUID().uuidString)")
        let store = ProfileStore(directoryURL: dir)

        #expect(store.loadRoster() == CarProfile.defaultRoster())
        #expect(store.loadCalibration() == CalibrationConfig())
        #expect(store.loadRaceConfig() == RaceConfig())

        var roster = CarProfile.defaultRoster(activeCount: 4)
        roster[0].driverName = "Pilot Test"
        try store.saveRoster(roster)
        #expect(store.loadRoster() == roster)

        let calibration = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.2, y: 0.3),
            finishLineEnd: NormalizedPoint(x: 0.2, y: 0.7),
            corridorHalfWidth: 0.05
        )
        try store.saveCalibration(calibration)
        #expect(store.loadCalibration() == calibration)

        let config = RaceConfig(mode: .officialRace, targetLaps: 20)
        try store.saveRaceConfig(config)
        #expect(store.loadRaceConfig() == config)

        try FileManager.default.removeItem(at: dir)
    }
}