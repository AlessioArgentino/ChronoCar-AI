// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

struct MainWindow: View {
    @ObservedObject var viewModel: RaceViewModel

    private enum Section: String, CaseIterable, Identifiable {
        case live, calibration, qrStudio

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .live: return "Live Race"
            case .calibration: return "Calibration Studio"
            case .qrStudio: return "Cars & Micro-QR"
            }
        }

        var systemImage: String {
            switch self {
            case .live: return "flag.checkered"
            case .calibration: return "crosshair"
            case .qrStudio: return "qrcode"
            }
        }
    }

    @State private var section: Section = .live

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { item in
                Label(item.displayName, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            switch section {
            case .live:
                LiveRaceView(viewModel: viewModel)
            case .calibration:
                CalibrationStudio(viewModel: viewModel)
            case .qrStudio:
                QRStudio(viewModel: viewModel)
            }
        }
    }
}

/// Live dashboard: feed preview + finish-line overlay, controls bar, leaderboard and lap log.
struct LiveRaceView: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(spacing: 12) {
            RaceControlsBar(viewModel: viewModel)

            HStack(alignment: .top, spacing: 12) {
                LiveCameraOverlay(viewModel: viewModel)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 12) {
                    Leaderboard(viewModel: viewModel)
                    LapLog(viewModel: viewModel)
                }
                .frame(width: 340)
            }

            HStack {
                Picker("Feed", selection: $viewModel.feedSource) {
                    ForEach(FeedSource.allCases) { source in
                        Text(source.displayName).tag(source)
                    }
                }
                .frame(width: 200)
                .onChange(of: viewModel.feedSource) { _, newValue in
                    viewModel.setFeedSource(newValue)
                }
                Spacer()
                Text(viewModel.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }
}

struct LapLog: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lap Log").font(.headline)
            List(viewModel.snapshot.recentLaps) { lap in
                VStack(alignment: .leading) {
                    Text("#\(lap.carNumber) — lap \(lap.lapNumber)")
                    Text(String(format: "%.3f s  %@%@",
                                 lap.lapTime,
                                 lap.isPersonalBest ? "PB" : "",
                                 lap.isOverallBest ? "  OB" : ""))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.plain)
        }
        .frame(maxHeight: 260)
    }
}