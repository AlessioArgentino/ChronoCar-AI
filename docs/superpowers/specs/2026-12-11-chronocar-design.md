# ChronoCar — macOS 1:43 RC Race Timing & Telemetry System

**Date:** 2026-12-11  
**Target Platform:** macOS 14+ (Apple Silicon / Universal native SwiftUI + AppKit + AVFoundation + Vision + CoreImage)  
**Distribution:** Standalone signed `.app` bundle packaged in `ChronoCar.dmg`

## 1. Purpose & Core Experience
ChronoCar is a native macOS lap-timing and race-management application built specifically for **1:43 scale RC car racing** (1–8 cars simultaneously) using an overhead webcam (or the built-in 1:43 physics/video track simulator for calibration, testing, and demoing without hardware).

The application prioritizes:
- **Zero-hardware friction:** Works with any standard USB/built-in macOS webcam, plus a built-in realistic **1:43 Track Simulator** feeding real rendered frames through the exact same computer-vision pipeline.
- **Dual-Technology Car Recognition (hot-switchable at any time):**
  1. **Color Recognition (`color`):** HSV + perceptual color distance matching tuned for 1:43 car body shells, featuring live eyedropper calibration on real cars under actual track lighting, adjustable tolerance, minimum pixel area, and visual detection mask overlay.
  2. **Micro QR Code Recognition (`microQR`):** True ISO/IEC 18004 **Micro QR (M2, 13×13 modules)** and **Compact Standard QR (Version 1, 21×21 modules)** generator + Apple `Vision` (`VNDetectBarcodesRequest` with `.microQR` & `.qr`) ROI-cropped upscaled detector tuned for tiny 12–22 mm roof stickers on fast-moving 1:43 cars.
- **Interactive Calibration Anytime:**
  - Drag-and-drop **Finish Line** placement (`startPoint`, `endPoint` normalized `0...1`), adjustable **Detection Corridor Width**, **Crossing Direction** (Forward / Bidirectional), and per-car **Lap Debounce / Cooldown**.
  - Live **Real-Car Color Eyedropper** right on the camera feed + live pixel mask preview + test-trigger indicator.
- **Built-in Micro QR & Sticker Studio:**
  - Preview and configure Micro QR / Compact QR codes for up to 8 cars.
  - Direct **Download / Export** as crisp high-DPI PNG, SVG, or a **ready-to-print A4 PDF sticker sheet** with exact millimeter sizing (12 mm, 15 mm, 18 mm, 20 mm, 25 mm) and cut guides.
- **Race Modes:**
  - **Prova Libera (Free Practice):** Continuous timing, best lap, last lap, average lap, consistency %, no fixed finish.
  - **Qualifica (Qualifying):** Timed session (e.g. 3–10 min) ranking cars by fastest single lap.
  - **Gara Effettiva (Official Race):** Lap-count race (e.g. 10–100 laps) or timed race with 5-light F1-style countdown + audio start tones, live leaderboard with gaps/intervals, lap telemetry history, finish banner, and CSV/JSON export.

## 2. Technical Architecture

### Module Structure (Swift Package Manager + macOS App Bundle)
```
ChronoCar/
├── Package.swift
├── Sources/
│   ├── ChronoCarCore/              # Pure domain, CV algorithms, MicroQR encoder, RaceEngine, Simulator
│   │   ├── Models/
│   │   │   ├── CarProfile.swift
│   │   │   ├── RaceConfig.swift
│   │   │   ├── RaceState.swift
│   │   │   ├── CalibrationConfig.swift
│   │   │   └── DetectionEvent.swift
│   │   ├── Timing/
│   │   │   ├── RaceEngine.swift
│   │   │   ├── LineCrossingTracker.swift
│   │   │   └── LapAudioCue.swift
│   │   ├── Vision/
│   │   │   ├── MicroQREncoder.swift      # ISO/IEC 18004 Micro QR (M1/M2/M3) + Compact QR
│   │   │   ├── QRCodeExporter.swift      # PNG, SVG, A4 mm-exact PDF sticker sheet
│   │   │   ├── ColorDetector.swift       # HSV + area + centroid ROI detector + mask generator
│   │   │   ├── QRDetector.swift          # Vision VNDetectBarcodesRequest (.microQR + .qr) on ROI
│   │   │   └── FrameProcessor.swift      # Unified pipeline switching Color <-> MicroQR seamlessly
│   │   ├── Simulation/
│   │   │   └── TrackSimulator.swift      # Renders realistic 1:43 cars (body colors + MicroQR stickers) into CVPixelBuffer/CGImage
│   │   └── Persistence/
│   │       └── ProfileStore.swift        # JSON persistence in Application Support
│   └── ChronoCarApp/               # SwiftUI macOS App + AVFoundation Camera + Audio
│       ├── ChronoCarApp.swift
│       ├── Camera/
│       │   ├── CameraManager.swift       # AVCaptureSession + device discovery + Simulator feed source
│       │   └── SoundManager.swift        # Native NSSound/AVAudioEngine race start lights & lap beeps
│       ├── ViewModels/
│       │   └── RaceViewModel.swift
│       └── Views/
│           ├── MainWindowView.swift      # Sidebar/Toolbar navigation: Live Race, Calibration, Cars & QR Studio, Telemetry/Results
│           ├── LiveCameraOverlayView.swift
│           ├── LeaderboardView.swift
│           ├── CalibrationView.swift
│           ├── QRStudioView.swift
│           └── RaceControlsBar.swift
├── Tests/
│   └── ChronoCarCoreTests/
│       ├── RaceEngineTests.swift
│       ├── LineCrossingTrackerTests.swift
│       ├── MicroQREncoderTests.swift
│       ├── ColorDetectorTests.swift
│       ├── QRDetectorTests.swift
│       └── EndToEndSimulationTests.swift
└── Scripts/
    ├── generate_icon.swift
    ├── build_app.sh
    └── build_dmg.sh
```

## 3. Key Engineering Decisions

### 3.1 Micro QR Encoding (ISO/IEC 18004)
- **Why custom encoder + Vision decoder:** `CoreImage` (`CIQRCodeGenerator`) only generates standard QR (min 21×21 modules), whereas Apple `Vision` (`VNDetectBarcodesRequest`) natively decodes **both** `.microQR` and `.qr`.
- By implementing ISO/IEC 18004 **Micro QR M2** (13×13 modules, Error Correction L/M, numeric & alphanumeric modes) in `MicroQREncoder`, a 15 mm sticker on a 1:43 car roof yields 0.88 mm per module (vs 0.52 mm on standard QR) — dramatically improving webcam readability at speed.
- We also support **Compact Standard QR (21×21)** via `CIQRCodeGenerator` for users who want to scan stickers with a phone camera too.
- `QRDetector` automatically extracts and rotates/upscales (2×–3× bicubic/lanczos + unsharp contrast boost) the finish-line ROI strip so small 1:43 tags are decoded in <12 ms per frame.

### 3.2 Color Recognition & Calibration
- Standard RGB Euclidean distance fails under indoor track lighting shadows. `ColorDetector` converts sampled pixels to **HSV** (handling circular Hue wrap-around around 0°/360°, plus S and V tolerances) inside the finish-line corridor.
- Connected-component / grid-cell clustering groups matching pixels into candidate car blobs, filters out noise below `minPixelCount` (scaled cleanly to resolution & corridor width), and computes each blob's **weighted centroid** and **confidence score**.
- Live **Eyedropper Calibration** lets the user click or drag a sample region on the live/paused video frame to extract the median HSV color of the actual 1:43 car on the track, with an instant live overlay showing which pixels match!

### 3.3 Line-Crossing Geometry
- `LineCrossingTracker` defines a directed finish-line segment $A \to B$ with normal vector $\hat{n}$ and corridor half-width $w$.
- For each detected car ID (from either Color or MicroQR):
  - Tracks signed perpendicular distance $d(t)$ to the line segment while within the corridor projection $[0, 1]$ along $AB$.
  - Fires a crossing when $d$ transitions across $0$ in the configured direction (or enters the central trigger band if crossing speed skipped an intermediate frame), subject to per-car `minLapInterval` cooldown (default 2.0 s, configurable 0.5–15.0 s).
- Switching between `color` and `microQR` **during or between sessions** keeps the finish-line calibration, car roster, and current session intact.

### 3.4 Packaging & Distribution
- Compiled via `swift build -c release` (universal/arm64 native macOS binary), assembled into `ChronoCar.app` with generated `.icns` app icon, `Info.plist` (`NSCameraUsageDescription`, bundle ID `com.chronocar.app`, minimum macOS 14.0), ad-hoc signed with `codesign --force --deep --sign -`, and packaged via `hdiutil` into `dist/ChronoCar.dmg` containing `ChronoCar.app` and an `/Applications` symlink for drag-and-drop install.
