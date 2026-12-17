// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AppKit
import ChronoCarCore
import CoreImage
import Foundation
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import VideoToolbox

enum FeedSource: String, CaseIterable, Identifiable {
    case camera
    case simulator

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .camera: return "Fotocamera"
        case .simulator: return "Simulatore di pista"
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
    @Published var availableCameras: [CameraDeviceDescriptor] = []
    @Published var selectedCameraID: String = ""
    @Published var cameraAvailable: Bool
    @Published var cameraFailed = false
    @Published var lastFrameImage: NSImage?
    @Published var debugMaskImage: NSImage?
    @Published var latestDetections: [CarDetection] = []
    @Published var processingLatencyMs: Double = 0
    @Published var hasBackgroundReference = false
    @Published var countdownLights = 0
    @Published var statusMessage = "Pronto."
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
    private let ciContext = CIContext()
    private let processQueue = DispatchQueue(label: "chronocar.frame-processing", qos: .userInitiated)
    private let frameLock = NSLock()
    private var isProcessingFrame = false
    private var lastPreviewDispatchTime: CFTimeInterval = 0
    private static let preferredCameraKey = "chronocar.preferredCameraID"

    init() {
        let loadedRoster = store.loadRoster()
        let loadedCalibration = store.loadCalibration()
        let loadedConfig = store.loadRaceConfig()
        let loadedEngine = RaceEngine(cars: loadedRoster, config: loadedConfig)
        let descriptors = CameraManager.availableDescriptors()
        let savedCamID = UserDefaults.standard.string(forKey: Self.preferredCameraKey)
        let cameraReady = !descriptors.isEmpty
        let source: FeedSource = cameraReady ? .camera : .simulator

        roster = loadedRoster
        calibration = loadedCalibration
        config = loadedConfig
        engine = loadedEngine
        snapshot = loadedEngine.snapshot
        availableCameras = descriptors
        selectedCameraID = savedCamID.flatMap { id in descriptors.contains(where: { $0.id == id }) ? id : nil } ?? (descriptors.first?.id ?? "")
        cameraAvailable = cameraReady
        feedSource = source

        rebuildSimulator()
        sound.enabled = loadedConfig.audioCuesEnabled
        camera.onDevicesChanged = { [weak self] devices in
            guard let self else { return }
            self.availableCameras = devices
            self.cameraAvailable = !devices.isEmpty
            if !devices.contains(where: { $0.id == self.selectedCameraID }), let first = devices.first {
                self.selectedCameraID = first.id
            }
        }
        camera.onFrame = { [weak self] buffer in
            guard let self else { return }
            self.frameLock.lock()
            if self.isProcessingFrame {
                self.frameLock.unlock()
                return // Drop frame immediately instead of queuing latency
            }
            self.isProcessingFrame = true
            self.frameLock.unlock()

            let timestamp = CACurrentMediaTime() - self.clockOrigin
            self.processFrame(PixelFrame(pixelBuffer: buffer), timestamp: timestamp)
        }
        if feedSource == .camera {
            startCameraFeed()
        } else {
            startSimulatorFeed()
        }
    }

    // MARK: - Feed source

    func setFeedSource(_ source: FeedSource) {
        feedSource = source
        clearBackground()
        switch source {
        case .simulator:
            camera.stop()
            startSimulatorFeed()
            statusMessage = "Simulatore di pista attivo."
        case .camera:
            startCameraFeed()
        }
    }

    func selectCamera(id: String) {
        selectedCameraID = id
        UserDefaults.standard.set(id, forKey: Self.preferredCameraKey)
        clearBackground()
        if feedSource != .camera {
            feedSource = .camera
            stopSimulatorFeed()
            camera.start(preferredDeviceID: id) { running, activeID in
                DispatchQueue.main.async {
                    self.handleCameraStartResult(running: running, activeID: activeID)
                }
            }
        } else {
            camera.selectDevice(id: id) { running, activeID in
                DispatchQueue.main.async {
                    self.handleCameraStartResult(running: running, activeID: activeID)
                }
            }
        }
    }

    func refreshCameras() {
        availableCameras = CameraManager.availableDescriptors()
        cameraAvailable = !availableCameras.isEmpty
    }

    private func startCameraFeed() {
        stopSimulatorFeed()
        let preferred = selectedCameraID.isEmpty ? nil : selectedCameraID
        camera.start(preferredDeviceID: preferred) { running, activeID in
            DispatchQueue.main.async {
                self.handleCameraStartResult(running: running, activeID: activeID)
            }
        }
    }

    private func handleCameraStartResult(running: Bool, activeID: String?) {
        if running {
            self.clockOrigin = CACurrentMediaTime()
            self.cameraFailed = false
            if let activeID {
                self.selectedCameraID = activeID
                let name = self.availableCameras.first(where: { $0.id == activeID })?.displayLabel ?? "Fotocamera"
                self.statusMessage = "\(name) attiva."
            } else {
                self.statusMessage = "Fotocamera attiva."
            }
        } else {
            self.cameraFailed = true
            self.feedSource = .simulator
            self.startSimulatorFeed()
            self.statusMessage = self.cameraFailureMessage()
        }
    }

    private func cameraFailureMessage() -> String {
        switch camera.lastFailure {
        case .permissionDenied:
            return "Accesso alla fotocamera negato: concedilo in Impostazioni di Sistema › Privacy e sicurezza › Fotocamera. Fallback al simulatore."
        case .noCamera:
            return "Nessuna fotocamera rilevata. Fallback al simulatore."
        case .configuration, nil:
            return "Fotocamera non disponibile. Fallback al simulatore."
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
        defer {
            frameLock.lock()
            isProcessingFrame = false
            frameLock.unlock()
        }

        let currentRoster = roster
        let currentCal = calibration
        let currentTech = config.recognitionTechnology
        let wantMask = showDebugMask

        let output = processor.process(
            frame: frame,
            timestamp: timestamp,
            cars: currentRoster,
            calibration: currentCal,
            technology: currentTech,
            includeDebugMask: wantMask
        )
        for crossing in output.crossings {
            engine.recordCrossing(carId: crossing.carId, at: crossing.timestamp)
        }
        engine.tick(currentTime: timestamp)

        let snapshot = engine.snapshot
        let detections = output.analysis.detections
        let latencyMs = output.analysis.processingDurationMs

        let now = CACurrentMediaTime()
        let shouldUpdatePreview = (now - lastPreviewDispatchTime) >= (1.0 / 30.0)
        var cgImage: CGImage? = nil
        var maskImage: CGImage? = nil

        if shouldUpdatePreview {
            lastPreviewDispatchTime = now
            if let frameImage = frame.cgImage {
                cgImage = frameImage
            } else if let pixelBuffer = frame.pixelBuffer {
                var vtImage: CGImage?
                VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &vtImage)
                if let vtImage {
                    cgImage = vtImage
                } else if let ciImage = frame.makeCIImage() {
                    cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent)
                }
            }
            maskImage = output.analysis.debugMaskImage
        }

        DispatchQueue.main.async {
            self.snapshot = snapshot
            self.latestDetections = detections
            self.processingLatencyMs = latencyMs
            if let cgImage {
                self.lastCGImage = cgImage
                self.lastFrameImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
            if shouldUpdatePreview {
                self.debugMaskImage = maskImage.map {
                    NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                }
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
        processQueue.async { [weak self] in
            self?.processor.resetTracker()
        }
        engine.startSession(at: currentTimestamp())
        sound.enabled = config.audioCuesEnabled
        statusMessage = "Sessione avviata — \(config.mode.displayName)."
    }

    func pauseRace() {
        engine.pauseSession(at: currentTimestamp())
        statusMessage = "Sessione in pausa."
    }

    func resumeRace() {
        engine.resumeSession(at: currentTimestamp())
        statusMessage = "Sessione ripresa."
    }

    func finishRace() {
        engine.forceFinish(at: currentTimestamp())
        statusMessage = "Sessione terminata."
    }

    func resetRace() {
        engine.resetSession()
        processQueue.async { [weak self] in
            self?.processor.resetTracker()
        }
        lastLapTotal = 0
        lastCountdownLights = 0
        lastStatus = .idle
        countdownLights = 0
        statusMessage = "Sessione azzerata."
    }

    func setTechnology(_ technology: RecognitionTechnology) {
        config.recognitionTechnology = technology
        engine.setRecognitionTechnology(technology)
        saveRaceConfig()
        statusMessage = "Rilevamento: \(technology.displayName)."
    }

    // MARK: - Background & Car Calibration

    func captureBackground() {
        guard let cg = lastCGImage else {
            statusMessage = "Nessun frame disponibile per catturare lo sfondo."
            return
        }
        let bgFrame = PixelFrame(cgImage: cg)
        processQueue.async { [weak self] in
            self?.processor.setBackgroundFrame(bgFrame)
        }
        hasBackgroundReference = true
        calibration.useBackgroundSubtraction = true
        saveCalibration()
        statusMessage = "Sfondo pista catturato! Ora i colori e le auto bicolore sono isolati dal tracciato."
    }

    func clearBackground() {
        processQueue.async { [weak self] in
            self?.processor.setBackgroundFrame(nil)
        }
        hasBackgroundReference = false
    }

    func resetCalibrationDefaults() {
        calibration = CalibrationConfig()
        saveCalibration()
        statusMessage = "Calibrazione ripristinata ai valori predefiniti."
    }

    func rebuildSimulator() {
        simulator = TrackSimulator(cars: roster)
        engine.updateCars(roster)
    }

    var activeCarCount: Int {
        roster.filter(\.isEnabled).count
    }

    func setActiveCarCount(_ count: Int) {
        let clamped = min(roster.count, max(1, count))
        for idx in roster.indices {
            roster[idx].isEnabled = idx < clamped
        }
        saveRoster()
        statusMessage = "\(clamped) piloti attivi."
    }

    func toggleCarEnabled(at index: Int) {
        guard roster.indices.contains(index) else { return }
        roster[index].isEnabled.toggle()
        saveRoster()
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
        let patch = CGRect(
            x: max(0.0, point.x - 0.02),
            y: max(0.0, point.y - 0.02),
            width: 0.04,
            height: 0.04
        )
        sampleCarRegion(normalizedRect: patch, carIndex: carIndex)
    }

    /// Samples primary color, optional secondary color (for two-tone cars), and ML FeaturePrint from `normalizedRect`.
    func sampleCarRegion(normalizedRect: CGRect, carIndex: Int, appendMLOnly: Bool = false) {
        guard let cgImage = lastCGImage, roster.indices.contains(carIndex) else { return }
        guard let sample = ColorDetector.sampleCarRegion(
            from: PixelFrame(cgImage: cgImage),
            normalizedRect: normalizedRect
        ) else {
            statusMessage = "Nessun campione valido in questa area."
            return
        }

        if !appendMLOnly {
            roster[carIndex].calibratedColor = sample.primaryColor
            roster[carIndex].secondaryColor = sample.secondaryColor
        }
        if let fpData = sample.featurePrintData {
            var samples = roster[carIndex].appearanceSamplesData
            samples.append(fpData)
            if samples.count > 5 {
                samples.removeFirst(samples.count - 5)
            }
            roster[carIndex].appearanceSamplesData = samples
        }

        saveRoster()
        let twoTone = sample.secondaryColor != nil ? " + 2° colore" : ""
        let mlTag = sample.featurePrintData != nil ? " + ML visivo" : ""
        statusMessage = "Auto #\(roster[carIndex].carNumber) calibrata (colore\(twoTone)\(mlTag))."
    }

    func clearSecondaryColor(carIndex: Int) {
        guard roster.indices.contains(carIndex) else { return }
        roster[carIndex].secondaryColor = nil
        saveRoster()
    }

    func clearVisualModel(carIndex: Int) {
        guard roster.indices.contains(carIndex) else { return }
        roster[carIndex].appearanceSamplesData.removeAll()
        saveRoster()
        statusMessage = "Modello ML visivo rimosso per auto #\(roster[carIndex].carNumber)."
    }

    func setPrimaryColor(swiftUIColor: Color, carIndex: Int) {
        guard roster.indices.contains(carIndex),
              let nsColor = NSColor(swiftUIColor).usingColorSpace(.sRGB) else { return }
        roster[carIndex].calibratedColor = HSVColor(
            red: Double(nsColor.redComponent),
            green: Double(nsColor.greenComponent),
            blue: Double(nsColor.blueComponent)
        )
        saveRoster()
    }

    func setSecondaryColor(swiftUIColor: Color, carIndex: Int) {
        guard roster.indices.contains(carIndex),
              let nsColor = NSColor(swiftUIColor).usingColorSpace(.sRGB) else { return }
        roster[carIndex].secondaryColor = HSVColor(
            red: Double(nsColor.redComponent),
            green: Double(nsColor.greenComponent),
            blue: Double(nsColor.blueComponent)
        )
        saveRoster()
    }

    // MARK: - Export

    func exportCSV() {
        guard let url = savePanelURL(allowed: [.commaSeparatedText], suggested: "risultati.csv") else { return }
        try? engine.exportCSV().write(to: url, atomically: true, encoding: .utf8)
        statusMessage = "CSV esportato in \(url.lastPathComponent)."
    }

    func exportJSON() {
        guard let url = savePanelURL(allowed: [.json], suggested: "risultati.json") else { return }
        do {
            try engine.exportJSON().write(to: url, options: [.atomic])
            statusMessage = "JSON esportato in \(url.lastPathComponent)."
        } catch {
            statusMessage = "Esportazione JSON non riuscita: \(error.localizedDescription)"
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

extension HSVColor {
    var swiftUIColor: Color {
        let rgb = rgbComponents
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
