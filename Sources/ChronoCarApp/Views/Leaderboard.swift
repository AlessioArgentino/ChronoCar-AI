// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

struct Leaderboard: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Leaderboard").font(.headline)
                Spacer()
                Text(viewModel.snapshot.mode.displayName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            List(viewModel.snapshot.standings) { standing in
                HStack(spacing: 8) {
                    Text("\(standing.position)")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .frame(width: 24)
                    VStack(alignment: .leading) {
                        Text("#\(standing.car.carNumber) \(standing.car.driverName)")
                            .font(.callout)
                        Text("\(standing.completedLaps) laps  ·  best \(formatLap(standing.bestLapTime))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(standing.gapToLeader)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.plain)
        }
        .frame(maxHeight: 300)
    }

    private func formatLap(_ time: Double?) -> String {
        guard let time else { return "—" }
        return String(format: "%.3f s", time)
    }
}