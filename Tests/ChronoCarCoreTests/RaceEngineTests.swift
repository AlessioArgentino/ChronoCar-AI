// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import ChronoCarCore

@Suite("Race Timing Engine")
struct RaceEngineTests {
    @Test("Free Practice records laps, computes personal best and overall best, and stays running")
    func freePracticeRecordsLapsAndBests() {
        let roster = Array(CarProfile.defaultRoster().prefix(3))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .freePractice, recognitionTechnology: .color, useCountdownLights: false)
        )
        engine.startSession(at: 0.0)
        #expect(engine.snapshot.status == .running)

        // Car 1 crosses start at t=1.0 (starts lap 1), finishes lap 1 at t=6.2 (5.2s), lap 2 at t=11.0 (4.8s)
        engine.recordCrossing(carId: roster[0].id, at: 1.0)
        engine.recordCrossing(carId: roster[0].id, at: 6.2)
        engine.recordCrossing(carId: roster[0].id, at: 11.0)

        // Car 2 crosses start at t=1.5, finishes lap 1 at t=6.0 (4.5s - overall best!)
        engine.recordCrossing(carId: roster[1].id, at: 1.5)
        engine.recordCrossing(carId: roster[1].id, at: 6.0)

        let snap = engine.snapshot
        #expect(snap.status == .running)
        #expect(snap.overallBestLap?.carNumber == roster[1].carNumber)
        #expect(abs((snap.overallBestLap?.lapTime ?? 0) - 4.5) < 0.001)

        let car1Standing = snap.standings.first { $0.car.id == roster[0].id }
        #expect(car1Standing?.completedLaps == 2)
        #expect(abs((car1Standing?.bestLapTime ?? 0) - 4.8) < 0.001)
        #expect(abs((car1Standing?.lastLapTime ?? 0) - 4.8) < 0.001)
        #expect(abs((car1Standing?.averageLapTime ?? 0) - 5.0) < 0.001)
    }

    @Test("Official Race with lap limit ranks by laps then total time and finishes")
    func officialRaceLapLimitFinishes() {
        let roster = Array(CarProfile.defaultRoster().prefix(2))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(
                mode: .officialRace,
                recognitionTechnology: .microQR,
                raceLimitType: .laps,
                targetLaps: 2,
                useCountdownLights: false
            )
        )
        engine.startSession(at: 0.0)

        // Standing start in official race: first crossing after start or first lap completed!
        // In RC official race with countdown, lap 1 starts at green flag (t=0.0) or at start line pass?
        // Using green flag as race start (t=0): crossing 1 = Lap 1, crossing 2 = Lap 2 (Finish!).
        engine.recordCrossing(carId: roster[0].id, at: 5.0)
        engine.recordCrossing(carId: roster[1].id, at: 5.2)

        // Car 2 overtakes on Lap 2 and finishes first at t=9.8
        engine.recordCrossing(carId: roster[1].id, at: 9.8)
        #expect(engine.snapshot.winnerCarId == roster[1].id)
        #expect(engine.snapshot.status == .running) // Waiting for Car 1 to finish

        // Car 1 finishes at t=10.3
        engine.recordCrossing(carId: roster[0].id, at: 10.3)
        let snap = engine.snapshot
        #expect(snap.status == .finished)
        #expect(snap.standings[0].car.id == roster[1].id)
        #expect(snap.standings[0].position == 1)
        #expect(snap.standings[1].car.id == roster[0].id)
        #expect(snap.standings[1].position == 2)
        #expect(snap.standings[1].gapToLeader == "+0.500s")
    }

    @Test("Qualifying ranks by fastest single lap and finishes when duration expires")
    func qualifyingRanksByBestLap() {
        let roster = Array(CarProfile.defaultRoster().prefix(2))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(
                mode: .qualifying,
                recognitionTechnology: .color,
                sessionDurationSeconds: 20.0,
                useCountdownLights: false
            )
        )
        engine.startSession(at: 0.0)

        // Car 1 does 2 laps: 6.0s and 5.5s
        engine.recordCrossing(carId: roster[0].id, at: 2.0)
        engine.recordCrossing(carId: roster[0].id, at: 8.0)
        engine.recordCrossing(carId: roster[0].id, at: 13.5)

        // Car 2 does 1 timed lap: 4.9s (faster!)
        engine.recordCrossing(carId: roster[1].id, at: 3.0)
        engine.recordCrossing(carId: roster[1].id, at: 7.9)

        engine.tick(currentTime: 20.5)
        let snap = engine.snapshot
        #expect(snap.status == .finished)
        #expect(snap.standings[0].car.id == roster[1].id)
        #expect(snap.standings[0].position == 1)
    }

    @Test("Hot-switching recognition technology mid-session preserves laps and updates config")
    func hotSwitchRecognitionTechnologyPreservesLaps() {
        let roster = Array(CarProfile.defaultRoster().prefix(2))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .freePractice, recognitionTechnology: .color, useCountdownLights: false)
        )
        engine.startSession(at: 0.0)
        engine.recordCrossing(carId: roster[0].id, at: 1.0)
        engine.recordCrossing(carId: roster[0].id, at: 6.0)

        engine.setRecognitionTechnology(.microQR)
        engine.recordCrossing(carId: roster[0].id, at: 10.5)

        let snap = engine.snapshot
        #expect(snap.technology == .microQR)
        #expect(snap.standings.first(where: { $0.car.id == roster[0].id })?.completedLaps == 2)
        #expect(snap.recentLaps.count == 2)
        #expect(snap.recentLaps[0].technology == .microQR)
    }

    @Test("Official race countdown transitions through 5 lights to running")
    func countdownTransitionsToRunning() {
        let roster = Array(CarProfile.defaultRoster().prefix(2))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .officialRace, targetLaps: 5, useCountdownLights: true)
        )
        engine.startSession(at: 10.0)
        #expect(engine.snapshot.status == .countdown(lightsLit: 1))

        engine.tick(currentTime: 11.1)
        #expect(engine.snapshot.status == .countdown(lightsLit: 2))

        engine.tick(currentTime: 14.1)
        #expect(engine.snapshot.status == .countdown(lightsLit: 5))

        engine.tick(currentTime: 15.2)
        #expect(engine.snapshot.status == .running)
    }

    @Test("CSV export includes header and all recorded laps")
    func csvExportContainsLapData() {
        let roster = Array(CarProfile.defaultRoster().prefix(2))
        let engine = RaceEngine(
            cars: roster,
            config: RaceConfig(mode: .freePractice, useCountdownLights: false)
        )
        engine.startSession(at: 0.0)
        engine.recordCrossing(carId: roster[0].id, at: 1.0)
        engine.recordCrossing(carId: roster[0].id, at: 5.5)

        let csv = engine.exportCSV()
        #expect(csv.contains("car_number,car_name,driver_name,lap_number,lap_time_seconds"))
        #expect(csv.contains("4.500"))
    }
}
