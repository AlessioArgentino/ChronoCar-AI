// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics

public struct CarDetection: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let carId: UUID
    public let carNumber: Int
    public let center: NormalizedPoint
    public let boundingBox: CGRect
    public let confidence: Double
    public let technology: RecognitionTechnology
    public let decodedPayload: String?

    public init(
        id: UUID = UUID(),
        carId: UUID,
        carNumber: Int,
        center: NormalizedPoint,
        boundingBox: CGRect,
        confidence: Double,
        technology: RecognitionTechnology,
        decodedPayload: String? = nil
    ) {
        self.id = id
        self.carId = carId
        self.carNumber = carNumber
        self.center = center
        self.boundingBox = boundingBox
        self.confidence = confidence
        self.technology = technology
        self.decodedPayload = decodedPayload
    }
}

public struct FrameAnalysisResult: Sendable {
    public let timestamp: Double
    public let technology: RecognitionTechnology
    public let detections: [CarDetection]
    public let processingDurationMs: Double
    public let debugMaskImage: CGImage?

    public init(
        timestamp: Double,
        technology: RecognitionTechnology,
        detections: [CarDetection],
        processingDurationMs: Double,
        debugMaskImage: CGImage? = nil
    ) {
        self.timestamp = timestamp
        self.technology = technology
        self.detections = detections
        self.processingDurationMs = processingDurationMs
        self.debugMaskImage = debugMaskImage
    }
}
