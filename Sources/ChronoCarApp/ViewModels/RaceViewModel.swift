// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AppKit
import ChronoCarCore
import Foundation
import QuartzCore
import UniformTypeIdentifiers

enum FeedSource: String, CaseIterable, Identifiable {
    case camera
    case simulator

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .camera: return "Camera"
        case .simulator: return "Track Simulator"
        }
    }
}

/// Coordinates frame processing (camera or simulator), the race engine, persistence and audio cues.
final class RaceViewModel: ObservableObject {
    @Published var roster: [CarProfile]
    @Published var calibration: CalibrationConfig
    @Published var config: RaceConfig
    @Published var snapshot: RaceSnapshot
    @Published var feedSource: FeedSource
    @Published var cameraAvailable: Bool
    @Published var lastFrameImage: NSImage?
    @Published var debugMaskImage: NSImage?
    @Published var countdownLights = 0
    @Published var statusMessage = "Ready."
    @Published var showDebugMask = false
    @Published var eyedropperArmed = false

    private let engine: RaceEngine
    private var processor = FrameProcessor()
    private let store = ProfileStore()
    private let sound = SoundManager()
    private let camera = CameraManager()
    private var simulator: TrackSimulator?
    private var simTimer: DispatchSourceTimer?
    private var simTime = 0.0
    private var clockOrigin = CACurrentMediaTime()
    private var lastCGImage: CGImage?
    private var lastLapTotal = 0
    private var lastCountdownLights = 0
    private var lastStatus: RaceSessionStatus = .idle
    private let processQueue = DispatchQueue(label: "chronocar.frame-processing", qos: .userInitiated)

    init() {
        roster = store.loadRoster()
        calibration = store.loadCalibration()
        config = store.loadRaceConfig()
        engine = RaceEngine(cars: roster, config: config)
        snapshot = engine.snapshot
        cameraAvailable = CameraManager.isCameraAvailable()
        feedSource = cameraAvailable ? .camera : .simulator
        rebuildSimulator()
        sound.enabled = config.audioCuesEnabled
        camera.onFrame = { [weak self] buffer in
            guard let self else { return }
            let timestamp = CACurrentMediaTime() - self.clockOrigin
            self.processFrame(PixelFrame(pixelBuffer: buffer), timestamp: timestamp)
        }
        if feedSource == .simulator {
            startSimulatorFeed()
        }
    }

    // MARK: - Feed source

    func setFeedSource(_ source: FeedSource) {
        feedSource = source
        switch source {
        case .simulator:
            camera.stop()
            startSimulatorFeed()
            statusMessage = "Track Simulator feed active."
        case .camera:
            stopSimulatorFeed()
            camera.start { running in
                DispatchQueue.main.async {
                    if running {
                        self.clockOrigin = CACurrentMediaTime()
                        self.statusMessage = "Camera feed active."
                    } else {
                        self.feedSource = .simulator
                        self.startSimulatorFeed()
                        self.statusMessage = "Camera unavailable — Track Simulator fallback engaged."
                    }
                }
            }
        }
    }

    private func startSimulatorFeed() {
        stopSimulatorFeed()
        simTime = 0.0
        clockOrigin = CACurrentMediaTime()
        let timer = DispatchSource.makeTimerSource(queue: processQueue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60.0)
        timer.setEventHandler { [weak self] in
            guard let self, let simulator = self.simulator else { return }
            let t = self.simTime
            self.simTime += 1.0 / 60.0
            guard let cgImage = try? simulator.renderFrame(at: t) else { return }
            self.processFrame(PixelFrame(cgImage: cgImage), timestamp: t)
        }
        simTimer = timer
        timer.resume()
    }

    private func stopSimulatorFeed() {
        simTimer?.cancel()
        simTimer = nil
    }

    // MARK: - Frame processing

    private func processFrame(_ frame: PixelFrame, timestamp: Double) {
        let output = processor.process(
            frame: frame,
            timestamp: timestamp,
            cars: roster,
            calibration: calibration,
            technology: config.recognitionTechnology,
            includeDebugMask: showDebugMask
        )
        for crossing in output.crossings {
            engine.recordCrossing(carId: crossing.carId, at: crossing.timestamp)
        }
        engine.tick(currentTime: timestamp)

        let snapshot = engine.snapshot
        let cgImage = frame.cgImage
        let maskImage = output.analysis.debugMaskImage

        DispatchQueue.main.async {
            self.snapshot = snapshot
            self.lastCGImage = cgImage
            if let cgImage {
                self.lastFrameImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
            self.debugMaskImage = maskImage.map {
                NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
            }
            self.playCues()
        }
    }

    private func playCues() {
        let lapTotal = snapshot.standings.reduce(0) { $0 + $1.completedLaps }
        if lapTotal > lastLapTotal {
            sound.lapChime()
        }
        lastLapTotal = lapTotal

        switch snapshot.status {
        case .countdown(let lightsLit):
            if lightsLit != lastCountdownLights {
                sound.countdownBeep(lightsLit: lightsLit)
            }
            lastCountdownLights = lightsLit
        case .running where lastStatus != .running:
            sound.greenFlag()
        case .finished where lastStatus != .finished:
            sound.checkeredFlag()
        default:
            break
        }
        lastStatus = snapshot.status
        countdownLights = {
            if case .countdown(let lights) = snapshot.status { return lights }
            return 0
        }()
    }

    // MARK: - Session control

    func currentTimestamp() -> Double {
        feedSource == .simulator ? simTime : CACurrentMediaTime() - clockOrigin
    }

    func startRace() {
        engine.updateCars(roster)
        engine.updateConfig(config)
        engine.startSession(at: currentTimestamp())
        sound.enabled = config.audioCuesEnabled
        statusMessage = "Session started — \(config.mode.displayName)."
    }

    func pauseRace() {
        engine.pauseSession(at: currentTimestamp())
        statusMessage = "Session paused."
    }

    func resumeRace() {
        engine.resumeSession(at: currentTimestamp())
        statusMessage = "Session resumed."
    }

    func finishRace() {
        engine.forceFinish(at: currentTimestamp())
        statusMessage = "Session finished."
    }

    func resetRace() {
        engine.resetSession()
        lastLapTotal = 0
        lastCountdownLights = 0
        lastStatus = .idle
        countdownLights = 0
        statusMessage = "Session reset."
    }

    func setTechnology(_ technology: RecognitionTechnology) {
        config.recognitionTechnology = technology
        engine.setRecognitionTechnology(technology)
        saveRaceConfig()
        statusMessage = "Recognition technology: \(technology.displayName)."
    }

    // MARK: - Roster / calibration

    func rebuildSimulator() {
        simulator = TrackSimulator(cars: roster)
        engine.updateCars(roster)
    }

    func saveRoster() {
        try? store.saveRoster(roster)
        rebuildSimulator()
    }

    func saveCalibration() {
        try? store.saveCalibration(calibration)
    }

    func saveRaceConfig() {
        try? store.saveRaceConfig(config)
    }

    /// Samples the color under `point` from the last frame and assigns it to the given car.
    func eyedrop(at point: NormalizedPoint, carIndex: Int) {
        guard let cgImage = lastCGImage, roster.indices.contains(carIndex) else { return }
        guard let hsv = ColorDetector.sampleColor(from: PixelFrame(cgImage: cgImage), normalizedCenter: point) else {
            statusMessage = "No color sample at that point."
            return
        }
        roster[carIndex].calibratedColor = hsv
        saveRoster()
        statusMessage = "Sampled color for car #\(roster[carIndex].carNumber)."
    }

    // MARK: - Export

    func exportCSV() {
        guard let url = savePanelURL(allowed: [.commaSeparatedText], suggested: "results.csv") else { return }
        try? engine.exportCSV().write(to: url, atomically: true, encoding: .utf8)
        statusMessage = "CSV exported to \(url.lastPathComponent)."
    }

    func exportJSON() {
        guard let url = savePanelURL(allowed: [.json], suggested: "results.json") else { return }
        do {
            try engine.exportJSON().write(to: url, options: [.atomic])
            statusMessage = "JSON exported to \(url.lastPathComponent)."
        } catch {
            statusMessage = "JSON export failed: \(error.localizedDescription)"
        }
    }

    private func savePanelURL(allowed: [UTType], suggested: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = allowed
        panel.nameFieldStringValue = suggested
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}