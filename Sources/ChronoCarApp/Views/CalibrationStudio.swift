// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Corridor geometry, tolerances and the live color eyedropper.
struct CalibrationStudio: View {
    @ObservedObject var viewModel: RaceViewModel
    @State private var eyedropperCarIndex = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LiveCameraOverlay(viewModel: viewModel, eyedropperTargetCarIndex: eyedropperCarIndex)
                    .frame(maxWidth: 560)

                GroupBox("Finish line & corridor") {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledSlider("Corridor half-width", value: $viewModel.calibration.corridorHalfWidth, range: 0.01...0.20)
                        LabeledSlider("Lap cooldown (s)", value: $viewModel.calibration.minLapIntervalSeconds, range: 0.5...10.0)
                        Picker("Crossing direction", selection: $viewModel.calibration.crossingDirection) {
                            ForEach(CrossingDirection.allCases, id: \.self) { direction in
                                Text(String(describing: direction)).tag(direction)
                            }
                        }
                        .frame(width: 240)
                        Toggle("Require finish corridor for Micro-QR", isOn: $viewModel.calibration.qrRequireFinishCorridor)
                    }
                    .padding(6)
                }

                GroupBox("Color tolerances") {
                    VStack(alignment: .leading, spacing: 10) {
                        LabeledSlider("Hue tolerance (°)", value: $viewModel.calibration.hueTolerance, range: 5.0...60.0)
                        LabeledSlider("Saturation tolerance", value: $viewModel.calibration.saturationTolerance, range: 0.05...0.9)
                        LabeledSlider("Value tolerance", value: $viewModel.calibration.valueTolerance, range: 0.05...0.9)
                        LabeledSlider("Min blob pixels", value: $viewModel.calibration.minBlobPixelCount, range: 5.0...400.0)
                        LabeledSlider("QR upscale factor", value: $viewModel.calibration.qrUpscaleFactor, range: 1.5...4.0)
                        Toggle("Show detection debug mask", isOn: $viewModel.showDebugMask)
                    }
                    .padding(6)
                }

                GroupBox("Color eyedropper") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Target car", selection: $eyedropperCarIndex) {
                            ForEach(viewModel.roster.indices, id: \.self) { index in
                                Text("#\(viewModel.roster[index].carNumber) \(viewModel.roster[index].driverName)")
                                    .tag(index)
                            }
                        }
                        .frame(width: 280)
                        Button(viewModel.eyedropperArmed ? "Disarm eyedropper" : "Arm eyedropper") {
                            viewModel.eyedropperArmed.toggle()
                        }
                        Text("Arm, then click the live preview to sample the car body color.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("Save calibration") { viewModel.saveCalibration() }
                    }
                    .padding(6)
                }
            }
            .padding(16)
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}