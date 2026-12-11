# ChronoCar — Handoff Document (2026-12-11)

> **Purpose:** Align a new agent/session with the exact point where development stopped.
> **Read together with:** [Implementation Plan](superpowers/plans/2026-12-11-chronocar-implementation.md) and [Design Spec](superpowers/specs/2026-12-11-chronocar-design.md).

---

## 1. Project Summary

**ChronoCar** = native macOS 1:43 RC car lap-timing & race-management app.

- **Dual recognition**, hot-switchable mid-session: `color` (HSV + circular hue distance) and `microQR` (ISO 18004 Micro QR M2 13×13, M3-L fallback, + Compact QR 21×21), decoded with Apple Vision (`VNDetectBarcodesRequest`).
- **Modes:** Free Practice, Qualifying, Official Race (lap-count or timed, F1 5-light countdown).
- **Deliverables per plan:** passing test suite + `dist/ChronoCar.dmg`.
- **Architecture:** `ChronoCarCore` library (pure domain/CV, no UI) + `ChronoCarApp` SwiftUI executable, SwiftPM-only (no Xcode project), Swift 6 toolchain with `.swiftLanguageMode(.v5)`, macOS 14+ target.

**Canonical test command:** `./Scripts/run_tests.sh`
(plain `swift test` FAILS in this environment — see §4 Gotchas).

---

## 2. Repository State (verified)

```
git log:  6b70155 feat: add core domain models, line-crossing tracker, and race engine   ← ONLY commit
```

| Area | State |
|---|---|
| Staged (index) | **2412 deletions of `.build/**`** — cleanup of build artifacts accidentally committed in `6b70155`. NOT yet committed. |
| Untracked | `.gitignore` (`.build/`, `dist/`, `.DS_Store`, `*.xcuserdata`) — written but never `git add`-ed |
| Untracked | `Sources/ChronoCarCore/Vision/` (6 files, Task 3+4 code) |
| Untracked | `Tests/ChronoCarCoreTests/{MicroQREncoderTests,ColorDetectorTests,QRDetectorTests}.swift` |
| Committed | `Package.swift`, `Scripts/run_tests.sh`, Models (5), Timing (2), their3 test files, app stub, docs, all 3 tests files of Tasks 1–2 |

**⚠️ First housekeeping commit is pending:** commit the `.build` removal + `.gitignore` + Vision sources + 3 new test files (Tasks 3–4 are done but **uncommitted**). Nothing in Tasks 3–4 is lost — it is on disk and green.

---

## 3. Task Status vs. Implementation Plan

| Task | Description | Status | Evidence |
|---|---|---|---|
| **1** | Package scaffold & core domain models | ✅ **Done, committed** | `Models/*.swift` (5 files) + `ModelsTests.swift`, passing |
| **2** | Line-crossing geometry & race timing engine | ✅ **Done, committed** | `Timing/LineCrossingTracker.swift`, `Timing/RaceEngine.swift` + 2 test files, passing (directional crossing, cooldown, single-frame fast pass, FPT/Quali/Race, CSV export, hot-switch) |
| **3** | Micro QR encoder + Compact QR + exporters (PNG/SVG/A4 PDF) | ✅ **Done, UNCOMMITTED** | `Vision/MicroQREncoder.swift` (546 LOC: M2-L 13×13, M3-L 15×15 fallback, RS ECC GF(256), mask, format info), `Vision/QRCodeExporter.swift` (217 LOC). `MicroQREncoderTests` proves **real Vision decoding** of `"C1".."C8"` at 0/90/180/270° and 4 px modules, + PNG/SVG/A4-PDF validity |
| **4** | ColorDetector, QRDetector, unified FrameProcessor | ✅ **Done, UNCOMMITTED** | `Vision/{ColorDetector,QRDetector,FrameProcessor,PixelFrame}.swift`. Tests: eyedropper median HSV w/ red hue wrap, multi-car corridor detection + mask, 26 px Micro QR in ROI, FrameProcessor hot-switch color↔microQR |
| **5** | 1:43 Track Simulator + ProfileStore + E2E simulation tests | ❌ **Not started** | No `Sources/ChronoCarCore/Simulation/`, no `Persistence/`, no `Tests/.../EndToEndSimulationTests.swift` |
| **6** | macOS SwiftUI app (camera, calibration UI, QR Studio, leaderboard, audio) | ❌ **Not started** (stub only) | `Sources/ChronoCarApp/ChronoCarApp.swift` = `Text("ChronoCar Bootstrapping")`. No `Camera/`, `ViewModels/`, `Views/`, no `LapAudioCue.swift` |
| **7** | `.app` bundle, icon, codesign, `ChronoCar.dmg` | ❌ **Not started** | No `Scripts/generate_icon.swift`, `build_app.sh`, `build_dmg.sh`; no `dist/` directory |

**→ Interruption point: end of Task 4, before committing it. Next work item = housekeeping commit, then Task 5.**

### Pending commit (suggested split)
1. `chore: remove accidentally committed .build artifacts, add .gitignore`
2. `feat: Micro QR encoder, QR exporters, color/QR detectors, unified frame processor (Tasks 3–4)`

---

## 4. Verification Performed (2026-12-11)

```
$ ./Scripts/run_tests.sh
Test run with 24 tests in 6 suites passed after 0.293 seconds.
```

- ✅ 6 suites: Core Domain Models, Line Crossing Tracker, Race Timing Engine, Color Detector & Calibration, Micro QR & Compact QR Encoder, Micro-QR ROI Detector.
- ✅ Apple Vision really decodes every generated Micro QR (M2) and Compact QR.
- ✅ `swift build` compiles all targets including `ChronoCarApp`.
- ✅ No `TODO`/`FIXME`/`fatalError` markers in `Sources/`.

### Gotchas / known issues
1. **`swift test` alone fails** with `error: no such module 'Testing'` (Swift Testing framework not on the default CommandLineTools search path) and cascades into `Emitting module ChronoCarApp error: fatalError`. **Always use `./Scripts/run_tests.sh`** — it injects `-F/-rpath /Library/Developer/CommandLineTools/...` flags.
2. **`.build/` was committed once** (in `6b70155`) — the staged deletion fixes it; `.gitignore` must be committed too or it will regress.
3. **Payload naming divergence:** plan/spec mention `"1".."8"` / `"CC1".."CC8"`, implementation/tests use `"C1".."C8"` (`CarProfile.qrPayload`). Decide once (keep `C1..C8` or widen encoder tests) — encoder itself handles longer payloads via M3-L fallback.
4. `LapAudioCue.swift` appears in the design spec's file tree but not in the plan's Task 2 — fold audio cues into Task 6 (`SoundManager`) unless needed in Core.
5. Repo has **no remote** configured (local-only).

---

## 5. Review Focus (from plan — keep these invariants green)

1. **Reversed crossing / jitter at finish line** → no double-counting (directional sign transition + cooldown). *Covered by `LineCrossingTrackerTests`.*
2. **Red hue wrap-around (355° vs 5°)** → circular hue distance. *Covered by `ColorDetectorTests`.*
3. **Tiny 1:43 Micro QR (20–30 px)** → ROI crop + 2–3× upscale + decode `.microQR` & `.qr`. *Covered by `QRDetectorTests` (26 px case).*
4. **Hot-switch `color` ↔ `microQR` mid-session** → preserve roster/calibration/timing. *Covered in `RaceEngineTests` + `QRDetectorTests`.*
5. **No camera / permission denied** → graceful fallback to built-in Track Simulator (Task 5/6 — NOT yet implemented).

---

## 6. Next Steps (in order)

1. **Housekeeping commit** (§3 split) — restore a clean `git status`.
2. **Task 5:** `Sources/ChronoCarCore/Simulation/TrackSimulator.swift` (renders 1–8 cars, body colors + roof Micro QR, tangent rotation, lighting variation → `CGImage`/`CVPixelBuffer`), `Sources/ChronoCarCore/Persistence/ProfileStore.swift` (JSON in Application Support), `Tests/ChronoCarCoreTests/EndToEndSimulationTests.swift` — 60 fps frames through `FrameProcessor → LineCrossingTracker → RaceEngine` in **both** modes, asserting exact lap counts & ordering.
3. **Task 6:** SwiftUI app — `Camera/CameraManager.swift` (AVCaptureSession + simulator feed fallback), `Camera/SoundManager.swift`, `ViewModels/RaceViewModel.swift`, `Views/*` (Live dashboard, Calibration Studio with drag handles + eyedropper, Cars & Micro-QR Studio with PNG/SVG/A4 downloads, Results/Telemetry export). Include the no-camera fallback (Review Focus #5).
4. **Task 7:** `Scripts/generate_icon.swift`, `Scripts/build_app.sh` (Info.plist with `NSCameraUsageDescription`, bundle id `com.chronocar.app`, ad-hoc codesign), `Scripts/build_dmg.sh` (hdiutil + `/Applications` symlink) → verify `dist/ChronoCar.dmg`, then final full `./Scripts/run_tests.sh`.

---

## 7. Key File Map

```
Package.swift                          # ChronoCarCore (lib) + ChronoCarApp (exe) + tests, swiftLanguageMode v5
Scripts/run_tests.sh                   # ← canonical test entry point (required flags!)
Sources/ChronoCarCore/
  Models/{CarProfile,RaceConfig,RaceState,CalibrationConfig,DetectionEvent}.swift   ✅ committed
  Timing/{LineCrossingTracker,RaceEngine}.swift                                     ✅ committed
  Vision/{MicroQREncoder,QRCodeExporter,ColorDetector,QRDetector,FrameProcessor,PixelFrame}.swift  ⚠️ uncommitted
  Simulation/                          ❌ missing (Task 5)
  Persistence/                         ❌ missing (Task 5)
Sources/ChronoCarApp/ChronoCarApp.swift  # stub (Task 6 to replace)
Tests/ChronoCarCoreTests/
  {Models,LineCrossingTracker,RaceEngine}Tests.swift          ✅ committed
  {MicroQREncoder,ColorDetector,QRDetector}Tests.swift        ⚠️ uncommitted
  EndToEndSimulationTests.swift                               ❌ missing (Task 5)
docs/superpowers/{specs,plans}/2026-12-11-chronocar-*.md      # source of truth
dist/                                    ❌ missing (Task 7)
```

**Test command:** `./Scripts/run_tests.sh` → expected: `24 tests in 6 suites passed` (will grow with Tasks 5–7).
