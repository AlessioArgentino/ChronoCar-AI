// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public final class RaceEngine: @unchecked Sendable {
    private struct CarAccumulator {
        var car: CarProfile
        var laps: [LapRecord] = []
        var lastCrossingTimestamp: Double?
        var totalTime: Double = 0
        var hasFinishedRace: Bool = false
    }

    private let lock = NSLock()
    private var cars: [CarProfile]
    private var accumulators: [UUID: CarAccumulator] = [:]
    private var config: RaceConfig
    private var status: RaceSessionStatus = .idle
    private var sessionStartTime: Double = 0
    private var runningStartTime: Double = 0
    private var pausedAtTime: Double?
    private var accumulatedPausedSeconds: Double = 0
    /// Status to restore when resuming: pausing is allowed during the countdown as
    /// well, so the pre-pause state (countdown or running) must be remembered.
    private var statusBeforePause: RaceSessionStatus?
    private var latestTime: Double = 0
    private var allLaps: [LapRecord] = []
    private var overallBestLap: LapRecord?
    private var winnerCarId: UUID?
    private var checkeredFlagDropped: Bool = false

    public init(cars: [CarProfile], config: RaceConfig) {
        self.cars = cars
        self.config = config
        rebuildAccumulators(preservingLaps: false)
    }

    public var currentConfig: RaceConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    public var snapshot: RaceSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return buildSnapshotLocked()
    }

    public func updateCars(_ updatedCars: [CarProfile]) {
        lock.lock()
        defer { lock.unlock() }
        self.cars = updatedCars
        rebuildAccumulators(preservingLaps: true)
    }

    public func updateConfig(_ updatedConfig: RaceConfig) {
        lock.lock()
        defer { lock.unlock() }
        self.config = updatedConfig
    }

    public func setRecognitionTechnology(_ technology: RecognitionTechnology) {
        lock.lock()
        defer { lock.unlock() }
        self.config.recognitionTechnology = technology
    }

    public func startSession(at timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        rebuildAccumulators(preservingLaps: false)
        allLaps.removeAll()
        overallBestLap = nil
        winnerCarId = nil
        checkeredFlagDropped = false
        pausedAtTime = nil
        accumulatedPausedSeconds = 0
        statusBeforePause = nil
        sessionStartTime = timestamp
        latestTime = timestamp

        if config.mode == .officialRace && config.useCountdownLights {
            status = .countdown(lightsLit: 1)
            runningStartTime = timestamp + 5.0
        } else {
            status = .running
            runningStartTime = timestamp
        }
    }

    public func pauseSession(at timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        // Pausing is valid while the session is live: running, or during the
        // five-light countdown. The pre-pause state is remembered so resume
        // restores exactly what was interrupted.
        guard status == .running || status.isCountdown else { return }
        statusBeforePause = status
        pausedAtTime = timestamp
        status = .paused
    }

    public func resumeSession(at timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard status == .paused, let pausedAt = pausedAtTime else { return }
        accumulatedPausedSeconds += max(0, timestamp - pausedAt)
        pausedAtTime = nil
        status = statusBeforePause ?? .running
        statusBeforePause = nil
        latestTime = timestamp
    }

    public func forceFinish(at timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        latestTime = timestamp
        status = .finished
    }

    public func resetSession() {
        lock.lock()
        defer { lock.unlock() }
        rebuildAccumulators(preservingLaps: false)
        allLaps.removeAll()
        overallBestLap = nil
        winnerCarId = nil
        checkeredFlagDropped = false
        pausedAtTime = nil
        accumulatedPausedSeconds = 0
        statusBeforePause = nil
        status = .idle
        sessionStartTime = 0
        runningStartTime = 0
        latestTime = 0
    }

    public func tick(currentTime: Double) {
        lock.lock()
        defer { lock.unlock() }
        latestTime = max(latestTime, currentTime)

        switch status {
        case .countdown:
            // Subtract paused seconds so a pause taken during the countdown
            // freezes the lights and resumes where it left off.
            let dt = currentTime - sessionStartTime - accumulatedPausedSeconds
            if dt >= 5.0 {
                status = .running
            } else {
                let lights = min(5, max(1, Int(floor(dt)) + 1))
                status = .countdown(lightsLit: lights)
            }
        case .running:
            let elapsed = effectiveElapsedLocked(at: currentTime)
            if config.mode == .qualifying && elapsed >= config.sessionDurationSeconds {
                status = .finished
            } else if config.mode == .officialRace && config.raceLimitType == .duration {
                if elapsed >= config.sessionDurationSeconds {
                    checkeredFlagDropped = true
                    if elapsed >= config.sessionDurationSeconds + 20.0 {
                        status = .finished
                    }
                }
            }
        case .idle, .paused, .finished:
            break
        }
    }

    @discardableResult
    public func recordCrossing(
        carId: UUID,
        at timestamp: Double,
        technology overrideTechnology: RecognitionTechnology? = nil
    ) -> LapRecord? {
        lock.lock()
        defer { lock.unlock() }
        latestTime = max(latestTime, timestamp)

        guard status == .running else { return nil }
        guard var acc = accumulators[carId], acc.car.isEnabled else { return nil }
        if acc.hasFinishedRace { return nil }

        let tech = overrideTechnology ?? config.recognitionTechnology
        let effectiveTime = timestamp - accumulatedPausedSeconds

        // In Official Race, lap 1 starts on green flag (runningStartTime).
        // In Free Practice / Qualifying, first crossing sets the lap start reference.
        let lapTime: Double
        if let prevCross = acc.lastCrossingTimestamp {
            lapTime = effectiveTime - prevCross
        } else if config.mode == .officialRace {
            lapTime = effectiveTime - runningStartTime
        } else {
            acc.lastCrossingTimestamp = effectiveTime
            accumulators[carId] = acc
            return nil
        }

        guard lapTime > 0.05 else { return nil }

        let newLapNumber = acc.laps.count + 1
        let prevBest = acc.laps.map(\.lapTime).min()
        let isPB = prevBest.map { lapTime < $0 } ?? true
        let isOB = overallBestLap.map { lapTime < $0.lapTime } ?? true

        let record = LapRecord(
            carId: carId,
            carNumber: acc.car.carNumber,
            carName: acc.car.name,
            lapNumber: newLapNumber,
            lapTime: lapTime,
            sessionTimestamp: effectiveTime - runningStartTime,
            technology: tech,
            isPersonalBest: isPB,
            isOverallBest: isOB
        )

        acc.laps.append(record)
        acc.lastCrossingTimestamp = effectiveTime
        acc.totalTime += lapTime

        if isOB {
            overallBestLap = record
        }
        allLaps.insert(record, at: 0)

        if config.mode == .officialRace {
            if config.raceLimitType == .laps && newLapNumber >= config.targetLaps {
                acc.hasFinishedRace = true
                checkeredFlagDropped = true
                if winnerCarId == nil {
                    winnerCarId = carId
                }
            } else if config.raceLimitType == .duration && checkeredFlagDropped {
                acc.hasFinishedRace = true
                if winnerCarId == nil {
                    winnerCarId = carId
                }
            }
        }

        accumulators[carId] = acc

        if config.mode == .officialRace && checkeredFlagDropped {
            let participants = accumulators.values.filter { $0.car.isEnabled && !$0.laps.isEmpty }
            if !participants.isEmpty && participants.allSatisfy(\.hasFinishedRace) {
                if winnerCarId == nil {
                    winnerCarId = sortedStandingsLocked().first?.car.id
                }
                status = .finished
            }
        }

        return record
    }

    public func exportCSV() -> String {
        lock.lock()
        defer { lock.unlock() }
        var lines = ["car_number,car_name,driver_name,lap_number,lap_time_seconds,session_timestamp_seconds,technology,personal_best,overall_best"]
        let orderedLaps = allLaps.reversed()
        for lap in orderedLaps {
            let driver = accumulators[lap.carId]?.car.driverName ?? ""
            let escapedCar = lap.carName.replacingOccurrences(of: "\"", with: "\"\"")
            let escapedDriver = driver.replacingOccurrences(of: "\"", with: "\"\"")
            lines.append(
                "\(lap.carNumber),\"\(escapedCar)\",\"\(escapedDriver)\",\(lap.lapNumber),\(String(format: "%.3f", lap.lapTime)),\(String(format: "%.3f", lap.sessionTimestamp)),\(lap.technology.rawValue),\(lap.isPersonalBest),\(lap.isOverallBest)"
            )
        }
        return lines.joined(separator: "\n")
    }

    public func exportJSON() throws -> Data {
        lock.lock()
        let snap = buildSnapshotLocked()
        lock.unlock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snap)
    }

    private func rebuildAccumulators(preservingLaps: Bool) {
        var next: [UUID: CarAccumulator] = [:]
        for car in cars {
            if preservingLaps, var existing = accumulators[car.id] {
                existing.car = car
                next[car.id] = existing
            } else {
                next[car.id] = CarAccumulator(car: car)
            }
        }
        accumulators = next
    }

    private func effectiveElapsedLocked(at time: Double) -> Double {
        switch status {
        case .idle, .countdown:
            return 0
        case .paused:
            let pausedAt = pausedAtTime ?? time
            return max(0, pausedAt - runningStartTime - accumulatedPausedSeconds)
        case .running, .finished:
            return max(0, time - runningStartTime - accumulatedPausedSeconds)
        }
    }

    private func sortedStandingsLocked() -> [CarStanding] {
        let enabled = accumulators.values.filter { $0.car.isEnabled }
        let sorted: [CarAccumulator]

        switch config.mode {
        case .freePractice, .qualifying:
            sorted = enabled.sorted { lhs, rhs in
                let lBest = lhs.laps.map(\.lapTime).min()
                let rBest = rhs.laps.map(\.lapTime).min()
                switch (lBest, rBest) {
                case let (a?, b?):
                    if abs(a - b) > 1e-6 { return a < b }
                    if lhs.laps.count != rhs.laps.count { return lhs.laps.count > rhs.laps.count }
                    return lhs.car.carNumber < rhs.car.carNumber
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): return lhs.car.carNumber < rhs.car.carNumber
                }
            }
        case .officialRace:
            sorted = enabled.sorted { lhs, rhs in
                if lhs.laps.count != rhs.laps.count {
                    return lhs.laps.count > rhs.laps.count
                }
                if abs(lhs.totalTime - rhs.totalTime) > 1e-6 {
                    return lhs.totalTime < rhs.totalTime
                }
                return lhs.car.carNumber < rhs.car.carNumber
            }
        }

        let leader = sorted.first
        return sorted.enumerated().map { idx, acc in
            let times = acc.laps.map(\.lapTime)
            let best = times.min()
            let last = acc.laps.last?.lapTime
            let avg = times.isEmpty ? nil : (times.reduce(0, +) / Double(times.count))
            let consistency = computeConsistency(times: times)
            let gap = computeGap(acc: acc, leader: leader, position: idx + 1)

            return CarStanding(
                position: idx + 1,
                car: acc.car,
                completedLaps: acc.laps.count,
                lastLapTime: last,
                bestLapTime: best,
                averageLapTime: avg,
                totalTime: acc.totalTime,
                gapToLeader: gap,
                hasFinishedRace: acc.hasFinishedRace,
                consistencyPercent: consistency
            )
        }
    }

    private func computeConsistency(times: [Double]) -> Double? {
        guard !times.isEmpty else { return nil }
        if times.count == 1 { return 100.0 }
        let mean = times.reduce(0, +) / Double(times.count)
        guard mean > 1e-6 else { return nil }
        let variance = times.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(times.count)
        let stdDev = sqrt(variance)
        return max(0.0, min(100.0, (1.0 - (stdDev / mean)) * 100.0))
    }

    private func computeGap(acc: CarAccumulator, leader: CarAccumulator?, position: Int) -> String {
        guard let leader, !leader.laps.isEmpty else { return "--" }
        if acc.laps.isEmpty { return "--" }
        if position == 1 { return "LEADER" }

        switch config.mode {
        case .freePractice, .qualifying:
            if let myBest = acc.laps.map(\.lapTime).min(),
               let leaderBest = leader.laps.map(\.lapTime).min() {
                return String(format: "+%.3fs", max(0, myBest - leaderBest))
            }
            return "--"
        case .officialRace:
            let lapDiff = leader.laps.count - acc.laps.count
            if lapDiff == 0 {
                return String(format: "+%.3fs", max(0, acc.totalTime - leader.totalTime))
            } else if lapDiff == 1 {
                return "+1 giro"
            } else {
                return "+\(lapDiff) giri"
            }
        }
    }

    private func buildSnapshotLocked() -> RaceSnapshot {
        let elapsed = effectiveElapsedLocked(at: latestTime)
        let remaining: Double?
        if config.mode == .qualifying || (config.mode == .officialRace && config.raceLimitType == .duration) {
            if case .running = status {
                remaining = max(0, config.sessionDurationSeconds - elapsed)
            } else if case .paused = status {
                remaining = max(0, config.sessionDurationSeconds - elapsed)
            } else if case .finished = status {
                remaining = 0
            } else {
                remaining = config.sessionDurationSeconds
            }
        } else {
            remaining = nil
        }

        return RaceSnapshot(
            mode: config.mode,
            technology: config.recognitionTechnology,
            status: status,
            elapsedSeconds: elapsed,
            remainingSeconds: remaining,
            standings: sortedStandingsLocked(),
            recentLaps: Array(allLaps.prefix(100)),
            overallBestLap: overallBestLap,
            winnerCarId: winnerCarId
        )
    }
}
