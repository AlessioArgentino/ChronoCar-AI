// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

private enum CalibrationInspectorTab: String, CaseIterable, Identifiable {
    case drivers = "Piloti & Colori"
    case tuning = "Linea & Sensibilità"
    var id: String { rawValue }
}

/// Unified calibration & driver setup studio: fast 2-tab inspector beside live preview.
struct CalibrationStudio: View {
    @ObservedObject var viewModel: RaceViewModel
    @State private var selectedCarIndex = 0
    @State private var inspectorTab: CalibrationInspectorTab = .drivers

    var body: some View {
        HStack(spacing: 12) {
            // Left: Video preview + source/camera + background capture + live detections
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Picker("Sorgente", selection: $viewModel.feedSource) {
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

                    Button {
                        viewModel.captureBackground()
                    } label: {
                        Label(
                            viewModel.hasBackgroundReference ? "Sfondo OK" : "Cattura Sfondo",
                            systemImage: viewModel.hasBackgroundReference ? "checkmark.circle.fill" : "camera.viewfinder"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(viewModel.hasBackgroundReference ? .green : .blue)
                    .controlSize(.small)

                    if viewModel.hasBackgroundReference {
                        Button("Pulisci") { viewModel.clearBackground() }
                            .controlSize(.small)
                    }

                    Spacer()

                    Toggle(isOn: $viewModel.showDebugMask) {
                        Label("Maschera", systemImage: "eye.fill")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .tint(.cyan)
                }

                LiveCameraOverlay(viewModel: viewModel, eyedropperTargetCarIndex: selectedCarIndex)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Live Detection Strip
                HStack(spacing: 8) {
                    Text("Live:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if viewModel.latestDetections.isEmpty {
                        Text("Nessuna auto nel corridoio")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(viewModel.latestDetections) { det in
                            let car = viewModel.roster.first { $0.id == det.carId }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(car?.calibratedColor.swiftUIColor ?? .cyan)
                                    .frame(width: 7, height: 7)
                                Text("#\(det.carNumber)")
                                    .font(.caption.weight(.bold))
                                Text("\(Int(det.confidence * 100))%")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.green)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.08), in: Capsule())
                        }
                    }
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
            .padding(12)

            // Right: Clean 2-tab inspector
            VStack(spacing: 10) {
                Picker("", selection: $inspectorTab) {
                    ForEach(CalibrationInspectorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.top, 12)

                ScrollView {
                    if inspectorTab == .drivers {
                        driversInspector
                    } else {
                        tuningInspector
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .frame(width: 375)
            .background(Color.white.opacity(0.03))
        }
        .onChange(of: viewModel.calibration) { _, _ in
            viewModel.saveCalibration()
        }
    }

    // MARK: - Drivers & Colors Tab

    private var driversInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            CalibrationCard(title: "Numero Piloti in Pista", icon: "person.3.fill") {
                HStack {
                    Text("Piloti attivi: \(viewModel.activeCarCount) su 8")
                        .font(.callout.weight(.medium))
                    Spacer()
                    Stepper("", value: Binding(
                        get: { viewModel.activeCarCount },
                        set: { viewModel.setActiveCarCount($0) }
                    ), in: 1...8)
                    .labelsHidden()
                }
                Text("Disattiva i piloti non presenti per evitare falsi rilevamenti.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            CalibrationCard(title: "Configura e Campiona Auto", icon: "eyedropper.halffull") {
                VStack(spacing: 6) {
                    ForEach(viewModel.roster.indices, id: \.self) { index in
                        let car = viewModel.roster[index]
                        let isSelected = index == selectedCarIndex
                        HStack(spacing: 8) {
                            Toggle("", isOn: Binding(
                                get: { car.isEnabled },
                                set: { _ in viewModel.toggleCarEnabled(at: index) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)

                            CarColorPill(primary: car.calibratedColor, secondary: car.secondaryColor)
                                .frame(height: 20)

                            Text("#\(car.carNumber)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)

                            TextField("Pilota", text: Binding(
                                get: { viewModel.roster[index].driverName },
                                set: { viewModel.roster[index].driverName = $0 }
                            ))
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .onSubmit { viewModel.saveRoster() }

                            Spacer()

                            Button(isSelected && viewModel.eyedropperArmed ? "Campionando…" : "Campiona") {
                                selectedCarIndex = index
                                viewModel.eyedropperArmed = !(isSelected && viewModel.eyedropperArmed)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isSelected && viewModel.eyedropperArmed ? .cyan : .secondary.opacity(0.4))
                            .controlSize(.mini)
                        }
                        .padding(6)
                        .background(
                            isSelected ? Color.white.opacity(0.09) : Color.white.opacity(0.03),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .opacity(car.isEnabled ? 1.0 : 0.45)
                        .onTapGesture { selectedCarIndex = index }
                    }
                }
            }

            if viewModel.roster.indices.contains(selectedCarIndex) {
                let car = viewModel.roster[selectedCarIndex]
                CalibrationCard(title: "Dettaglio Auto #\(car.carNumber)", icon: "paintpalette.fill") {
                    Text("Clicca o trascina un rettangolo sull'auto nel video dopo aver premuto \"Campiona\".")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        ColorPicker("Principale", selection: Binding(
                            get: { car.calibratedColor.swiftUIColor },
                            set: { viewModel.setPrimaryColor(swiftUIColor: $0, carIndex: selectedCarIndex) }
                        ), supportsOpacity: false)

                        if let sec = car.secondaryColor {
                            ColorPicker("2° Colore", selection: Binding(
                                get: { sec.swiftUIColor },
                                set: { viewModel.setSecondaryColor(swiftUIColor: $0, carIndex: selectedCarIndex) }
                            ), supportsOpacity: false)
                            Button {
                                viewModel.clearSecondaryColor(carIndex: selectedCarIndex)
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button("+ 2° Colore") {
                                viewModel.setSecondaryColor(swiftUIColor: .blue, carIndex: selectedCarIndex)
                            }
                            .controlSize(.small)
                        }
                    }

                    HStack {
                        Text(car.hasVisualModel ? "Snapshot ML: \(car.appearanceSamplesData.count)" : "Snapshot ML: nessuno")
                            .font(.caption)
                            .foregroundStyle(car.hasVisualModel ? .green : .secondary)
                        Spacer()
                        if car.hasVisualModel {
                            Button("Cancella ML") { viewModel.clearVisualModel(carIndex: selectedCarIndex) }
                                .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Line & Sensitivity Tab

    private var tuningInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            CalibrationCard(title: "Preset Rapidi Colore", icon: "sparkles") {
                HStack(spacing: 6) {
                    Button("Standard") {
                        viewModel.calibration.hueTolerance = 14
                        viewModel.calibration.saturationTolerance = 0.36
                        viewModel.calibration.valueTolerance = 0.44
                        viewModel.calibration.minMatchConfidence = 0.35
                    }
                    .controlSize(.small)

                    Button("Colori vicini") {
                        viewModel.calibration.hueTolerance = 10
                        viewModel.calibration.saturationTolerance = 0.30
                        viewModel.calibration.valueTolerance = 0.38
                        viewModel.calibration.minMatchConfidence = 0.42
                    }
                    .controlSize(.small)
                    .help("Ideale per separare giallo, verde e arancione")

                    Button("Luce bassa") {
                        viewModel.calibration.hueTolerance = 20
                        viewModel.calibration.saturationTolerance = 0.50
                        viewModel.calibration.valueTolerance = 0.58
                        viewModel.calibration.minMatchConfidence = 0.30
                    }
                    .controlSize(.small)
                }
            }

            CalibrationCard(title: "Linea & Corridoio", icon: "flag.checkered") {
                LabeledSlider(title: "Semilarghezza corridoio", value: $viewModel.calibration.corridorHalfWidth, range: 0.015...0.20)
                LabeledSlider(title: "Cooldown giro (s)", value: $viewModel.calibration.minLapIntervalSeconds, range: 0.5...10.0)
                Picker("Direzione", selection: $viewModel.calibration.crossingDirection) {
                    ForEach(CrossingDirection.allCases, id: \.self) { direction in
                        Text(crossingDirectionLabel(direction)).tag(direction)
                    }
                }
                Toggle("Richiedi corridoio per Micro-QR", isOn: $viewModel.calibration.qrRequireFinishCorridor)
                    .font(.caption)
            }

            CalibrationCard(title: "Soglie & ML Visivo", icon: "slider.horizontal.3") {
                Toggle("Sottrazione Sfondo Pista", isOn: $viewModel.calibration.useBackgroundSubtraction)
                    .font(.caption)
                if viewModel.calibration.useBackgroundSubtraction {
                    LabeledSlider(title: "Sensibilità sfondo", value: $viewModel.calibration.backgroundSensitivity, range: 0.05...0.45)
                }

                Divider().opacity(0.25)

                Toggle("ML Visivo (FeaturePrint, per livree complesse)", isOn: $viewModel.calibration.useVisualMLMatching)
                    .font(.caption)
                if viewModel.calibration.useVisualMLMatching {
                    LabeledSlider(title: "Peso ML vs Colore", value: $viewModel.calibration.mlSimilarityWeight, range: 0.0...1.0)
                }

                Divider().opacity(0.25)

                LabeledSlider(title: "Tolleranza tonalità (°)", value: $viewModel.calibration.hueTolerance, range: 5.0...45.0)
                LabeledSlider(title: "Tolleranza saturazione", value: $viewModel.calibration.saturationTolerance, range: 0.08...0.85)
                LabeledSlider(title: "Tolleranza luminosità", value: $viewModel.calibration.valueTolerance, range: 0.08...0.85)
                LabeledSlider(title: "Pixel minimi per blob", value: $viewModel.calibration.minBlobPixelCount.asDouble, range: 8.0...300.0)
                LabeledSlider(title: "Confidenza minima", value: $viewModel.calibration.minMatchConfidence, range: 0.15...0.80)

                Button("Ripristina predefiniti") { viewModel.resetCalibrationDefaults() }
                    .controlSize(.small)
            }
        }
    }

    private func crossingDirectionLabel(_ direction: CrossingDirection) -> String {
        switch direction {
        case .forward: return "Solo in avanzamento"
        case .reverse: return "Solo in retromarcia"
        case .either: return "Entrambe le direzioni"
        }
    }
}

private struct CalibrationCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

extension Binding where Value == Int {
    var asDouble: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}
