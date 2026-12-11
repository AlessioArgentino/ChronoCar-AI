// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import CoreVideo
import Foundation

/// AVCaptureSession wrapper delivering BGRA CVPixelBuffers to the processing pipeline.
/// When no camera exists or permission is denied, the app falls back to TrackSimulator.
final class CameraManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Called on the session queue for every video frame.
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "chronocar.camera.session")
    private var isConfigured = false

    static func isCameraAvailable() -> Bool {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideCamera, .builtInExternalCamera],
            mediaType: .video,
            position: .unspecified
        )
        return !discovery.devices.isEmpty
    }

    var isRunning: Bool { session.isRunning }

    /// Requests permission and starts the session. Completion runs on the caller's thread.
    func start(completion: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                completion(false)
                return
            }
            self.sessionQueue.async {
                self.configureIfNeeded()
                if !self.session.isRunning { self.session.startRunning() }
                completion(self.session.isRunning)
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureIfNeeded() {
        guard !isConfigured else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        let device = AVCaptureDevice.default(.builtInWideCamera, for: .video, position: .unspecified)
        if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: sessionQueue)
        if session.canAddOutput(output) { session.addOutput(output) }

        isConfigured = !session.inputs.isEmpty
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