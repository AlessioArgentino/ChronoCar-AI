// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
@testable import ChronoCarCore

@Suite("Core Domain Models")
struct ModelsTests {
    @Test("Default roster provides 8 distinct 1:43 car profiles")
    func defaultRosterHasEightCars() {
        let roster = CarProfile.defaultRoster()
        #expect(roster.count == 8)
        let ids = Set(roster.map(\.carNumber))
        #expect(ids == Set(1...8))
        let payloads = Set(roster.map(\.qrPayload))
        #expect(payloads.count == 8)
    }

    @Test("HSVColor circular hue distance wraps properly across 0/360 degrees")
    func circularHueDistance() {
        let redA = HSVColor(hue: 355, saturation: 0.9, value: 0.9)
        let redB = HSVColor(hue: 5, saturation: 0.9, value: 0.9)
        let dist = redA.hueDistance(to: redB)
        #expect(abs(dist - 10.0) < 0.001)
    }

    @Test("HSVColor converts from RGB and back accurately")
    func rgbToHsvConversion() {
        let pureRed = HSVColor(red: 1.0, green: 0.0, blue: 0.0)
        #expect(abs(pureRed.hue - 0.0) < 0.5 || abs(pureRed.hue - 360.0) < 0.5)
        #expect(abs(pureRed.saturation - 1.0) < 0.01)
        #expect(abs(pureRed.value - 1.0) < 0.01)

        let green = HSVColor(red: 0.0, green: 0.8, blue: 0.2)
        let rgb = green.rgbComponents
        #expect(abs(rgb.red - 0.0) < 0.02)
        #expect(abs(rgb.green - 0.8) < 0.02)
        #expect(abs(rgb.blue - 0.2) < 0.02)
    }

    @Test("CalibrationConfig Codable round-trip preserves finish line and color tolerances")
    func calibrationCodableRoundTrip() throws {
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.45, y: 0.15),
            finishLineEnd: NormalizedPoint(x: 0.45, y: 0.85),
            corridorHalfWidth: 0.06,
            crossingDirection: .forward,
            minLapIntervalSeconds: 2.5,
            hueTolerance: 18.0,
            saturationTolerance: 0.35,
            valueTolerance: 0.40,
            minBlobPixelCount: 35
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(CalibrationConfig.self, from: data)
        #expect(decoded == config)
    }

    @Test("RaceConfig notification and time precision defaults stay concise")
    func raceConfigAnnouncementDefaults() {
        let config = RaceConfig()
        #expect(config.audioCuesEnabled)
        #expect(config.announcementStyle == .compact)
        #expect(config.announcementTimePrecision == .tenths)
        #expect(LapAnnouncementStyle.compact.displayName.contains("pilota"))
    }

    @Test("RaceConfig round-trips announcement settings and migrates legacy JSON")
    func raceConfigAnnouncementSettingsRoundTripAndLegacyMigration() throws {
        let config = RaceConfig(
            mode: .officialRace,
            targetLaps: 20,
            sessionDurationSeconds: 120,
            announcementStyle: .full,
            announcementTimePrecision: .seconds
        )
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(RaceConfig.self, from: data)
        #expect(decoded == config)

        let legacy = """
        {"mode":"officialRace","recognitionTechnology":"color","raceLimitType":"laps","targetLaps":20,"sessionDurationSeconds":90,"useCountdownLights":false,"audioCuesEnabled":true}
        """
        let migrated = try JSONDecoder().decode(RaceConfig.self, from: Data(legacy.utf8))
        #expect(migrated.mode == .officialRace)
        #expect(migrated.targetLaps == 20)
        #expect(migrated.sessionDurationSeconds == 90)
        #expect(!migrated.useCountdownLights)
        #expect(migrated.announcementStyle == .compact)
        #expect(migrated.announcementTimePrecision == .tenths)
    }

    @Test("FinishLine geometry computes signed distance and projection along segment")
    func finishLineSignedDistanceAndProjection() {
        // Vertical line at x = 0.5 from y = 0.2 to y = 0.8 (A=(0.5,0.2) -> B=(0.5,0.8))
        let config = CalibrationConfig(
            finishLineStart: NormalizedPoint(x: 0.5, y: 0.2),
            finishLineEnd: NormalizedPoint(x: 0.5, y: 0.8),
            corridorHalfWidth: 0.05
        )
        let leftPoint = NormalizedPoint(x: 0.4, y: 0.5)
        let rightPoint = NormalizedPoint(x: 0.6, y: 0.5)

        let geomLeft = config.geometry(for: leftPoint)
        let geomRight = config.geometry(for: rightPoint)

        #expect(abs(geomLeft.projectionT - 0.5) < 0.001)
        #expect(abs(geomRight.projectionT - 0.5) < 0.001)
        #expect(geomLeft.signedDistance * geomRight.signedDistance < 0)
        #expect(abs(abs(geomLeft.signedDistance) - 0.1) < 0.001)
    }
}
