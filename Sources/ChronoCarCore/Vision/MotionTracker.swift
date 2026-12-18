// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Short-term frame history that supplies the baseline used by the motion-gated
/// colour detector.
///
/// Motion-based detection differs each frame against a recent baseline: pixels
/// that changed are *moving*, pixels that stayed put are static/background.
/// Static objects (traffic cones, parked cars, painted track patches) produce no
/// frame-to-frame change, so they never enter the motion mask, while moving cars
/// do. The colour matcher then only accepts a car on pixels that are both
/// colour-matched *and* moving (unless the car is user-calibrated, which keeps a
/// stationary fallback path).
///
/// During the cold-start window (fewer frames than the baseline) the tracker
/// returns `nil`; callers then skip motion gating so the first frames are not
/// blacked out before a baseline exists.
struct MotionTracker: Sendable {
    /// Frames back used as the motion baseline. A longer baseline makes slow
    /// motion detectable but widens the swept region.
    private let baselineFrames: Int
    private var history: [PixelFrame] = []

    init(baselineFrames: Int = 3) {
        self.baselineFrames = max(1, baselineFrames)
    }

    mutating func reset() {
        history.removeAll()
    }

    /// Records `frame` and returns the baseline frame to difference against.
    /// `nil` means "no baseline yet" (cold start) — the caller disables motion
    /// gating for that frame.
    mutating func reference(for frame: PixelFrame) -> PixelFrame? {
        history.append(frame)
        let keep = baselineFrames + 1
        if history.count > keep {
            history.removeFirst(history.count - keep)
        }
        guard history.count >= baselineFrames + 1 else { return nil }
        let ref = history[0]
        guard ref.width == frame.width, ref.height == frame.height,
              ref.width > 0, ref.height > 0 else { return nil }
        return ref
    }
}