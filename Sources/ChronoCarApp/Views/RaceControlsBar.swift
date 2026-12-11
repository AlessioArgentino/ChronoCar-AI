// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Mode / technology pickers, F1 start lights and session transport buttons.
struct RaceControlsBar: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Picker("Mode", selection: $viewModel.config.mode) {
                    ForEach(RaceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .frame(width: 200)
                .onChange(of: viewModel.config.mode) { _, _ in viewModel.saveRaceConfig() }

                Picker("Recognition", selection: Binding(
                    get: { viewModel.config.recognitionTechnology },
                    set: { viewModel.setTechnology($0) }
                )) {
                    ForEach(RecognitionTechnology.allCases) { tech in
                        Text(tech.displayName).tag(tech)
                    }
                }
                .frame(width: 220)

                Spacer()

                CountdownLights(lit: viewModel.countdownLights)

                Spacer()

                Button("Start") { viewModel.startRace() }
                    .keyboardShortcut("s", modifiers: .command)
                Button("Pause") { viewModel.pauseRace() }
                    .disabled(viewModel.snapshot.status != .running)
                Button("Resume") { viewModel.resumeRace() }
                    .disabled(viewModel.snapshot.status != .paused)
                Button("Finish") { viewModel.finishRace() }
                Button("Reset") { viewModel.resetRace() }
            }

            HStack(spacing: 12) {
                if viewModel.config.mode == .officialRace {
                    Stepper("Target laps: \(viewModel.config.targetLaps)", value: $viewModel.config.targetLaps, in: 1...100)
                        .onChange(of: viewModel.config.targetLaps) { _, _ in viewModel.saveRaceConfig() }
                }
                Stepper("Session (s): \(Int(viewModel.config.sessionDurationSeconds))",
                        value: $viewModel.config.sessionDurationSeconds, in: 10...3600, step: 10)
                    .onChange(of: viewModel.config.sessionDurationSeconds) { _, _ in viewModel.saveRaceConfig() }
                Toggle("Audio cues", isOn: $viewModel.config.audioCuesEnabled)
                    .onChange(of: viewModel.config.audioCuesEnabled) { _, _ in viewModel.saveRaceConfig() }
                Spacer()
                Button("Export CSV") { viewModel.exportCSV() }
                Button("Export JSON") { viewModel.exportJSON() }
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct CountdownLights: View {
    let lit: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { index in
                Circle()
                    .fill(index <= lit ? Color.red : Color.gray.opacity(0.3))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 1))
            }
        }
    }
}