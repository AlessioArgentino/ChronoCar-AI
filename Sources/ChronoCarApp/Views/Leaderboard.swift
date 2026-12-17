// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

struct Leaderboard: View {
    @ObservedObject var viewModel: RaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Classifica", systemImage: "trophy.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(viewModel.snapshot.mode.displayName)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(viewModel.snapshot.standings) { standing in
                        StandingRow(
                            standing: standing,
                            overallBestTime: viewModel.snapshot.overallBestLap?.lapTime
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.09), lineWidth: 1))
    }
}

private struct StandingRow: View {
    let standing: CarStanding
    let overallBestTime: Double?

    var body: some View {
        HStack(spacing: 10) {
            // Position badge
            Text("\(standing.position)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(positionForeground)
                .frame(width: 24, height: 24)
                .background(positionBackground, in: RoundedRectangle(cornerRadius: 6))

            // Primary + optional Secondary color pill
            CarColorPill(primary: standing.car.calibratedColor, secondary: standing.car.secondaryColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text("#\(standing.car.carNumber)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(standing.car.driverName.isEmpty ? standing.car.name : standing.car.driverName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if standing.hasFinishedRace {
                        Image(systemName: "flag.checkered")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }
                HStack(spacing: 8) {
                    Text("\(standing.completedLaps) giri")
                    Text("·")
                    Text("Best \(formatLap(standing.bestLapTime))")
                        .foregroundStyle(isOverallBest ? Color.purple : Color.secondary)
                    if let last = standing.lastLapTime {
                        Text("·")
                        Text("Last \(formatLap(last))")
                    }
                }
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(standing.gapToLeader)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(standing.position == 1 ? .green : .secondary)
                if let cons = standing.consistencyPercent {
                    Text(String(format: "%.0f%% cost.", cons))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(standing.position == 1 ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private var isOverallBest: Bool {
        guard let best = standing.bestLapTime, let ob = overallBestTime else { return false }
        return abs(best - ob) < 0.0005
    }

    private var positionBackground: Color {
        switch standing.position {
        case 1: return .yellow.opacity(0.85)
        case 2: return Color.gray.opacity(0.65)
        case 3: return .orange.opacity(0.75)
        default: return .white.opacity(0.08)
        }
    }

    private var positionForeground: Color {
        standing.position <= 3 ? .black : .primary
    }

    private func formatLap(_ time: Double?) -> String {
        guard let time else { return "—" }
        return String(format: "%.3fs", time)
    }
}

struct CarColorPill: View {
    let primary: HSVColor
    let secondary: HSVColor?

    var body: some View {
        ZStack {
            if let secondary {
                HStack(spacing: 0) {
                    primary.swiftUIColor
                    secondary.swiftUIColor
                }
            } else {
                primary.swiftUIColor
            }
        }
        .frame(width: 10, height: 26)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: 1))
    }
}
