# Contributing to ChronoCar

Thanks for your interest in improving ChronoCar.

## Ground rules

- By submitting a contribution you agree to license it under the
  **Apache License 2.0**, the same license that governs this project
  (see [LICENSE](LICENSE) and [NOTICE](NOTICE)).
- All contributions must be your own original work, or work you have the
  right to submit under a compatible license.
- Do not commit build artifacts (`.build/`, `dist/`), credentials, keys or
  any personal data — the `.gitignore` already excludes them; keep it that way.

## Development workflow

1. Fork and create a feature branch from `main`.
2. Follow **TDD** where practical: write/adjust the test first, then the code.
3. Keep `ChronoCarCore` free of UI dependencies — the core must stay
   unit-testable without a camera or a window server.
4. Run the suite before opening a pull request:

   ```bash
   ./Scripts/run_tests.sh
   ```

   > Note: a bare `swift test` fails on Command Line Tools-only setups
   > (`no such module 'Testing'`); the script passes the required framework paths.

## Style

- Swift 6 toolchain, `swiftLanguageMode(.v5)` (see `Package.swift`).
- Public API in `ChronoCarCore` needs a doc comment and at least one test.
- Commit messages follow Conventional Commits (`feat:`, `fix:`, `chore:`, `docs:`…).
- Every source file carries the SPDX header:

  ```swift
  // Copyright 2026 Alessio Argentino
  // SPDX-License-Identifier: Apache-2.0
  ```

## Reporting issues

Include: macOS version, camera model (or "simulator"), recognition mode
(`color` / `microQR`), steps to reproduce, and whether the failure relates to
finish-line jitter, hue wrap-around, tiny QR decoding, mid-session mode
switching, or a missing camera (the five known risk areas in the plan).
