// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Builds natural Italian spoken announcements for completed laps.
///
/// The goal is hands-free race timing: with more than one car on track the lap
/// time alone is useless, so every announcement starts by identifying the car
/// (number + driver name when it is meaningful, otherwise number + body colour),
/// then reads the lap number, the time in words and any new-record note.
///
/// Everything here is pure string building so it can be unit-tested without audio;
/// `LapAnnouncer` in the app target feeds the result to `AVSpeechSynthesizer`.
public enum LapAnnouncementComposer {
    // MARK: - Italian number words

    private static let unitWords = [
        "zero", "uno", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove",
        "dieci", "undici", "dodici", "tredici", "quattordici", "quindici", "sedici",
        "diciassette", "diciotto", "diciannove"
    ]

    private static let tensWords = [
        "", "", "venti", "trenta", "quaranta", "cinquanta", "sessanta", "settanta", "ottanta", "novanta"
    ]

    private static let hundredsWords = [
        "", "cento", "duecento", "trecento", "quattrocento", "cinquecento",
        "seicento", "settecento", "ottocento", "novecento"
    ]

    /// Italian words for a non-negative integer (supports 0...999 999).
    public static func italianNumber(_ value: Int) -> String {
        if value < 0 { return "meno \(italianNumber(-value))" }
        if value < 20 { return unitWords[value] }
        if value < 100 {
            let tens = value / 10
            let unit = value % 10
            let base = tensWords[tens]
            switch unit {
            case 0:
                return base
            case 1:
                // venti + uno -> ventuno
                return String(base.dropLast()) + "uno"
            case 3:
                return base + "tré"
            case 8:
                // venti + otto -> ventotto
                return String(base.dropLast()) + "otto"
            default:
                return base + unitWords[unit]
            }
        }
        if value < 1_000 {
            let hundreds = value / 100
            let rest = value % 100
            let prefix = hundredsWords[hundreds]
            return rest == 0 ? prefix : prefix + italianNumber(rest)
        }
        let thousands = value / 1_000
        let rest = value % 1_000
        let prefix = thousands == 1 ? "mille" : italianNumber(thousands) + "mila"
        return rest == 0 ? prefix : prefix + italianNumber(rest)
    }

    /// Reads a lap time the way a race announcer would say it.
    /// Examples: 5.312 -> "cinque secondi e trecentododici";
    /// 65.045 -> "un minuto e cinque secondi e quarantacinque";
    /// 0.5 -> "cinquecento millesimi".
    public static func spokenTime(_ seconds: Double) -> String {
        let totalMilliseconds = max(0, Int((seconds * 1_000.0).rounded()))
        let minutes = totalMilliseconds / 60_000
        let remainder = totalMilliseconds % 60_000
        let wholeSeconds = remainder / 1_000
        let milliseconds = remainder % 1_000

        var parts: [String] = []
        if minutes > 0 {
            parts.append(minutes == 1 ? "un minuto" : "\(italianNumber(minutes)) minuti")
        }
        if wholeSeconds > 0 {
            parts.append(wholeSeconds == 1 ? "un secondo" : "\(italianNumber(wholeSeconds)) secondi")
        }
        if milliseconds > 0 {
            if parts.isEmpty {
                parts.append("\(italianNumber(milliseconds)) millesimi")
            } else {
                parts.append(italianNumber(milliseconds))
            }
        }
        return parts.isEmpty ? "zero secondi" : parts.joined(separator: " e ")
    }

    // MARK: - Colour naming

    /// Spoken Italian colour for a car body, used when the driver name is not
    /// distinctive enough on its own.
    public static func colorName(for color: HSVColor) -> String {
        if color.saturation < 0.12 {
            if color.value > 0.85 { return "bianca" }
            if color.value < 0.20 { return "nera" }
            return "grigia"
        }
        switch color.hue {
        case 0..<15, 345..<360: return "rossa"
        case 15..<45: return "arancione"
        case 45..<70: return "gialla"
        case 70..<160: return "verde"
        case 160..<200: return "azzurra"
        case 200..<260: return "blu"
        case 260..<320: return "viola"
        default: return "rosa"
        }
    }

    /// Standalone colour name (masculine, e.g. "rosso") for the concise
    /// announcement that says just the car colour and time.
    public static func standaloneColorName(for color: HSVColor) -> String {
        if color.saturation < 0.12 {
            if color.value > 0.85 { return "bianco" }
            if color.value < 0.20 { return "nero" }
            return "grigio"
        }
        switch color.hue {
        case 0..<15, 345..<360: return "rosso"
        case 15..<45: return "arancione"
        case 45..<70: return "giallo"
        case 70..<160: return "verde"
        case 160..<200: return "azzurro"
        case 200..<260: return "blu"
        case 260..<320: return "viola"
        default: return "rosa"
        }
    }

    // MARK: - Announcement

    /// Short race-radio time: seconds only (even past a minute) and, unless
    /// whole seconds were requested, the first decimal digit.
    public static func spokenShortTime(
        _ seconds: Double,
        precision: LapAnnouncementTimePrecision
    ) -> String {
        switch precision {
        case .full:
            return spokenTime(seconds)
        case .seconds:
            let whole = max(0, Int(seconds.rounded()))
            return whole == 1 ? "un secondo" : "\(italianNumber(whole)) secondi"
        case .tenths:
            let safeSeconds = max(0, seconds)
            let totalTenths = Int((safeSeconds * 10.0 + 1e-9).rounded(.down))
            let whole = totalTenths / 10
            let tenth = totalTenths % 10
            if tenth == 0 {
                return whole == 1 ? "un secondo" : "\(italianNumber(whole)) secondi"
            }
            return "\(italianNumber(whole)) virgola \(italianNumber(tenth)) secondi"
        }
    }

    /// Spoken sentence for a completed lap with configurable verbosity.
    public static func announcement(
        for lap: LapRecord,
        car: CarProfile?,
        style: LapAnnouncementStyle,
        precision: LapAnnouncementTimePrecision = .tenths
    ) -> String {
        switch style {
        case .compact:
            let identity = driverIdentity(for: lap, car: car)
            let time = spokenShortTime(lap.lapTime, precision: precision)
            return "\(capitalizeFirst(identity)), \(time)."
        case .colorAndTime:
            let color = car.map { standaloneColorName(for: $0.calibratedColor) }
                ?? "numero \(italianNumber(lap.carNumber))"
            let time = spokenShortTime(lap.lapTime, precision: precision)
            return "\(capitalizeFirst(color)), \(time)."
        case .timeOnly:
            let time = spokenShortTime(lap.lapTime, precision: precision)
            return "\(capitalizeFirst(time))."
        case .full:
            return fullAnnouncement(for: lap, car: car, precision: precision)
        }
    }

    /// Driver name when available, otherwise the car colour or number. Used by
    /// the concise driver+time announcement.
    private static func driverIdentity(for lap: LapRecord, car: CarProfile?) -> String {
        let driver = car?.driverName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !driver.isEmpty {
            return driver
        }
        if let car {
            return standaloneColorName(for: car.calibratedColor)
        }
        return "numero \(italianNumber(lap.carNumber))"
    }

    /// Full spoken sentence for a completed lap (the original detailed style).
    public static func announcement(for lap: LapRecord, car: CarProfile?) -> String {
        fullAnnouncement(for: lap, car: car, precision: .full)
    }

    private static func fullAnnouncement(
        for lap: LapRecord,
        car: CarProfile?,
        precision: LapAnnouncementTimePrecision
    ) -> String {
        let number = lap.carNumber
        let spokenNumber = italianNumber(number)

        // Prefer a real driver name; the built-in "Pilota N" placeholder is not
        // distinctive, so fall back to the car colour which the user can see.
        let driver = car?.driverName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let placeholder = "Pilota \(number)"
        let identity: String
        if !driver.isEmpty && driver.caseInsensitiveCompare(placeholder) != .orderedSame {
            identity = "Numero \(spokenNumber), \(driver)"
        } else if let car {
            identity = "Numero \(spokenNumber), la macchina \(colorName(for: car.calibratedColor))"
        } else {
            identity = "Numero \(spokenNumber)"
        }

        let time = spokenShortTime(lap.lapTime, precision: precision)
        var sentence = "\(identity). Giro \(italianNumber(lap.lapNumber)): \(time)"
        if lap.isOverallBest {
            sentence += ". Nuovo miglior giro assoluto"
        } else if lap.isPersonalBest {
            sentence += ". Nuovo record personale"
        }
        return sentence + "."
    }

    private static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst()
    }
}
