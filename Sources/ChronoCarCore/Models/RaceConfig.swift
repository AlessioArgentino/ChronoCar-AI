// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public enum RecognitionTechnology: String, Codable, CaseIterable, Sendable, Identifiable {
    case color
    case microQR

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .color: return "Colore Auto"
        case .microQR: return "Micro QR Code"
        }
    }

    public var subtitle: String {
        switch self {
        case .color: return "Setup rapido tramite colore calibrato della carrozzeria"
        case .microQR: return "Massima precisione 1:43 con tag Micro QR sul tetto"
        }
    }
}

public enum RaceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case freePractice
    case qualifying
    case officialRace

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .freePractice: return "Prova Libera"
        case .qualifying: return "Qualifica"
        case .officialRace: return "Gara Effettiva"
        }
    }
}

public enum RaceLimitType: String, Codable, CaseIterable, Sendable, Identifiable {
    case laps
    case duration

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .laps: return "Numero Giri"
        case .duration: return "Tempo"
        }
    }
}

public enum QRCodeFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case microQR
    case compactStandardQR

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .microQR: return "Micro QR (ISO M2 13×13)"
        case .compactStandardQR: return "QR Compatto (v1 21×21)"
        }
    }
}

public struct RaceConfig: Codable, Equatable, Sendable {
    public var mode: RaceMode
    public var recognitionTechnology: RecognitionTechnology
    public var raceLimitType: RaceLimitType
    public var targetLaps: Int
    public var sessionDurationSeconds: Double
    public var useCountdownLights: Bool
    public var audioCuesEnabled: Bool

    public init(
        mode: RaceMode = .freePractice,
        recognitionTechnology: RecognitionTechnology = .color,
        raceLimitType: RaceLimitType = .laps,
        targetLaps: Int = 15,
        sessionDurationSeconds: Double = 180,
        useCountdownLights: Bool = true,
        audioCuesEnabled: Bool = true
    ) {
        self.mode = mode
        self.recognitionTechnology = recognitionTechnology
        self.raceLimitType = raceLimitType
        self.targetLaps = max(1, targetLaps)
        self.sessionDurationSeconds = max(10, sessionDurationSeconds)
        self.useCountdownLights = useCountdownLights
        self.audioCuesEnabled = audioCuesEnabled
    }
}
