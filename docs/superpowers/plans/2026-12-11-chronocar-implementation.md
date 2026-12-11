# ChronoCar Implementation Plan

> **For agentic workers:** Implementing sequentially via TDD (Red-Green-Refactor).

**Goal:** Build ChronoCar, a complete native macOS 1:43 RC car lap-timing & race-management application with dual recognition (Color + Micro QR), live finish-line & real-car color calibration, Micro QR sticker generation/download (PNG/SVG/A4 PDF), built-in 1:43 track simulator, full automated tests/simulations, and a distributable `ChronoCar.dmg`.

**Architecture:** `ChronoCarCore` library (models, race timing engine, line-crossing geometry, ISO 18004 Micro QR encoder, Vision/Color detectors, QR exporter, 1:43 track simulator, persistence) + `ChronoCarApp` SwiftUI macOS executable (`AVCaptureSession` camera capture, live calibration UI, leaderboard, QR studio, audio cues), tested with Swift Testing (`import Testing`) and packaged into `ChronoCar.app` + `dist/ChronoCar.dmg`.

**Tech Stack:** Swift 6.3, SwiftUI, AppKit, AVFoundation, Vision, CoreImage, CoreGraphics, PDFKit, Swift Testing (`Testing.framework`), `hdiutil`, `codesign`.

**Spec:** [2026-12-11-chronocar-design.md](../specs/2026-12-11-chronocar-design.md)

## Global Constraints
- macOS 14.0+ native app (built with SwiftPM + CommandLineTools on macOS 26 arm64).
- Supports up to 8 cars simultaneously (`CarProfile`, slots 1–8).
- Dual recognition technologies (`color` and `microQR`) hot-switchable anytime without losing roster or calibration.
- Micro QR codes specifically sized and tuned for 1:43 scale RC roofs (ISO 18004 Micro QR M2 13×13 + Compact QR v1 21×21) and directly downloadable (PNG, SVG, A4 PDF sticker sheet).
- Interactive finish-line calibration (endpoints, corridor width, crossing direction, cooldown) + live real-car HSV color eyedropper calibration.
- Modes: Free Practice (`freePractice`), Qualifying (`qualifying`), Official Race (`officialRace` — lap-count or timed, with countdown lights).
- Final deliverable includes passing unit/integration/simulation tests AND a verified `dist/ChronoCar.dmg`.

## Review Focus
1. **Reversed crossing / jitter near finish line:** Car stops on or reverses over the finish line -> must NOT double-count laps (`LineCrossingTracker` directional sign transition + cooldown).
2. **Circular Red Hue wrap-around (`355°` vs `5°`):** Red 1:43 cars cross `0°/360°` Hue boundary -> `ColorDetector` must compute circular hue distance cleanly.
3. **Tiny 1:43 Micro QR motion/resolution:** A 15 mm Micro QR at 60–100 cm camera height can be only ~20–30 px wide -> `QRDetector` must crop the finish-line ROI, upscale 3× with sharpening, and decode both `.microQR` and `.qr`.
4. **Hot-switching recognition mode mid-session:** Switching `color` <-> `microQR` during a race/practice must preserve active session timing state cleanly without resetting laps or crashing.
5. **No camera connected / camera permission denied:** App must gracefully fall back to / offer the built-in 1:43 Track Simulator without crashing or blocking calibration & QR Studio.

---

### Task 1: Package Scaffold & Core Domain Models (`ChronoCarCore`)
- **Files:** `Package.swift`, `Sources/ChronoCarCore/Models/CarProfile.swift`, `RaceConfig.swift`, `CalibrationConfig.swift`, `RaceState.swift`, `DetectionEvent.swift`
- **Tests:** `Tests/ChronoCarCoreTests/ModelsTests.swift`
- Verify Codable round-trip, up to 8 cars default roster, HSV color representation & circular hue distance, line geometry math.

### Task 2: Line-Crossing Geometry & Race Timing Engine
- **Files:** `Sources/ChronoCarCore/Timing/LineCrossingTracker.swift`, `Sources/ChronoCarCore/Timing/RaceEngine.swift`
- **Tests:** `Tests/ChronoCarCoreTests/LineCrossingTrackerTests.swift`, `Tests/ChronoCarCoreTests/RaceEngineTests.swift`
- Cover directional crossing, bidirectional crossing, single-frame fast pass inside trigger strip, cooldown debounce, Free Practice, Qualifying (best lap ranking), Official Race (lap-limit & time-limit, countdown, finish detection, CSV/JSON export).

### Task 3: ISO 18004 Micro QR Encoder + Compact QR + Exporters (PNG, SVG, A4 PDF)
- **Files:** `Sources/ChronoCarCore/Vision/MicroQREncoder.swift`, `Sources/ChronoCarCore/Vision/QRCodeExporter.swift`
- **Tests:** `Tests/ChronoCarCoreTests/MicroQREncoderTests.swift`
- Encode Micro QR M2 (13×13) and M3 (15×15) with GF(256) Reed-Solomon ECC + mask selection + format info + quiet zone.
- Verify **real Apple Vision decoding** (`VNDetectBarcodesRequest` with `.microQR`) decodes every generated car code (`"1"`..`"8"`, `"CC1"`..`"CC8"`) across rotations (`0°`, `90°`, `180°`, `270°`) and small pixel sizes!
- Verify PNG, SVG, and millimeter-exact A4 PDF export output valid non-empty data.

### Task 4: Color Detector, QR Detector & Unified FrameProcessor
- **Files:** `Sources/ChronoCarCore/Vision/ColorDetector.swift`, `Sources/ChronoCarCore/Vision/QRDetector.swift`, `Sources/ChronoCarCore/Vision/FrameProcessor.swift`
- **Tests:** `Tests/ChronoCarCoreTests/ColorDetectorTests.swift`, `Tests/ChronoCarCoreTests/QRDetectorTests.swift`
- HSV sampling/eyedropper calibration (median HSV from pixel region), ROI color clustering & blob centroid extraction, circular red hue wrap-around, mask image generation, Vision `.microQR`/`.qr` ROI upscaled detector, hot-switch between `.color` and `.microQR`.

### Task 5: 1:43 Track Simulator & End-to-End Race Simulation Tests
- **Files:** `Sources/ChronoCarCore/Simulation/TrackSimulator.swift`, `Sources/ChronoCarCore/Persistence/ProfileStore.swift`
- **Tests:** `Tests/ChronoCarCoreTests/EndToEndSimulationTests.swift`
- Synthetic 1:43 oval/circuit track renderer generating real `CGImage` / `CVPixelBuffer` frames with up to 8 moving RC cars (distinct colors + Micro QR roof stickers, rotation along track tangent, realistic lighting variation).
- Full end-to-end simulation tests running 60fps frames through `FrameProcessor` -> `LineCrossingTracker` -> `RaceEngine` in **both** Color mode and Micro QR mode, asserting exact lap counts & lap ordering!

### Task 6: macOS SwiftUI Application (`ChronoCarApp`), Camera & Audio
- **Files:** `Sources/ChronoCarApp/ChronoCarApp.swift`, `Camera/CameraManager.swift`, `Camera/SoundManager.swift`, `ViewModels/RaceViewModel.swift`, `Views/*.swift`
- Complete native macOS UI: Live Race dashboard (camera/simulator feed + interactive finish line & detection overlays + F1 start lights + live leaderboard + lap log), Calibration Studio (interactive line drag handles, corridor width, direction, cooldown, live color eyedropper & mask overlay), Cars & Micro-QR Studio (up to 8 cars, QR style & mm size config, individual PNG/SVG download, printable A4 PDF sticker sheet download), Results & Telemetry export.

### Task 7: Build `.app` Bundle, App Icon, Codesign & `ChronoCar.dmg` Verification
- **Files:** `Scripts/generate_icon.swift`, `Scripts/build_app.sh`, `Scripts/build_dmg.sh`
- Generate crisp racing-themed `.icns`, build release binary, assemble `dist/ChronoCar.app`, ad-hoc sign, build `dist/ChronoCar.dmg`, mount DMG, verify `.app` launches cleanly, run full `swift test` suite after final edits.
