// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Suppresses detections that stay parked at the same spot for too long.
/// Static traffic cones/decorations are detected every frame at nearly the same
/// coordinate; real cars traverse the finish corridor and keep moving.
struct StaticObjectSuppressor: Sendable {
    private struct State: Sendable {
        var anchor: NormalizedPoint
        var anchorTime: Double
        var lastSeen: Double
    }

    private var states: [UUID: State] = [:]
    /// Normalized displacement above which an object is considered moving
    /// (~40 px at 1080p, ~13 px at 360p). Kept a bit larger than typical centroid
    /// jitter so a flickering static object cannot reset its own hold timer.
    private let movementThreshold: Double = 0.04
    /// Keep the motion history across short drop-outs: a static object that
    /// flickers in and out must stay suppressed instead of getting a fresh pass.
    private let maxHistoryGap: Double = 3.0

    mutating func reset() {
        states.removeAll()
    }

    mutating func filter(
        detections: [CarDetection],
        timestamp: Double,
        holdSeconds: Double
    ) -> [CarDetection] {
        let hold = max(0.25, holdSeconds)
        var kept: [CarDetection] = []
        kept.reserveCapacity(detections.count)
        var seen = Set<UUID>()

        for det in detections {
            seen.insert(det.carId)
            if var state = states[det.carId],
               timestamp >= state.lastSeen,
               timestamp - state.lastSeen <= maxHistoryGap {
                let moved = hypot(
                    det.center.x - state.anchor.x,
                    det.center.y - state.anchor.y
                )
                if moved > movementThreshold {
                    state.anchor = det.center
                    state.anchorTime = timestamp
                }
                state.lastSeen = timestamp
                let isStatic = (timestamp - state.anchorTime) >= hold
                states[det.carId] = state
                if !isStatic {
                    kept.append(det)
                }
            } else {
                states[det.carId] = State(
                    anchor: det.center,
                    anchorTime: timestamp,
                    lastSeen: timestamp
                )
                kept.append(det)
            }
        }

        // Prune stale entries so the dictionary never grows unbounded.
        for (id, state) in states where !seen.contains(id) && timestamp - state.lastSeen > 4.0 {
            states.removeValue(forKey: id)
        }
        return kept
    }
}
