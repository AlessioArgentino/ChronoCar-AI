// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import CoreVideo
import Foundation

enum CameraKind: String, Sendable {
    case continuity
    case external
    case builtIn

    var badgeText: String {
        switch self {
        case .continuity: return "iPhone"
        case .external: return "Esterna"
        case .builtIn: return "Mac"
        }
    }

    var systemImage: String {
        switch self {
        case .continuity: return "iphone.rear.camera"
        case .external: return "web.camera"
        case .builtIn: return "laptopcomputer"
        }
    }
}

struct CameraDeviceDescriptor: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: CameraKind

    var displayLabel: String {
        "\(name) (\(kind.badgeText))"
    }
}

/// AVCaptureSession wrapper supporting Mac built-in cameras, external USB webcams,
/// and native macOS Continuity Camera (iPhone), with live hot-plug discovery.
final class CameraManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum StartFailure {
        case permissionDenied
        case noCamera
        case configuration
    }

    var onFrame: ((CVPixelBuffer) -> Void)?
    var onDevicesChanged: (([CameraDeviceDescriptor]) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "chronocar.camera.session")
    private var videoOutput: AVCaptureVideoDataOutput?
    private var currentDeviceID: String?
    private var observers: [NSObjectProtocol] = []
    private(set) var lastFailure: StartFailure?

    private static let discoveryDeviceTypes: [AVCaptureDevice.DeviceType] = [
        .continuityCamera,
        .external,
        .builtInWideAngleCamera
    ]

    override init() {
        super.init()
        let center = NotificationCenter.default
        let conn = center.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.notifyDevicesChanged()
        }
        let disconn = center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.notifyDevicesChanged()
        }
        observers = [conn, disconn]
    }

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    static func availableDevices() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: discoveryDeviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices
    }

    static func availableDescriptors() -> [CameraDeviceDescriptor] {
        availableDevices().map { device in
            let kind: CameraKind
            if device.deviceType == .continuityCamera ||
                device.localizedName.localizedCaseInsensitiveContains("iPhone") ||
                device.localizedName.localizedCaseInsensitiveContains("iPad") {
                kind = .continuity
            } else if device.deviceType == .external {
                kind = .external
            } else {
                kind = .builtIn
            }
            return CameraDeviceDescriptor(
                id: device.uniqueID,
                name: device.localizedName,
                kind: kind
            )
        }
    }

    static func isCameraAvailable() -> Bool {
        !availableDevices().isEmpty
    }

    var isRunning: Bool { session.isRunning }

    private func notifyDevicesChanged() {
        onDevicesChanged?(Self.availableDescriptors())
    }

    /// Requests permission and starts the session with `preferredDeviceID` (or best available).
    func start(preferredDeviceID: String? = nil, completion: @escaping (Bool, String?) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async { self.lastFailure = .permissionDenied }
                completion(false, nil)
                return
            }
            self.sessionQueue.async {
                let (failure, activeID) = self.configure(deviceID: preferredDeviceID)
                self.lastFailure = failure
                if failure == nil && !self.session.isRunning {
                    self.session.startRunning()
                }
                completion(failure == nil && self.session.isRunning, activeID)
            }
        }
    }

    /// Switches the active capture device without tearing down the session.
    func selectDevice(id: String, completion: @escaping (Bool, String?) -> Void) {
        sessionQueue.async {
            let (failure, activeID) = self.configure(deviceID: id)
            self.lastFailure = failure
            if failure == nil && !self.session.isRunning {
                self.session.startRunning()
            }
            completion(failure == nil && self.session.isRunning, activeID)
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configure(deviceID: String?) -> (StartFailure?, String?) {
        guard let device = Self.pickDevice(preferredID: deviceID) else {
            return (.noCamera, nil)
        }
        if currentDeviceID == device.uniqueID && videoOutput != nil {
            return (nil, device.uniqueID)
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        for existingInput in session.inputs {
            session.removeInput(existingInput)
        }

        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            return (.configuration, nil)
        }
        session.addInput(input)

        if videoOutput == nil {
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            output.setSampleBufferDelegate(self, queue: sessionQueue)
            guard session.canAddOutput(output) else {
                return (.configuration, nil)
            }
            session.addOutput(output)
            videoOutput = output
        }

        currentDeviceID = device.uniqueID
        return (nil, device.uniqueID)
    }

    private static func pickDevice(preferredID: String?) -> AVCaptureDevice? {
        let devices = availableDevices()
        if let preferredID, let match = devices.first(where: { $0.uniqueID == preferredID }) {
            return match
        }
        // Prefer Continuity Camera (iPhone) or External webcam over built-in Mac webcam if connected
        if let continuity = devices.first(where: {
            $0.deviceType == .continuityCamera ||
            $0.localizedName.localizedCaseInsensitiveContains("iPhone")
        }) {
            return continuity
        }
        if let external = devices.first(where: { $0.deviceType == .external }) {
            return external
        }
        return devices.first ?? AVCaptureDevice.default(for: .video)
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(buffer)
    }
}
