# ChronoCar

**Native macOS lap-timing & race-management for 1:43 scale RC cars.**

[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)
![Swift](https://img.shields.io/badge/Swift-6-orange.svg)
![Tests](https://img.shields.io/badge/tests-24%20passing-brightgreen.svg)

ChronoCar turns any overhead webcam into a race control system for 1:43 RC cars:
it recognizes up to **8 cars simultaneously**, times every lap to the millisecond at
the finish line, and manages free practice, qualifying and full races — with a
built-in 1:43 track simulator so everything works with **zero hardware**.

---

## Features

### Dual car recognition — hot-switchable at any time
| Technology | How it works |
|---|---|
| **Color** (`color`) | HSV matching with circular hue wrap-around (red cars crossing 0°/360°), live **eyedropper calibration** on the real car under track lighting, tolerance + min-pixel-area controls, live detection **mask overlay** |
| **Micro QR** (`microQR`) | True **ISO/IEC 18004 Micro QR M2** (13×13 modules, M3-L fallback) roof stickers, decoded with Apple **Vision** (`.microQR` + `.qr`) on a cropped, upscaled finish-line ROI — readable down to ~20 px tag size |

Switching between the two mid-session **preserves roster, calibration and timing state**.

### Race modes
- **Free Practice** — continuous timing, best/last/average lap, consistency %.
- **Qualifying** — timed session ranked by fastest lap.
- **Official Race** — lap-count or timed, F1-style 5-light countdown, live leaderboard with gaps, CSV/JSON export.

### Finish-line calibration
Interactive start/finish line (drag endpoints), adjustable detection corridor width,
crossing direction (forward / bidirectional) and per-car lap cooldown — with
directional sign-transition logic so a car **stopping or reversing on the line never
double-counts a lap**.

### Micro QR & Sticker Studio
Configure QR codes for up to 8 cars and export **PNG** (high-DPI), **SVG**, or a
ready-to-print **A4 PDF sticker sheet** with exact millimeter sizing (12–25 mm) and
cut guides.

### Built-in 1:43 Track Simulator *(in progress)*
Synthetic rendered frames with moving cars (body colors + roof stickers) fed through
the exact same CV pipeline — for calibration, testing and demos without a camera.

---

## Architecture

```
ChronoCar/
├── Package.swift                     # SwiftPM only — no Xcode project required
├── Sources/
│   ├── ChronoCarCore/                # Pure domain + CV (fully unit-tested)
│   │   ├── Models/                   # CarProfile, RaceConfig, RaceState, CalibrationConfig, DetectionEvent
│   │   ├── Timing/                   # LineCrossingTracker (geometry), RaceEngine (session logic)
│   │   ├── Vision/                   # MicroQREncoder, QRCodeExporter, ColorDetector, QRDetector, FrameProcessor
│   │   ├── Simulation/               # 1:43 track simulator            (planned)
│   │   └── Persistence/              # JSON profile store              (planned)
│   └── ChronoCarApp/                 # SwiftUI app: camera, calibration UI, QR studio, leaderboard
├── Tests/ChronoCarCoreTests/         # Swift Testing suite (24 tests, 6 suites)
├── Scripts/                          # run_tests.sh (+ build/icon/dmg scripts planned)
└── docs/                             # Design spec, implementation plan, handoff
```

## Requirements

- macOS 14.0+ (Apple Silicon)
- Xcode **or** Command Line Tools (Swift 6 toolchain)
- Optional: any USB/built-in webcam for live racing (the simulator needs no camera)

## Build & test

```bash
# Run the full test suite (canonical entry point)
./Scripts/run_tests.sh

# Build
swift build
```

> ⚠️ **Always use `./Scripts/run_tests.sh`** instead of a bare `swift test`:
> the Swift Testing framework is not on the default Command Line Tools search
> path, and `run_tests.sh` injects the required `-F`/`-rpath` flags.

## Project status

| # | Task | Status |
|---|---|---|
| 1 | Core domain models | ✅ done |
| 2 | Line-crossing geometry & race timing engine | ✅ done |
| 3 | Micro QR / Compact QR encoder + PNG/SVG/A4 PDF exporters | ✅ done |
| 4 | Color detector, QR detector, unified frame processor | ✅ done |
| 5 | 1:43 track simulator + persistence + end-to-end simulation tests | ⏳ next |
| 6 | macOS SwiftUI app (camera, calibration studio, QR studio, audio) | ⏳ planned |
| 7 | `.app` bundle, icon, codesign, `ChronoCar.dmg` | ⏳ planned |

Design details live in [`docs/superpowers/specs/`](docs/superpowers/specs/2026-12-11-chronocar-design.md),
the step-by-step plan in [`docs/superpowers/plans/`](docs/superpowers/plans/2026-12-11-chronocar-implementation.md),
and the current development state in [`docs/HANDOFF.md`](docs/HANDOFF.md).

## License

Copyright **2026 Alessio Argentino**. This software is licensed under the
[Apache License 2.0](LICENSE) — see [NOTICE](NOTICE) for the attribution notice.

You may use, copy, modify and redistribute this software in compliance with the
License, provided that you retain the copyright notice and the license terms.
See the [LICENSE](LICENSE) file for the full, legally binding text.

```
SPDX-License-Identifier: Apache-2.0
```
