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
/// All frame pipeline work (processor, background reference, tracker, captures) is serialized
/// on `processQueue`; UI state is published back on the main thread.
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
    @Published var latestDetectionCrops: [UUID: NSImage] = [:]
    @Published var processingLatencyMs: Double = 0
    @Published var hasBackgroundReference = false
    @Published var isCapturingBackground = false
    @Published var backgroundThumbnail: NSImage?
    @Published var backgroundSuppressedPercent: Double?
    @Published var showBackgroundDifference = false
    @Published var countdownLights = 0
    @Published var statusMessage = "Pronto."
    @Published var showDebugMask = false
    @Published var eyedropperArmed = false
    @Published var negativeSampleArmed = false
    @Published var calibrationHighlightCarNumber: Int?
    @Published var showCalibrationPreview = false

    private let engine: RaceEngine
    private var processor = FrameProcessor()
    private let store = ProfileStore()
    private let sound = SoundManager()
    private let announcer = LapAnnouncer()
    private var announcedLapIDs: Set<UUID> = []
    private let camera = CameraManager()
    private var simulator: TrackSimulator?
    private let simulatorLock = NSLock()
    private var simTimer: DispatchSourceTimer?
    private var simTime = 0.0
    private let simTimeLock = NSLock()
    private var clockOrigin = CACurrentMediaTime()
    private var lastCGImage: CGImage?
    private var latestSampleCGImage: CGImage?
    private var lastLapTotal = 0
    private var lastCountdownLights = 0
    private var lastStatus: RaceSessionStatus = .idle
    private let ciContext = CIContext()
    private let processQueue = DispatchQueue(label: "chronocar.frame-processing", qos: .userInitiated)
    private let frameLock = NSLock()
    private var isProcessingFrame = false
    private var lastPreviewDispatchTime: CFTimeInterval = 0
    private static let preferredCameraKey = "chronocar.preferredCameraID"

    // Background capture state (touched only on processQueue).
    private var backgroundCaptureActive = false
    private var backgroundCaptureFrames: [PixelFrame] = []
    private var backgroundCaptureLastTimestamp = -999.0
    private var backgroundCaptureSourceID: String?
    private let backgroundCaptureInterval = 0.06
    private let backgroundCaptureFrameCount = 5

    init() {
        let loadedRoster = store.loadRoster()
        let loadedCalibration = store.loadCalibration()
        let loadedConfig = store.loadRaceConfig()
        let loadedEngine = RaceEngine(cars: loadedRoster, config: loadedConfig)
        let descriptors = CameraManager.availableDescriptors()
        let savedCamID = UserDefaults.standard.string(forKey: Self.preferredCameraKey)
        let cameraReady = !descriptors.isEmpty
        let source: FeedSource = cameraReady ? .camera : .simulator
        let selectedID = savedCamID.flatMap { id in descriptors.contains(where: { $0.id == id }) ? id : nil } ?? (descriptors.first?.id ?? "")
        let expectedSourceID = source == .simulator ? "simulator" : selectedID

        roster = loadedRoster
        calibration = loadedCalibration
        config = loadedConfig
        engine = loadedEngine
        snapshot = loadedEngine.snapshot
        availableCameras = descriptors
        selectedCameraID = selectedID
        cameraAvailable = cameraReady
        feedSource = source

        // Restore persisted track background when it belongs to the active source.
        if let storedBg = store.loadBackground(),
           storedBg.cameraID == nil || storedBg.cameraID == expectedSourceID,
           let bgFrame = storedBg.pixelFrame {
            processor.setBackgroundFrame(bgFrame)
            hasBackgroundReference = true
            backgroundThumbnail = Self.makeImage(from: bgFrame)
        }

        rebuildSimulator()
        sound.enabled = loadedConfig.audioCuesEnabled
        announcer.enabled = loadedConfig.audioCuesEnabled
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
            let frame = PixelFrame(pixelBuffer: buffer)
            self.processQueue.async {
                autoreleasepool {
                    self.processFrame(frame, timestamp: timestamp)
                }
                self.frameLock.lock()
                self.isProcessingFrame = false
                self.frameLock.unlock()
            }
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
        simTimeLock.lock()
        simTime = 0.0
        simTimeLock.unlock()
        clockOrigin = CACurrentMediaTime()
        let timer = DispatchSource.makeTimerSource(queue: processQueue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.simulatorLock.lock()
            let simulator = self.simulator
            self.simulatorLock.unlock()
            guard let simulator else { return }
            self.simTimeLock.lock()
            let t = self.simTime
            self.simTime += 1.0 / 60.0
            self.simTimeLock.unlock()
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

    // MARK: - Frame processing (always on processQueue)

    private static let previewInterval: CFTimeInterval = 1.0 / 20.0
    private static let previewMaxDimension = 960

    private func processFrame(_ frame: PixelFrame, timestamp: Double) {
        autoreleasepool {
            // Collect a 5-frame burst spaced over time for the background reference median.
            // Frames are downscaled to the persisted background resolution first so the
            // one-off median stays fast and memory friendly.
            if backgroundCaptureActive {
                if backgroundCaptureFrames.isEmpty || (timestamp - backgroundCaptureLastTimestamp) >= backgroundCaptureInterval {
                    let captured = frame.downscaled(maxDimension: 320) ?? frame
                    backgroundCaptureFrames.append(captured)
                    backgroundCaptureLastTimestamp = timestamp
                    if backgroundCaptureFrames.count >= backgroundCaptureFrameCount {
                        finishBackgroundCapture()
                    } else {
                        let count = backgroundCaptureFrames.count
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.isCapturingBackground else { return }
                            self.statusMessage = "Cattura sfondo in corso… \(count)/\(self.backgroundCaptureFrameCount)"
                        }
                    }
                }
            }

            let currentRoster = roster
            let currentCal = calibration
            let currentTech = config.recognitionTechnology
            let highlight = showCalibrationPreview ? calibrationHighlightCarNumber : nil
            let wantMask = showDebugMask || showBackgroundDifference || highlight != nil

            let output = processor.process(
                frame: frame,
                timestamp: timestamp,
                cars: currentRoster,
                calibration: currentCal,
                technology: currentTech,
                includeDebugMask: wantMask,
                highlightCarNumber: highlight
            )
            for crossing in output.crossings {
                engine.recordCrossing(carId: crossing.carId, at: crossing.timestamp)
            }
            engine.tick(currentTime: timestamp)

            let now = CACurrentMediaTime()
            guard (now - lastPreviewDispatchTime) >= Self.previewInterval else { return }
            lastPreviewDispatchTime = now

            let snapshot = engine.snapshot
            let detections = output.analysis.detections
            let latencyMs = output.analysis.processingDurationMs
            let suppressedPercent = output.analysis.backgroundSuppressedRatio.map { $0 * 100.0 }

            var fullCGImage: CGImage? = nil
            if let frameImage = frame.cgImage {
                fullCGImage = frameImage
            } else if let pixelBuffer = frame.pixelBuffer {
                var vtImage: CGImage?
                VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &vtImage)
                if let vtImage {
                    fullCGImage = vtImage
                } else if let ciImage = frame.makeCIImage() {
                    fullCGImage = ciContext.createCGImage(ciImage, from: ciImage.extent)
                }
            }
            if let fullCGImage {
                latestSampleCGImage = fullCGImage
            }
            let previewCGImage = fullCGImage.flatMap {
                Self.makePreviewCGImage(from: $0, maxDimension: Self.previewMaxDimension)
            }
            let maskImage = output.analysis.debugMaskImage

            var crops: [UUID: NSImage] = [:]
            if let cropSource = previewCGImage ?? fullCGImage, !detections.isEmpty {
                let w = CGFloat(cropSource.width)
                let h = CGFloat(cropSource.height)
                for det in detections {
                    let box = det.boundingBox.insetBy(dx: -0.012, dy: -0.012)
                    let px = CGRect(
                        x: max(0, box.minX * w),
                        y: max(0, box.minY * h),
                        width: max(1, min(w, box.maxX * w) - max(0, box.minX * w)),
                        height: max(1, min(h, box.maxY * h) - max(0, box.minY * h))
                    ).integral
                    if let cropped = cropSource.cropping(to: px) {
                        crops[det.id] = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
                    }
                }
            }

            DispatchQueue.main.async {
                if self.snapshot != snapshot {
                    self.snapshot = snapshot
                }
                if self.latestDetections != detections {
                    self.latestDetections = detections
                }
                if abs(self.processingLatencyMs - latencyMs) > 0.05 {
                    self.processingLatencyMs = latencyMs
                }
                if self.backgroundSuppressedPercent != suppressedPercent {
                    self.backgroundSuppressedPercent = suppressedPercent
                }
                if let previewCGImage {
                    self.lastCGImage = previewCGImage
                    self.lastFrameImage = NSImage(
                        cgImage: previewCGImage,
                        size: NSSize(width: previewCGImage.width, height: previewCGImage.height)
                    )
                }
                if let maskImage {
                    self.debugMaskImage = NSImage(cgImage: maskImage, size: NSSize(width: maskImage.width, height: maskImage.height))
                } else if self.debugMaskImage != nil {
                    self.debugMaskImage = nil
                }
                if !crops.isEmpty || !self.latestDetectionCrops.isEmpty {
                    self.latestDetectionCrops = crops
                }
                self.playCues()
            }
        }
    }

    private static func makePreviewCGImage(from cgImage: CGImage, maxDimension: Int) -> CGImage {
        let w = cgImage.width
        let h = cgImage.height
        let maxSide = max(w, h)
        guard maxSide > maxDimension else { return cgImage }
        let scale = Double(maxDimension) / Double(maxSide)
        let tw = max(1, Int((Double(w) * scale).rounded()))
        let th = max(1, Int((Double(h) * scale).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: tw,
            height: th,
            bitsPerComponent: 8,
            bytesPerRow: tw * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return cgImage }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: tw, height: th))
        return ctx.makeImage() ?? cgImage
    }

    private func finishBackgroundCapture() {
        let frames = backgroundCaptureFrames
        backgroundCaptureFrames.removeAll()
        backgroundCaptureActive = false
        let sourceID = backgroundCaptureSourceID
        guard let median = PixelFrame.medianFrame(from: frames) else {
            DispatchQueue.main.async { [weak self] in
                self?.isCapturingBackground = false
                self?.statusMessage = "Cattura sfondo non riuscita: nessun fotogramma disponibile."
            }
            return
        }
        processor.setBackgroundFrame(median)
        if let stored = StoredBackgroundReference(frame: median, maxDimension: 320, cameraID: sourceID) {
            try? store.saveBackground(stored)
        }
        let thumbnail = Self.makeImage(from: median)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isCapturingBackground = false
            self.hasBackgroundReference = true
            self.backgroundThumbnail = thumbnail
            self.backgroundSuppressedPercent = nil
            self.calibration.useBackgroundSubtraction = true
            self.saveCalibration()
            self.statusMessage = "Sfondo pista catturato! Il tracciato viene escluso dal rilevamento."
        }
    }

    private static func makeImage(from frame: PixelFrame) -> NSImage? {
        guard let cg = frame.makeCGImage() else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private func playCues() {
        if sound.enabled != config.audioCuesEnabled {
            sound.enabled = config.audioCuesEnabled
        }
        if announcer.enabled != config.audioCuesEnabled {
            announcer.enabled = config.audioCuesEnabled
        }

        // Announce every newly recorded lap exactly once, oldest first so the
        // commentary follows the order in which the cars crossed the line.
        let newLaps = snapshot.recentLaps.filter { !announcedLapIDs.contains($0.id) }
        let lapTotal = snapshot.standings.reduce(0) { $0 + $1.completedLaps }
        if lapTotal > lastLapTotal {
            sound.lapChime()
        }
        lastLapTotal = lapTotal

        if !newLaps.isEmpty {
            for lap in newLaps.reversed() {
                let car = roster.first { $0.id == lap.carId }
                announcer.announce(
                    lap: lap,
                    car: car,
                    style: config.announcementStyle,
                    timePrecision: config.announcementTimePrecision
                )
            }
            announcedLapIDs.formUnion(newLaps.map(\.id))
            // Keep the bookkeeping bounded to the laps the engine still exposes.
            announcedLapIDs.formIntersection(Set(snapshot.recentLaps.map(\.id)))
        }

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
        let lights = {
            if case .countdown(let lights) = snapshot.status { return lights }
            return 0
        }()
        if countdownLights != lights {
            countdownLights = lights
        }
    }

    // MARK: - Session control

    func currentTimestamp() -> Double {
        if feedSource == .simulator {
            simTimeLock.lock()
            defer { simTimeLock.unlock() }
            return simTime
        }
        return CACurrentMediaTime() - clockOrigin
    }

    func startRace() {
        engine.updateCars(roster)
        engine.updateConfig(config)
        processQueue.async { [weak self] in
            self?.processor.resetTracker()
        }
        announcedLapIDs.removeAll()
        announcer.clear()
        engine.startSession(at: currentTimestamp())
        sound.enabled = config.audioCuesEnabled
        let status = engine.snapshot.status
        switch status {
        case .countdown:
            statusMessage = "Avvio \(config.mode.displayName) — countdown 5 luci."
        default:
            statusMessage = "Sessione avviata — \(config.mode.displayName)."
        }
    }

    func pauseRace() {
        engine.pauseSession(at: currentTimestamp())
        if engine.snapshot.status == .paused {
            statusMessage = "Sessione in pausa."
        } else {
            statusMessage = "Pausa non disponibile: avvia prima la sessione."
        }
    }

    func resumeRace() {
        engine.resumeSession(at: currentTimestamp())
        let status = engine.snapshot.status
        if status == .paused {
            statusMessage = "Ripresa non riuscita: la sessione non era in pausa."
        } else if status.isCountdown {
            statusMessage = "Sessione ripresa — countdown in corso."
        } else {
            statusMessage = "Sessione ripresa."
        }
    }

    func finishRace() {
        engine.forceFinish(at: currentTimestamp())
        if engine.snapshot.status == .finished {
            statusMessage = "Sessione terminata."
        } else {
            statusMessage = "Terminazione non disponibile in questo stato."
        }
    }

    func resetRace() {
        engine.resetSession()
        processQueue.async { [weak self] in
            self?.processor.resetTracker()
        }
        announcedLapIDs.removeAll()
        announcer.clear()
        lastLapTotal = 0
        lastCountdownLights = 0
        lastStatus = .idle
        countdownLights = 0
        statusMessage = "Sessione azzerata — pronta a riavviare."
    }

    func setTechnology(_ technology: RecognitionTechnology) {
        config.recognitionTechnology = technology
        engine.setRecognitionTechnology(technology)
        saveRaceConfig()
        statusMessage = "Rilevamento: \(technology.displayName)."
    }

    // MARK: - Background & Car Calibration

    func captureBackground() {
        guard !isCapturingBackground else { return }
        guard hasBackgroundReference || feedSource == .camera || !cameraFailed else {
            statusMessage = "Nessun video attivo per catturare lo sfondo."
            return
        }
        isCapturingBackground = true
        statusMessage = "Cattura sfondo in corso… \(0)/\(backgroundCaptureFrameCount)"
        let sourceID = feedSource == .simulator ? "simulator" : selectedCameraID
        processQueue.async { [weak self] in
            guard let self else { return }
            self.backgroundCaptureFrames.removeAll()
            self.backgroundCaptureActive = true
            self.backgroundCaptureLastTimestamp = -999.0
            self.backgroundCaptureSourceID = sourceID
        }
    }

    func clearBackground() {
        processQueue.async { [weak self] in
            guard let self else { return }
            self.backgroundCaptureActive = false
            self.backgroundCaptureFrames.removeAll()
            self.processor.setBackgroundFrame(nil)
            self.store.clearBackground()
            DispatchQueue.main.async {
                self.hasBackgroundReference = false
                self.isCapturingBackground = false
                self.backgroundThumbnail = nil
                self.backgroundSuppressedPercent = nil
                self.calibration.useBackgroundSubtraction = false
                self.saveCalibration()
                self.statusMessage = "Sfondo rimosso: il tracciato non viene più escluso."
            }
        }
    }

    func resetCalibrationDefaults() {
        calibration = CalibrationConfig()
        saveCalibration()
        statusMessage = "Calibrazione ripristinata ai valori predefiniti."
    }

    func rebuildSimulator() {
        let built = TrackSimulator(cars: roster)
        simulatorLock.lock()
        simulator = built
        simulatorLock.unlock()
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

    /// Drives the live "matched pixels" highlight in the calibration preview.
    func setCalibrationHighlight(carNumber: Int?) {
        calibrationHighlightCarNumber = carNumber
        showCalibrationPreview = carNumber != nil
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

    /// Samples a dragged calibration rectangle (or click patch) on the processing queue and
    /// merges colour statistics + visual snapshots into the car profile.
    func sampleCarRegion(normalizedRect: CGRect, carIndex: Int, appendMLOnly: Bool = false) {
        guard roster.indices.contains(carIndex) else { return }
        processQueue.async { [weak self] in
            guard let self else { return }
            guard let cgImage = self.latestSampleCGImage else {
                DispatchQueue.main.async { self.statusMessage = "Nessun fotogramma disponibile: avvia prima il video." }
                return
            }
            let frame = PixelFrame(cgImage: cgImage)
            guard let result = ColorDetector.sampleCalibration(from: frame, normalizedRect: normalizedRect) else {
                DispatchQueue.main.async { self.statusMessage = "Nessun campione valido in quest'area." }
                return
            }
            let isWholeCarBox = normalizedRect.width >= 0.030 && normalizedRect.height >= 0.022
            var fingerprintSamples: [Data] = []
            if isWholeCarBox {
                fingerprintSamples = VisualCarMatcher.extractFeaturePrintVariants(from: frame, normalizedRect: normalizedRect)
            } else if let fp = result.sample.featurePrintData {
                fingerprintSamples = [fp]
            }
            DispatchQueue.main.async {
                self.applyCarSample(
                    carIndex: carIndex,
                    result: result,
                    fingerprintSamples: fingerprintSamples,
                    appendMLOnly: appendMLOnly
                )
            }
        }
    }

    private func applyCarSample(
        carIndex: Int,
        result: CarCalibrationSample,
        fingerprintSamples: [Data],
        appendMLOnly: Bool
    ) {
        guard roster.indices.contains(carIndex) else { return }
        var merged = roster[carIndex].colorProfile ?? CarColorProfile()
        if merged.isEmpty {
            merged = result.profile
        } else {
            merged.merge(result.profile)
        }
        if !appendMLOnly {
            roster[carIndex].colorProfile = merged
            if let primary = merged.primaryColor {
                roster[carIndex].calibratedColor = primary
            } else {
                roster[carIndex].calibratedColor = result.sample.primaryColor
            }
            if let secondary = merged.secondaryColor {
                roster[carIndex].secondaryColor = secondary
            } else if roster[carIndex].secondaryColor == nil {
                roster[carIndex].secondaryColor = result.sample.secondaryColor
            }
        }
        var visual = roster[carIndex].appearanceSamplesData
        if !fingerprintSamples.isEmpty {
            visual.append(contentsOf: fingerprintSamples)
        } else if let fp = result.sample.featurePrintData {
            visual.append(fp)
        }
        if visual.count > 5 {
            visual.removeFirst(visual.count - 5)
        }
        roster[carIndex].appearanceSamplesData = visual
        saveRoster()
        let twoTone = roster[carIndex].secondaryColor != nil ? " + 2° colore" : ""
        statusMessage = "Auto #\(roster[carIndex].carNumber) campionata\(twoTone): \(merged.primarySamples.count) campioni colore, \(visual.count) snapshot visivi."
    }

    /// Learns an object that must NOT be treated as a car (orange cone, sign, flag...).
    func addNegativeSample(normalizedRect: CGRect) {
        processQueue.async { [weak self] in
            guard let self else { return }
            guard let cgImage = self.latestSampleCGImage else {
                DispatchQueue.main.async { self.statusMessage = "Nessun fotogramma disponibile per il campione negativo." }
                return
            }
            let frame = PixelFrame(cgImage: cgImage)
            guard let result = ColorDetector.sampleCalibration(from: frame, normalizedRect: normalizedRect) else {
                DispatchQueue.main.async { self.statusMessage = "Nessun colore valido da escludere in quest'area." }
                return
            }
            let color = result.sample.primaryColor
            DispatchQueue.main.async {
                self.negativeSampleArmed = false
                self.eyedropperArmed = false
                let duplicate = self.calibration.excludedColors.contains { existing in
                    existing.hueDistance(to: color) < 10
                        && abs(existing.saturation - color.saturation) < 0.22
                        && abs(existing.value - color.value) < 0.22
                }
                if !duplicate {
                    if self.calibration.excludedColors.count >= 8 {
                        self.calibration.excludedColors.removeFirst()
                    }
                    self.calibration.excludedColors.append(color)
                }
                self.saveCalibration()
                self.statusMessage = duplicate
                    ? "Questo colore era già escluso."
                    : "Oggetto escluso: non verrà più confuso con un'auto (\(self.calibration.excludedColors.count)/8)."
            }
        }
    }

    func clearExcludedColors() {
        calibration.excludedColors.removeAll()
        saveCalibration()
        statusMessage = "Colori esclusi dimenticati."
    }

    func clearSecondaryColor(carIndex: Int) {
        guard roster.indices.contains(carIndex) else { return }
        roster[carIndex].secondaryColor = nil
        roster[carIndex].colorProfile?.secondarySamples.removeAll()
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
        // A manual pick supersedes the old multi-sample statistics.
        roster[carIndex].colorProfile = nil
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
        roster[carIndex].colorProfile?.secondarySamples.removeAll()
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
