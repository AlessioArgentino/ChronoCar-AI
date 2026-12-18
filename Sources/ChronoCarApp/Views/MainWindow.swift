// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

enum AppSection: String, CaseIterable, Identifiable {
    case live, calibration, cars

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .live: return "Gara"
        case .calibration: return "Calibrazione & Piloti"
        case .cars: return "Micro-QR & Adesivi"
        }
    }

    var systemImage: String {
        switch self {
        case .live: return "flag.checkered"
        case .calibration: return "crosshair"
        case .cars: return "qrcode"
        }
    }
}

enum OnboardingStore {
    private static let key = "chronocar.onboardingCompleted"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: key)
    }
}

struct MainWindow: View {
    @ObservedObject var viewModel: RaceViewModel
    @State private var section: AppSection = .live
    @State private var showGuideSheet = !OnboardingStore.isCompleted
    @State private var showSettings = false

    init(viewModel: RaceViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "flag.checkered.2.crossed")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("ChronoCar")
                            .font(.headline.weight(.bold))
                        Text("1:43 RC Telemetry")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                List(AppSection.allCases, selection: $section) { item in
                    Label(item.displayName, systemImage: item.systemImage)
                        .tag(item)
                }

                Spacer()

                VStack(spacing: 8) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Impostazioni", systemImage: "gearshape")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        showGuideSheet = true
                    } label: {
                        Label("Guida rapida", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(12)
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 210)
        } detail: {
            ZStack {
                Color(red: 0.08, green: 0.09, blue: 0.11)
                    .ignoresSafeArea()

                switch section {
                case .live:
                    LiveRaceView(viewModel: viewModel)
                case .calibration:
                    CalibrationStudio(viewModel: viewModel)
                case .cars:
                    QRStudio(viewModel: viewModel)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showGuideSheet) {
            OnboardingWizard(viewModel: viewModel, section: $section)
                .frame(minWidth: 680, minHeight: 520)
                .onDisappear { OnboardingStore.markCompleted() }
        }
        .sheet(isPresented: $showSettings) {
            AppSettingsView(viewModel: viewModel)
        }
    }
}

/// Live dashboard: feed preview + finish-line overlay, controls bar, leaderboard and lap log.
struct LiveRaceView: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(spacing: 10) {
            RaceControlsBar(viewModel: viewModel)

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    LiveCameraOverlay(viewModel: viewModel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    HStack(spacing: 10) {
                        Picker("Sorgente video", selection: $viewModel.feedSource) {
                            ForEach(FeedSource.allCases) { source in
                                Text(source.displayName).tag(source)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                        .onChange(of: viewModel.feedSource) { _, newValue in
                            viewModel.setFeedSource(newValue)
                        }

                        if viewModel.feedSource == .camera {
                            CameraPickerMenu(viewModel: viewModel)
                        }

                        if viewModel.cameraFailed && viewModel.cameraAvailable {
                            Button("Riprova fotocamera") { viewModel.setFeedSource(.camera) }
                                .controlSize(.small)
                        }

                        Toggle("Maschera", isOn: $viewModel.showDebugMask)
                            .toggleStyle(.button)
                            .controlSize(.small)

                        Spacer()

                        Text(viewModel.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

                VStack(spacing: 10) {
                    Leaderboard(viewModel: viewModel)
                    LapLog(viewModel: viewModel)
                }
                .frame(width: 350)
            }
        }
        .padding(12)
    }
}

struct LapLog: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Registro Giri", systemImage: "stopwatch.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(viewModel.snapshot.recentLaps.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(viewModel.snapshot.recentLaps) { lap in
                        let car = viewModel.roster.first { $0.id == lap.carId }
                        HStack(spacing: 8) {
                            Circle()
                                .fill(car?.calibratedColor.swiftUIColor ?? .cyan)
                                .frame(width: 8, height: 8)
                            Text("#\(lap.carNumber)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("Giro \(lap.lapNumber)")
                                .font(.caption)
                            Spacer()
                            if lap.isOverallBest {
                                Text("OB")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.purple.opacity(0.85), in: Capsule())
                            } else if lap.isPersonalBest {
                                Text("PB")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.8), in: Capsule())
                                    .foregroundStyle(.black)
                            }
                            Text(String(format: "%.3fs", lap.lapTime))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: 260)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.09), lineWidth: 1))
    }
}

struct CameraPickerMenu: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        Menu {
            if viewModel.availableCameras.isEmpty {
                Text("Nessuna fotocamera rilevata")
            } else {
                ForEach(viewModel.availableCameras) { cam in
                    Button {
                        viewModel.selectCamera(id: cam.id)
                    } label: {
                        HStack {
                            Label(cam.displayLabel, systemImage: cam.kind.systemImage)
                            if cam.id == viewModel.selectedCameraID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Divider()
            Button {
                viewModel.refreshCameras()
            } label: {
                Label("Aggiorna elenco fotocamere", systemImage: "arrow.clockwise")
            }
            Text("Per usare iPhone: attiva Wi‑Fi, Bluetooth e stesso Apple ID (o collega via USB).")
                .font(.caption2)
        } label: {
            let active = viewModel.availableCameras.first(where: { $0.id == viewModel.selectedCameraID })
            Label(active?.displayLabel ?? "Seleziona camera", systemImage: active?.kind.systemImage ?? "video")
                .font(.caption.weight(.medium))
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
    }
}
