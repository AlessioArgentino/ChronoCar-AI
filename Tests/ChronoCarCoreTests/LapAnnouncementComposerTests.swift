// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import ChronoCarCore

@Suite("Lap Announcement Composer")
struct LapAnnouncementComposerTests {
    private func makeCar(
        number: Int = 1,
        driver: String = "Mario Rossi",
        color: HSVColor = HSVColor(hue: 4, saturation: 0.92, value: 0.92)
    ) -> CarProfile {
        CarProfile(
            carNumber: number,
            name: "Rosso Corsa #\(number)",
            driverName: driver,
            calibratedColor: color,
            qrPayload: "C\(number)"
        )
    }

    private func makeLap(
        car: CarProfile,
        lapNumber: Int = 2,
        lapTime: Double = 5.312,
        personalBest: Bool = true,
        overallBest: Bool = false
    ) -> LapRecord {
        LapRecord(
            carId: car.id,
            carNumber: car.carNumber,
            carName: car.name,
            lapNumber: lapNumber,
            lapTime: lapTime,
            sessionTimestamp: 10.0,
            technology: .color,
            isPersonalBest: personalBest,
            isOverallBest: overallBest
        )
    }

    @Test("Italian number words cover the tricky elisions")
    func italianNumbers() {
        #expect(LapAnnouncementComposer.italianNumber(0) == "zero")
        #expect(LapAnnouncementComposer.italianNumber(1) == "uno")
        #expect(LapAnnouncementComposer.italianNumber(8) == "otto")
        #expect(LapAnnouncementComposer.italianNumber(21) == "ventuno")
        #expect(LapAnnouncementComposer.italianNumber(28) == "ventotto")
        #expect(LapAnnouncementComposer.italianNumber(33) == "trentatré")
        #expect(LapAnnouncementComposer.italianNumber(101) == "centouno")
        #expect(LapAnnouncementComposer.italianNumber(312) == "trecentododici")
        #expect(LapAnnouncementComposer.italianNumber(999) == "novecentonovantanove")
        #expect(LapAnnouncementComposer.italianNumber(1000) == "mille")
    }

    @Test("Lap times are read like a race announcer")
    func spokenTimes() {
        #expect(LapAnnouncementComposer.spokenTime(5.312) == "cinque secondi e trecentododici")
        #expect(LapAnnouncementComposer.spokenTime(12.0) == "dodici secondi")
        #expect(LapAnnouncementComposer.spokenTime(65.045) == "un minuto e cinque secondi e quarantacinque")
        #expect(LapAnnouncementComposer.spokenTime(0.5) == "cinquecento millesimi")
    }

    @Test("Colour names follow the calibrated body hue")
    func colourNames() {
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 4, saturation: 0.92, value: 0.92)) == "rossa")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 215, saturation: 0.9, value: 0.92)) == "blu")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 50, saturation: 0.95, value: 0.96)) == "gialla")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 120, saturation: 0.88, value: 0.88)) == "verde")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.95)) == "bianca")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.5)) == "grigia")
        #expect(LapAnnouncementComposer.colorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.1)) == "nera")
    }

    @Test("Announcement identifies the driver, lap and time")
    func announcementWithDriverName() {
        let car = makeCar(driver: "Mario Rossi")
        let lap = makeLap(car: car)
        let text = LapAnnouncementComposer.announcement(for: lap, car: car)

        #expect(text.contains("Numero uno, Mario Rossi"))
        #expect(text.contains("Giro due"))
        #expect(text.contains("cinque secondi e trecentododici"))
        #expect(text.contains("Nuovo record personale"))
    }

    @Test("Generic driver placeholder falls back to the car colour")
    func announcementUsesColourForPlaceholderDriver() {
        let car = makeCar(driver: "Pilota 1")
        let lap = makeLap(car: car)
        let text = LapAnnouncementComposer.announcement(for: lap, car: car)

        #expect(text.contains("Numero uno, la macchina rossa"))
        #expect(!text.contains("Pilota 1"))
    }

    @Test("Overall best is announced with its own phrase")
    func announcementForOverallBest() {
        let car = makeCar(number: 2, driver: "Lucia Bianchi", color: HSVColor(hue: 215, saturation: 0.9, value: 0.92))
        let lap = makeLap(car: car, lapNumber: 7, lapTime: 4.808, personalBest: true, overallBest: true)
        let text = LapAnnouncementComposer.announcement(for: lap, car: car)

        #expect(text.contains("Numero due, Lucia Bianchi"))
        #expect(text.contains("Giro sette"))
        #expect(text.contains("quattro secondi e ottocentootto"))
        #expect(text.contains("Nuovo miglior giro assoluto"))
        #expect(!text.contains("Nuovo record personale"))
    }

    @Test("Missing car falls back to a number-only identification")
    func announcementWithoutCar() {
        let car = makeCar()
        let lap = makeLap(car: car)
        let text = LapAnnouncementComposer.announcement(for: lap, car: nil)

        #expect(text.hasPrefix("Numero uno. Giro due:"))
    }

    @Test("Compact announcement says only the driver name and short time")
    func compactAnnouncementSaysDriverAndTimeOnly() {
        let car = makeCar(number: 1, driver: "Mario Rossi")
        let lap = makeLap(car: car, lapNumber: 2, lapTime: 5.312, personalBest: true, overallBest: true)
        let text = LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: .compact,
            precision: .tenths
        )

        #expect(text == "Mario Rossi, cinque virgola tre secondi.")
        #expect(!text.contains("Rosso"))
        #expect(!text.contains("Numero"))
        #expect(!text.contains("Giro"))
        #expect(!text.contains("record"))
    }

    @Test("Colour and time announcement remains available as an option")
    func colourAndTimeAnnouncement() {
        let car = makeCar(number: 1, driver: "Mario Rossi")
        let lap = makeLap(car: car, lapNumber: 2, lapTime: 5.312, personalBest: true, overallBest: true)
        let text = LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: .colorAndTime,
            precision: .tenths
        )

        #expect(text == "Rosso, cinque virgola tre secondi.")
        #expect(!text.contains("Mario"))
        #expect(!text.contains("Numero"))
        #expect(!text.contains("Giro"))
        #expect(!text.contains("record"))
    }

    @Test("Short spoken time uses seconds, first decimal digit and optional precision")
    func shortSpokenTimePrecision() {
        #expect(LapAnnouncementComposer.spokenShortTime(5.312, precision: .tenths) == "cinque virgola tre secondi")
        #expect(LapAnnouncementComposer.spokenShortTime(5.399, precision: .tenths) == "cinque virgola tre secondi")
        #expect(LapAnnouncementComposer.spokenShortTime(65.445, precision: .tenths) == "sessantacinque virgola quattro secondi")
        #expect(LapAnnouncementComposer.spokenShortTime(5.0, precision: .tenths) == "cinque secondi")
        #expect(LapAnnouncementComposer.spokenShortTime(5.312, precision: .seconds) == "cinque secondi")
        #expect(LapAnnouncementComposer.spokenShortTime(5.312, precision: .full) == "cinque secondi e trecentododici")
    }

    @Test("Announcement style and time-only option follow the configured settings")
    func announcementStyleOptions() {
        let car = makeCar(number: 2, driver: "Lucia Bianchi", color: HSVColor(hue: 215, saturation: 0.9, value: 0.92))
        let lap = makeLap(car: car, lapNumber: 7, lapTime: 4.808, personalBest: true, overallBest: true)

        let timeOnly = LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: .timeOnly,
            precision: .tenths
        )
        #expect(timeOnly == "Quattro virgola otto secondi.")

        let fullCompactTime = LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: .full,
            precision: .tenths
        )
        #expect(fullCompactTime.contains("Numero due, Lucia Bianchi"))
        #expect(fullCompactTime.contains("Giro sette: quattro virgola otto secondi"))
        #expect(fullCompactTime.contains("Nuovo miglior giro assoluto"))
    }

    @Test("Standalone colour names are masculine and cover grey metallics")
    func standaloneColourNames() {
        #expect(LapAnnouncementComposer.standaloneColorName(for: HSVColor(hue: 4, saturation: 0.92, value: 0.92)) == "rosso")
        #expect(LapAnnouncementComposer.standaloneColorName(for: HSVColor(hue: 215, saturation: 0.9, value: 0.92)) == "blu")
        #expect(LapAnnouncementComposer.standaloneColorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.5)) == "grigio")
        #expect(LapAnnouncementComposer.standaloneColorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.95)) == "bianco")
        #expect(LapAnnouncementComposer.standaloneColorName(for: HSVColor(hue: 0, saturation: 0.05, value: 0.1)) == "nero")
    }
}
