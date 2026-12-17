// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// JSON persistence for car roster, calibration and race config inside Application Support.
/// Inject `directoryURL` in tests to avoid touching the real app container.
public struct ProfileStore: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser
            self.directoryURL = base.appendingPathComponent("ChronoCar", isDirectory: true)
        }
    }

    private static let rosterFilename = "roster.json"
    private static let calibrationFilename = "calibration.json"
    private static let raceConfigFilename = "raceConfig.json"
    private static let backgroundFilename = "background.json"

    public func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    // MARK: - Roster

    /// Loads the saved car roster, falling back to the built-in 8-car default roster.
    public func loadRoster() -> [CarProfile] {
        guard let stored: [CarProfile] = read([CarProfile].self, from: Self.rosterFilename),
              !stored.isEmpty else {
            return CarProfile.defaultRoster()
        }
        return stored
    }

    public func saveRoster(_ cars: [CarProfile]) throws {
        try write(cars, to: Self.rosterFilename)
    }

    // MARK: - Calibration

    public func loadCalibration() -> CalibrationConfig {
        read(CalibrationConfig.self, from: Self.calibrationFilename) ?? CalibrationConfig()
    }

    public func saveCalibration(_ calibration: CalibrationConfig) throws {
        try write(calibration, to: Self.calibrationFilename)
    }

    // MARK: - Race config

    public func loadRaceConfig() -> RaceConfig {
        read(RaceConfig.self, from: Self.raceConfigFilename) ?? RaceConfig()
    }

    public func saveRaceConfig(_ config: RaceConfig) throws {
        try write(config, to: Self.raceConfigFilename)
    }

    // MARK: - Background reference

    public func loadBackground() -> StoredBackgroundReference? {
        read(StoredBackgroundReference.self, from: Self.backgroundFilename)
    }

    public func saveBackground(_ background: StoredBackgroundReference) throws {
        try write(background, to: Self.backgroundFilename)
    }

    public func clearBackground() {
        try? FileManager.default.removeItem(at: directoryURL.appendingPathComponent(Self.backgroundFilename))
    }

    // MARK: - JSON helpers

    private func write<T: Encodable>(_ value: T, to filename: String) throws {
        try ensureDirectoryExists()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(value)
        try data.write(to: directoryURL.appendingPathComponent(filename), options: [.atomic])
    }

    private func read<T: Decodable>(_ type: T.Type, from filename: String) -> T? {
        let url = directoryURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}