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
    public let colorConfidence: Double?
    public let visualConfidence: Double?

    public init(
        id: UUID = UUID(),
        carId: UUID,
        carNumber: Int,
        center: NormalizedPoint,
        boundingBox: CGRect,
        confidence: Double,
        technology: RecognitionTechnology,
        decodedPayload: String? = nil,
        colorConfidence: Double? = nil,
        visualConfidence: Double? = nil
    ) {
        self.id = id
        self.carId = carId
        self.carNumber = carNumber
        self.center = center
        self.boundingBox = boundingBox
        self.confidence = confidence
        self.technology = technology
        self.decodedPayload = decodedPayload
        self.colorConfidence = colorConfidence
        self.visualConfidence = visualConfidence
    }
}

public struct FrameAnalysisResult: Sendable {
    public let timestamp: Double
    public let technology: RecognitionTechnology
    public let detections: [CarDetection]
    public let processingDurationMs: Double
    public let debugMaskImage: CGImage?
    /// Fraction of corridor pixels explained by the captured track background (nil when no background is active).
    public let backgroundSuppressedRatio: Double?

    public init(
        timestamp: Double,
        technology: RecognitionTechnology,
        detections: [CarDetection],
        processingDurationMs: Double,
        debugMaskImage: CGImage? = nil,
        backgroundSuppressedRatio: Double? = nil
    ) {
        self.timestamp = timestamp
        self.technology = technology
        self.detections = detections
        self.processingDurationMs = processingDurationMs
        self.debugMaskImage = debugMaskImage
        self.backgroundSuppressedRatio = backgroundSuppressedRatio
    }
}
