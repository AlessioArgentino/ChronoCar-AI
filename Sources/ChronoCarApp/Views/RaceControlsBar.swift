// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Compact race bar: mode, active drivers (1-8), recognition tech, clock, F1 lights, and transport.
struct RaceControlsBar: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("Modalità", selection: $viewModel.config.mode) {
                    ForEach(RaceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
                .onChange(of: viewModel.config.mode) { _, _ in viewModel.saveRaceConfig() }

                Picker("Rilevamento", selection: Binding(
                    get: { viewModel.config.recognitionTechnology },
                    set: { viewModel.setTechnology($0) }
                )) {
                    ForEach(RecognitionTechnology.allCases) { tech in
                        Text(tech.displayName).tag(tech)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 195)

                Spacer()

                Text(formattedClock)
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(viewModel.snapshot.status == .running ? .green : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))

                CountdownLights(lit: viewModel.countdownLights, status: viewModel.snapshot.status)

                Spacer()

                HStack(spacing: 6) {
                    SessionStateBadge(status: viewModel.snapshot.status)

                    Button {
                        viewModel.startRace()
                    } label: {
                        Label(startLabel, systemImage: "play.fill")
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .help("Avvia o riavvia la sessione di timing")

                    Button {
                        if viewModel.snapshot.status == .paused {
                            viewModel.resumeRace()
                        } else {
                            viewModel.pauseRace()
                        }
                    } label: {
                        Label(pauseLabel, systemImage: pauseImage)
                    }
                    .disabled(!pauseEnabled)
                    .help(pauseHelp)

                    Button {
                        viewModel.finishRace()
                    } label: {
                        Label("Termina", systemImage: "stop.fill")
                    }
                    .disabled(!finishEnabled)
                    .help("Chiude la sessione e consolida i tempi registrati")

                    Button {
                        viewModel.resetRace()
                    } label: {
                        Label("Azzera", systemImage: "arrow.clockwise")
                    }
                    .help("Azzera tutti i tempi e riporta la sessione a PRONTO")
                }
            }

            HStack(spacing: 12) {
                // Active Drivers quick selector (1..8)
                HStack(spacing: 6) {
                    Text("Piloti:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(viewModel.roster.indices, id: \.self) { idx in
                        let car = viewModel.roster[idx]
                        Button {
                            viewModel.toggleCarEnabled(at: idx)
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(car.calibratedColor.swiftUIColor)
                                    .frame(width: 7, height: 7)
                                Text("#\(car.carNumber)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                car.isEnabled ? Color.white.opacity(0.16) : Color.white.opacity(0.03),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    car.isEnabled ? car.calibratedColor.swiftUIColor.opacity(0.8) : Color.white.opacity(0.1),
                                    lineWidth: 1
                                )
                            )
                            .opacity(car.isEnabled ? 1.0 : 0.45)
                        }
                        .buttonStyle(.plain)
                        .help("Attiva/disattiva #\(car.carNumber) \(car.driverName)")
                    }
                }

                Divider().frame(height: 16)

                if viewModel.config.mode == .officialRace {
                    Stepper("Giri: \(viewModel.config.targetLaps)", value: $viewModel.config.targetLaps, in: 1...200)
                        .font(.caption)
                        .onChange(of: viewModel.config.targetLaps) { _, _ in viewModel.saveRaceConfig() }
                }
                if viewModel.config.mode != .freePractice {
                    Stepper("Durata: \(Int(viewModel.config.sessionDurationSeconds))s",
                            value: $viewModel.config.sessionDurationSeconds, in: 10...3600, step: 15)
                        .font(.caption)
                        .onChange(of: viewModel.config.sessionDurationSeconds) { _, _ in viewModel.saveRaceConfig() }
                }
                Toggle("Audio e voce", isOn: $viewModel.config.audioCuesEnabled)
                    .font(.caption)
                    .onChange(of: viewModel.config.audioCuesEnabled) { _, _ in viewModel.saveRaceConfig() }

                Spacer()

                Menu {
                    Button("Esporta CSV") { viewModel.exportCSV() }
                    Button("Esporta JSON") { viewModel.exportJSON() }
                } label: {
                    Label("Esporta", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.09), lineWidth: 1))
    }

    private var formattedClock: String {
        let sec = viewModel.snapshot.remainingSeconds ?? viewModel.snapshot.elapsedSeconds
        let mins = Int(sec) / 60
        let rem = sec - Double(mins * 60)
        return String(format: "%02d:%04.1f", mins, rem)
    }

    private var startLabel: String {
        viewModel.snapshot.status.isActive ? "Riavvia" : "Avvia"
    }

    private var pauseEnabled: Bool {
        let status = viewModel.snapshot.status
        return status == .running || status == .paused || status.isCountdown
    }

    private var pauseLabel: String {
        viewModel.snapshot.status == .paused ? "Riprendi" : "Pausa"
    }

    private var pauseImage: String {
        viewModel.snapshot.status == .paused ? "play.fill" : "pause.fill"
    }

    private var pauseHelp: String {
        viewModel.snapshot.status == .paused
            ? "Riprende la sessione da dove era in pausa"
            : "Mette in pausa la sessione (anche durante il countdown)"
    }

    private var finishEnabled: Bool {
        viewModel.snapshot.status.isActive
    }
}

/// Coloured badge that always shows the current session state in Italian.
private struct SessionStateBadge: View {
    let status: RaceSessionStatus

    private var color: Color {
        switch status {
        case .idle: return .secondary
        case .countdown: return .orange
        case .running: return .green
        case .paused: return .yellow
        case .finished: return .purple
        }
    }

    var body: some View {
        Text(status.displayName)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.5), lineWidth: 1))
            .accessibilityLabel("Stato sessione: \(status.displayName)")
    }
}

private struct CountdownLights: View {
    let lit: Int
    let status: RaceSessionStatus

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...5, id: \.self) { index in
                let isRed = index <= lit
                let isGreen = status == .running
                Circle()
                    .fill(isGreen ? Color.green : (isRed ? Color.red : Color.white.opacity(0.14)))
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.45), in: Capsule())
    }
}
