// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Minimal application settings panel, currently focused on spoken lap
/// announcements so the commentary can be kept short or made more detailed.
struct AppSettingsView: View {
    @ObservedObject var viewModel: RaceViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Impostazioni", systemImage: "gearshape.fill")
                    .font(.title3.weight(.bold))
                Spacer()
                Button("Chiudi") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            GroupBox(label: Label("Annuncio vocale", systemImage: "speaker.wave.2.fill")) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Audio e voce", isOn: $viewModel.config.audioCuesEnabled)

                    Divider()

                    Text("Contenuto dell'annuncio vocale")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Contenuto", selection: $viewModel.config.announcementStyle) {
                        ForEach(LapAnnouncementStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                    .disabled(!viewModel.config.audioCuesEnabled)

                    Text("Dettaglio del tempo")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Tempo", selection: $viewModel.config.announcementTimePrecision) {
                        ForEach(LapAnnouncementTimePrecision.allCases) { precision in
                            Text(precision.displayName).tag(precision)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                    .disabled(!viewModel.config.audioCuesEnabled)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Anteprima")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("“\(previewText)”")
                    .font(.callout)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button("Ripristina predefinito") {
                    viewModel.config.announcementStyle = .compact
                    viewModel.config.announcementTimePrecision = .tenths
                    viewModel.saveRaceConfig()
                }
                Spacer()
                Text("Predefinito: nome pilota e tempo. Le modifiche vengono salvate automaticamente.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 460)
        .preferredColorScheme(.dark)
        .onChange(of: viewModel.config) { _, _ in
            viewModel.saveRaceConfig()
        }
    }

    private var previewText: String {
        let car = viewModel.roster.first(where: \.isEnabled) ?? viewModel.roster.first
        let lap = LapRecord(
            carId: car?.id ?? UUID(),
            carNumber: car?.carNumber ?? 1,
            carName: car?.name ?? "Auto",
            lapNumber: 2,
            lapTime: 5.312,
            sessionTimestamp: 0,
            technology: .color,
            isPersonalBest: false,
            isOverallBest: false
        )
        return LapAnnouncementComposer.announcement(
            for: lap,
            car: car,
            style: viewModel.config.announcementStyle,
            precision: viewModel.config.announcementTimePrecision
        )
    }
}
