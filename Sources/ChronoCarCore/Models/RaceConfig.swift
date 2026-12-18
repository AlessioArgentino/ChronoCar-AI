// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public enum RecognitionTechnology: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Colour-based car detection. The removed Micro QR technology was dropped
    /// because motion blur made the sticker unreliable to decode; detection is
    /// now motion-gated colour matching only.
    case color

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .color: return "Colore Auto"
        }
    }

    public var subtitle: String {
        switch self {
        case .color: return "Rilevamento tramite movimento e colore calibrato della carrozzeria"
        }
    }

    /// Older persisted configurations may still contain the removed `microQR`
    /// technology: it transparently migrates to colour detection instead of
    /// failing to decode.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = RecognitionTechnology(rawValue: raw) ?? .color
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

/// How much information the spoken lap announcement contains.
public enum LapAnnouncementStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Driver name followed by the lap time (the concise default).
    /// The raw value stays `compact` so existing persisted configurations
    /// automatically switch to the new short driver+time announcement.
    case compact
    /// Car colour followed by the lap time.
    case colorAndTime
    /// Only the lap time, without identifying the car.
    case timeOnly
    /// Car, driver, lap number, time and record notes.
    case full

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compact: return "Compatto (pilota + tempo)"
        case .colorAndTime: return "Colore + tempo"
        case .timeOnly: return "Solo tempo"
        case .full: return "Completo (pilota, giro, record)"
        }
    }
}

/// How precisely the spoken lap time is read out.
public enum LapAnnouncementTimePrecision: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Whole seconds plus the first decimal digit.
    case tenths
    /// Whole seconds only.
    case seconds
    /// Minutes, seconds and milliseconds (or milliseconds below a second).
    case full

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tenths: return "Secondi + primo decimale"
        case .seconds: return "Solo secondi interi"
        case .full: return "Completo (minuti/secondi/millesimi)"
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
    public var announcementStyle: LapAnnouncementStyle
    public var announcementTimePrecision: LapAnnouncementTimePrecision

    public init(
        mode: RaceMode = .freePractice,
        recognitionTechnology: RecognitionTechnology = .color,
        raceLimitType: RaceLimitType = .laps,
        targetLaps: Int = 15,
        sessionDurationSeconds: Double = 180,
        useCountdownLights: Bool = true,
        audioCuesEnabled: Bool = true,
        announcementStyle: LapAnnouncementStyle = .compact,
        announcementTimePrecision: LapAnnouncementTimePrecision = .tenths
    ) {
        self.mode = mode
        self.recognitionTechnology = recognitionTechnology
        self.raceLimitType = raceLimitType
        self.targetLaps = max(1, targetLaps)
        self.sessionDurationSeconds = max(10, sessionDurationSeconds)
        self.useCountdownLights = useCountdownLights
        self.audioCuesEnabled = audioCuesEnabled
        self.announcementStyle = announcementStyle
        self.announcementTimePrecision = announcementTimePrecision
    }

    private enum CodingKeys: String, CodingKey {
        case mode, recognitionTechnology, raceLimitType, targetLaps
        case sessionDurationSeconds, useCountdownLights, audioCuesEnabled
        case announcementStyle, announcementTimePrecision
    }

    /// Tolerates older persisted race configs that predate the announcement
    /// options: missing fields fall back to the concise defaults instead of
    /// wiping the whole configuration.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(RaceMode.self, forKey: .mode) ?? .freePractice
        recognitionTechnology = try c.decodeIfPresent(RecognitionTechnology.self, forKey: .recognitionTechnology) ?? .color
        raceLimitType = try c.decodeIfPresent(RaceLimitType.self, forKey: .raceLimitType) ?? .laps
        targetLaps = max(1, try c.decodeIfPresent(Int.self, forKey: .targetLaps) ?? 15)
        sessionDurationSeconds = max(10, try c.decodeIfPresent(Double.self, forKey: .sessionDurationSeconds) ?? 180)
        useCountdownLights = try c.decodeIfPresent(Bool.self, forKey: .useCountdownLights) ?? true
        audioCuesEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioCuesEnabled) ?? true
        announcementStyle = try c.decodeIfPresent(LapAnnouncementStyle.self, forKey: .announcementStyle) ?? .compact
        announcementTimePrecision = try c.decodeIfPresent(LapAnnouncementTimePrecision.self, forKey: .announcementTimePrecision) ?? .tenths
    }
}
