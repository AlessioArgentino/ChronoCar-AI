// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public struct LapRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let carId: UUID
    public let carNumber: Int
    public let carName: String
    public let lapNumber: Int
    public let lapTime: Double
    public let sessionTimestamp: Double
    public let technology: RecognitionTechnology
    public let isPersonalBest: Bool
    public let isOverallBest: Bool

    public init(
        id: UUID = UUID(),
        carId: UUID,
        carNumber: Int,
        carName: String,
        lapNumber: Int,
        lapTime: Double,
        sessionTimestamp: Double,
        technology: RecognitionTechnology,
        isPersonalBest: Bool,
        isOverallBest: Bool
    ) {
        self.id = id
        self.carId = carId
        self.carNumber = carNumber
        self.carName = carName
        self.lapNumber = lapNumber
        self.lapTime = lapTime
        self.sessionTimestamp = sessionTimestamp
        self.technology = technology
        self.isPersonalBest = isPersonalBest
        self.isOverallBest = isOverallBest
    }
}

public struct CarStanding: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID { car.id }
    public let position: Int
    public let car: CarProfile
    public let completedLaps: Int
    public let lastLapTime: Double?
    public let bestLapTime: Double?
    public let averageLapTime: Double?
    public let totalTime: Double
    public let gapToLeader: String
    public let hasFinishedRace: Bool
    public let consistencyPercent: Double?

    public init(
        position: Int,
        car: CarProfile,
        completedLaps: Int,
        lastLapTime: Double?,
        bestLapTime: Double?,
        averageLapTime: Double?,
        totalTime: Double,
        gapToLeader: String,
        hasFinishedRace: Bool,
        consistencyPercent: Double?
    ) {
        self.position = position
        self.car = car
        self.completedLaps = completedLaps
        self.lastLapTime = lastLapTime
        self.bestLapTime = bestLapTime
        self.averageLapTime = averageLapTime
        self.totalTime = totalTime
        self.gapToLeader = gapToLeader
        self.hasFinishedRace = hasFinishedRace
        self.consistencyPercent = consistencyPercent
    }
}

public enum RaceSessionStatus: Codable, Equatable, Sendable {
    case idle
    case countdown(lightsLit: Int) // 1...5 lights before green
    case running
    case paused
    case finished

    /// True while the five-light countdown is active (before the green flag).
    public var isCountdown: Bool {
        if case .countdown = self { return true }
        return false
    }

    /// True when a session exists and can be paused or terminated: running,
    /// counting down, or currently paused.
    public var isActive: Bool {
        switch self {
        case .running, .paused, .countdown: return true
        case .idle, .finished: return false
        }
    }

    /// Italian label shown in the session-state badge.
    public var displayName: String {
        switch self {
        case .idle: return "PRONTO"
        case .countdown: return "COUNTDOWN"
        case .running: return "IN GARA"
        case .paused: return "IN PAUSA"
        case .finished: return "TERMINATA"
        }
    }
}

public struct RaceSnapshot: Codable, Equatable, Sendable {
    public let mode: RaceMode
    public let technology: RecognitionTechnology
    public let status: RaceSessionStatus
    public let elapsedSeconds: Double
    public let remainingSeconds: Double?
    public let standings: [CarStanding]
    public let recentLaps: [LapRecord]
    public let overallBestLap: LapRecord?
    public let winnerCarId: UUID?

    public init(
        mode: RaceMode,
        technology: RecognitionTechnology,
        status: RaceSessionStatus,
        elapsedSeconds: Double,
        remainingSeconds: Double?,
        standings: [CarStanding],
        recentLaps: [LapRecord],
        overallBestLap: LapRecord?,
        winnerCarId: UUID?
    ) {
        self.mode = mode
        self.technology = technology
        self.status = status
        self.elapsedSeconds = elapsedSeconds
        self.remainingSeconds = remainingSeconds
        self.standings = standings
        self.recentLaps = recentLaps
        self.overallBestLap = overallBestLap
        self.winnerCarId = winnerCarId
    }
}
