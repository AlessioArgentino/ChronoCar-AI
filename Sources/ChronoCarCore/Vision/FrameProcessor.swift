import Foundation
import CoreGraphics

public struct ProcessedFrameOutput: Sendable {
    public let analysis: FrameAnalysisResult
    public let crossings: [CrossingEvent]
}

/// Per-frame vision pipeline: motion reference -> colour detection -> static
/// object suppression -> line-crossing tracking.
public struct FrameProcessor: Sendable {
    public private(set) var tracker = LineCrossingTracker()
    private var staticSuppressor = StaticObjectSuppressor()
    private var motionTracker = MotionTracker()

    public init() {}

    public mutating func resetTracker() {
        tracker.reset()
        staticSuppressor.reset()
        motionTracker.reset()
    }

    public mutating func process(
        cgImage: CGImage,
        timestamp: Double,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        technology: RecognitionTechnology,
        includeDebugMask: Bool = false
    ) -> ProcessedFrameOutput {
        process(
            frame: PixelFrame(cgImage: cgImage),
            timestamp: timestamp,
            cars: cars,
            calibration: calibration,
            technology: technology,
            includeDebugMask: includeDebugMask,
            highlightCarNumber: nil
        )
    }

    public mutating func process(
        frame: PixelFrame,
        timestamp: Double,
        cars: [CarProfile],
        calibration: CalibrationConfig,
        technology: RecognitionTechnology,
        includeDebugMask: Bool = false,
        highlightCarNumber: Int? = nil
    ) -> ProcessedFrameOutput {
        // Motion pipeline: every frame joins the short history; the oldest
        // buffered frame becomes the baseline the colour detector differences
        // against. During the cold-start window the reference is nil and the
        // detector runs ungated so the first frames still register.
        let motionReference = motionTracker.reference(for: frame)

        var analysis = ColorDetector.detect(
            in: frame,
            timestamp: timestamp,
            cars: cars,
            calibration: calibration,
            includeDebugMask: includeDebugMask,
            highlightCarNumber: highlightCarNumber,
            motionReference: motionReference
        )

        // Static objects (cones, signs, parked decor) are suppressed; cars with
        // a learned colour/visual profile are protected so their live reads
        // survive flicker.
        let calibratedCarIds = Set(
            cars.filter { car in
                car.isEnabled && ((car.colorProfile?.isEmpty == false) || car.hasVisualModel)
            }.map(\.id)
        )
        let filtered = staticSuppressor.filter(
            detections: analysis.detections,
            timestamp: timestamp,
            holdSeconds: calibration.staticObjectSeconds,
            protectedCarIds: calibratedCarIds
        )
        if filtered.count != analysis.detections.count {
            analysis = FrameAnalysisResult(
                timestamp: analysis.timestamp,
                technology: analysis.technology,
                detections: filtered,
                processingDurationMs: analysis.processingDurationMs,
                debugMaskImage: analysis.debugMaskImage,
                backgroundSuppressedRatio: analysis.backgroundSuppressedRatio
            )
        }

        let crossings = tracker.process(
            detections: analysis.detections,
            timestamp: timestamp,
            calibration: calibration
        )
        return ProcessedFrameOutput(analysis: analysis, crossings: crossings)
    }
}