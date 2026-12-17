// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

private enum CalibrationInspectorTab: String, CaseIterable, Identifiable {
    case drivers = "Piloti & Colori"
    case tuning = "Sensibilità & Linea"
    var id: String { rawValue }
}

/// Unified calibration & driver setup studio: live preview beside a clean inspector.
/// Calibration is driven by dragging a box around the car; a single "Sensibilità"
/// preset adapts every threshold, while raw parameters live in "Avanzate".
struct CalibrationStudio: View {
    @ObservedObject var viewModel: RaceViewModel
    @State private var selectedCarIndex = 0
    @State private var inspectorTab: CalibrationInspectorTab = .drivers
    @State private var armedCarIndex: Int? = nil
    @State private var showAdvanced = false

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
                            viewModel.isCapturingBackground
                                ? "Cattura in corso…"
                                : (viewModel.hasBackgroundReference ? "Sfondo OK" : "Cattura sfondo"),
                            systemImage: viewModel.hasBackgroundReference ? "checkmark.circle.fill" : "camera.viewfinder"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(viewModel.hasBackgroundReference ? .green : .blue)
                    .controlSize(.small)
                    .disabled(viewModel.isCapturingBackground)

                    if viewModel.hasBackgroundReference {
                        Button("Pulisci") { viewModel.clearBackground() }
                            .controlSize(.small)
                    }

                    Spacer()

                    Toggle(isOn: $viewModel.showBackgroundDifference) {
                        Label("Differenza sfondo", systemImage: "square.on.square.dashed")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .tint(.indigo)
                    .help("Evidenzia in blu i pixel esclusi perché uguali allo sfondo")

                    Toggle(isOn: $viewModel.showDebugMask) {
                        Label("Maschera", systemImage: "eye.fill")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .tint(.cyan)
                }

                LiveCameraOverlay(
                    viewModel: viewModel,
                    eyedropperTargetCarIndex: armedCarIndex ?? selectedCarIndex
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Background status + live detection strip
                HStack(spacing: 10) {
                    if let thumb = viewModel.backgroundThumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 76, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.2), lineWidth: 1))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.hasBackgroundReference ? "Sfondo pista catturato" : "Sfondo pista assente")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(viewModel.hasBackgroundReference ? .green : .secondary)
                        if let pct = viewModel.backgroundSuppressedPercent, viewModel.hasBackgroundReference {
                            Text(String(format: "Sfondo escluso: %.0f%% del corridoio", pct))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Cattura la pista vuota per escludere il tracciato.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(width: 170, alignment: .leading)

                    Divider().frame(height: 28)

                    Text("Live:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if viewModel.latestDetections.isEmpty {
                        Text("Nessuna auto nel corridoio")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(viewModel.latestDetections) { det in
                                    DetectionScoreBadge(
                                        detection: det,
                                        car: viewModel.roster.first { $0.id == det.carId }
                                    )
                                }
                            }
                        }
                    }
                    Spacer(minLength: 4)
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

            // Right: clean 2-tab inspector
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
            .frame(width: 395)
            .background(Color.white.opacity(0.03))
        }
        .onAppear {
            refreshHighlight()
        }
        .onDisappear {
            viewModel.eyedropperArmed = false
            viewModel.negativeSampleArmed = false
            viewModel.setCalibrationHighlight(carNumber: nil)
        }
        .onChange(of: selectedCarIndex) { _, _ in
            refreshHighlight()
        }
        .onChange(of: viewModel.roster.map(\.isEnabled)) { _, _ in
            refreshHighlight()
        }
        .onChange(of: viewModel.calibration) { _, _ in
            viewModel.saveCalibration()
        }
    }

    private func refreshHighlight() {
        guard viewModel.roster.indices.contains(selectedCarIndex),
              viewModel.roster[selectedCarIndex].isEnabled else {
            viewModel.setCalibrationHighlight(carNumber: nil)
            return
        }
        viewModel.setCalibrationHighlight(carNumber: viewModel.roster[selectedCarIndex].carNumber)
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

            if !warnings().isEmpty {
                CalibrationCard(title: "Avvisi intelligenti", icon: "exclamationmark.triangle.fill") {
                    ForEach(warnings(), id: \.self) { warning in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            CalibrationCard(title: "Auto e Campionamento", icon: "eyedropper.halffull") {
                VStack(spacing: 6) {
                    ForEach(viewModel.roster.indices, id: \.self) { index in
                        let car = viewModel.roster[index]
                        let isSelected = index == selectedCarIndex
                        let isArmed = armedCarIndex == index && viewModel.eyedropperArmed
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

                            Button(isArmed ? "Fine" : "Campiona") {
                                toggleArming(for: index)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(isArmed ? .cyan : .secondary.opacity(0.4))
                            .controlSize(.mini)
                            .disabled(!car.isEnabled)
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

                if viewModel.eyedropperArmed, let idx = armedCarIndex, viewModel.roster.indices.contains(idx) {
                    HStack(spacing: 6) {
                        Image(systemName: "scope")
                            .foregroundStyle(.cyan)
                        Text("Trascina un riquadro attorno all'auto #\(viewModel.roster[idx].carNumber) nel video. Puoi ripetere più volte per migliorare il profilo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            if viewModel.roster.indices.contains(selectedCarIndex) {
                let car = viewModel.roster[selectedCarIndex]
                CalibrationCard(title: "Dettaglio Auto #\(car.carNumber)", icon: "paintpalette.fill") {
                    if let profile = car.colorProfile, !profile.isEmpty {
                        HStack(spacing: 8) {
                            Text("Profilo: \(profile.primarySamples.count) campioni colore")
                                .font(.caption)
                            if profile.secondaryColor != nil {
                                Text("+ 2° colore")
                                    .font(.caption2)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.purple.opacity(0.35), in: Capsule())
                            }
                            Spacer()
                            Text(profileQualityLabel(profile))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(profileQualityColor(profile))
                        }
                    } else {
                        Text("Colore predefinito: premi «Campiona» e trascina un riquadro sulla carrozzeria.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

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
                    Text("Ogni riquadro di campionamento salva anche uno snapshot visivo dell'auto (fino a 5).")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            CalibrationCard(title: "Questo non è un'auto", icon: "nosign") {
                Text("Insegna a ignorare coni, cartelli o oggetti colorati simili alle auto.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    if viewModel.negativeSampleArmed {
                        viewModel.negativeSampleArmed = false
                    } else {
                        viewModel.eyedropperArmed = false
                        armedCarIndex = nil
                        viewModel.negativeSampleArmed = true
                    }
                } label: {
                    Label(
                        viewModel.negativeSampleArmed ? "Annulla selezione oggetto" : "Seleziona oggetto da ignorare",
                        systemImage: "hand.tap"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.negativeSampleArmed ? .orange : .gray)
                .controlSize(.small)

                if viewModel.negativeSampleArmed {
                    Text("Clicca o trascina un riquadro sull'oggetto da escludere nel video.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if !viewModel.calibration.excludedColors.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(viewModel.calibration.excludedColors.enumerated()), id: \.offset) { _, color in
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                        }
                        Spacer()
                        Button("Dimentica esclusi") { viewModel.clearExcludedColors() }
                            .controlSize(.mini)
                    }
                }
            }
        }
    }

    private func toggleArming(for index: Int) {
        selectedCarIndex = index
        if armedCarIndex == index && viewModel.eyedropperArmed {
            viewModel.eyedropperArmed = false
            armedCarIndex = nil
        } else {
            viewModel.negativeSampleArmed = false
            viewModel.eyedropperArmed = true
            armedCarIndex = index
        }
        refreshHighlight()
    }

    private func profileQualityLabel(_ profile: CarColorProfile) -> String {
        let spread = profile.spreadLab
        if spread <= 8 { return "Ottimo" }
        if spread <= 14 { return "Buono" }
        return "Rumoroso"
    }

    private func profileQualityColor(_ profile: CarColorProfile) -> Color {
        let spread = profile.spreadLab
        if spread <= 8 { return .green }
        if spread <= 14 { return .yellow }
        return .orange
    }

    // MARK: - Smart warnings

    private func warnings() -> [String] {
        var result: [String] = []
        let cars = viewModel.roster
        let enabled = cars.indices.filter { cars[$0].isEnabled }

        for i in enabled {
            for j in enabled where j > i {
                let a = cars[i].colorProfile?.primaryColor ?? cars[i].calibratedColor
                let b = cars[j].colorProfile?.primaryColor ?? cars[j].calibratedColor
                if colorsSimilar(a, b) {
                    result.append("Auto #\(cars[i].carNumber) e #\(cars[j].carNumber) hanno colori molto simili: potrebbero confondersi.")
                }
            }
        }

        for idx in enabled {
            let car = cars[idx]
            if let profile = car.colorProfile, !profile.isEmpty {
                if profile.spreadLab > 14 {
                    result.append("Campione poco uniforme per Auto #\(car.carNumber): trascina un riquadro più preciso sulla sola carrozzeria.")
                }
            } else {
                result.append("Auto #\(car.carNumber) non ancora campionata: trascina un riquadro sulla sua carrozzeria.")
            }
        }

        if viewModel.calibration.useVisualMLMatching {
            let withoutSnapshots = enabled.filter { !cars[$0].hasVisualModel }
            if !withoutSnapshots.isEmpty {
                let list = withoutSnapshots.prefix(3).map { "#\(cars[$0].carNumber)" }.joined(separator: ", ")
                result.append("Nessuno snapshot visivo per \(list): il riconoscimento visivo non può correggere i falsi positivi.")
            }
        }
        return Array(result.prefix(4))
    }

    private func colorsSimilar(_ a: HSVColor, _ b: HSVColor) -> Bool {
        let aAch = a.saturation < 0.18
        let bAch = b.saturation < 0.18
        if aAch || bAch {
            return aAch && bAch && abs(a.value - b.value) < 0.22
        }
        let dc = ColorMath.chromaticDistance(ColorMath.chromatic(from: a), ColorMath.chromatic(from: b))
        return dc < 16
    }

    // MARK: - Sensitivity & Line Tab

    private var tuningInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            CalibrationCard(title: "Sensibilità", icon: "dial.medium.fill") {
                Picker("Sensibilità", selection: $viewModel.calibration.sensitivity) {
                    ForEach(CalibrationSensitivity.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(viewModel.calibration.sensitivity.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Le tolleranze si adattano automaticamente ai colori campionati.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            CalibrationCard(title: "Prova in pista", icon: "play.circle.fill") {
                if viewModel.latestDetections.isEmpty {
                    Text("Nessuna auto rilevata nel corridoio in questo momento.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(viewModel.latestDetections) { det in
                            HStack(spacing: 8) {
                                if let crop = viewModel.latestDetectionCrops[det.id] {
                                    Image(nsImage: crop)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 46, height: 32)
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.2), lineWidth: 1))
                                }
                                let car = viewModel.roster.first { $0.id == det.carId }
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(car?.calibratedColor.swiftUIColor ?? .cyan)
                                            .frame(width: 7, height: 7)
                                        Text("Auto #\(det.carNumber)")
                                            .font(.caption.weight(.semibold))
                                    }
                                    Text(scoresText(for: det))
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int(det.confidence * 100))%")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.green)
                            }
                            .padding(6)
                            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }

            CalibrationCard(title: "Sfondo pista", icon: "photo.on.rectangle.angled") {
                HStack(spacing: 10) {
                    if let thumb = viewModel.backgroundThumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 96, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.2), lineWidth: 1))
                    } else {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(Color.white.opacity(0.05))
                            .frame(width: 96, height: 58)
                            .overlay(
                                Image(systemName: "camera.viewfinder")
                                    .foregroundStyle(.secondary)
                            )
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(viewModel.hasBackgroundReference ? "Riferimento salvato" : "Nessun riferimento")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(viewModel.hasBackgroundReference ? .green : .secondary)
                        if let pct = viewModel.backgroundSuppressedPercent, viewModel.hasBackgroundReference {
                            Text(String(format: "Escluso dalla sottrazione: %.0f%%", pct))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Mostra differenza sfondo", isOn: $viewModel.showBackgroundDifference)
                            .font(.caption)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                }
                Text("Cattura la pista vuota (una breve raffica di fotogrammi): il tracciato viene escluso anche se cambia l'esposizione.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            CalibrationCard(title: "Riconoscimento visivo", icon: "sparkles.rectangle.stack") {
                Toggle("Riconoscimento visivo (FeaturePrint)", isOn: $viewModel.calibration.useVisualMLMatching)
                    .font(.caption)
                Text("Il peso tra colore e aspetto viene calibrato automaticamente. Il visivo aiuta a scartare oggetti simili e a distinguere livree complesse.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                let enabledCars = viewModel.roster.filter(\.isEnabled)
                let withSnapshots = enabledCars.filter(\.hasVisualModel)
                if withSnapshots.isEmpty {
                    Text("Nessuno snapshot visivo disponibile: campiona almeno un'auto con un riquadro per attivarlo.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    HStack(spacing: 6) {
                        ForEach(withSnapshots) { car in
                            Text("#\(car.carNumber) · \(car.appearanceSamplesData.count)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(car.calibratedColor.swiftUIColor.opacity(0.35), in: Capsule())
                        }
                    }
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

            CalibrationCard(title: "Avanzate", icon: "slider.horizontal.3") {
                DisclosureGroup("Parametri manuali", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Sottrazione sfondo pista", isOn: $viewModel.calibration.useBackgroundSubtraction)
                            .font(.caption)
                        LabeledSlider(title: "Sensibilità sfondo", value: $viewModel.calibration.backgroundSensitivity, range: 0.05...0.45)
                        LabeledSlider(title: "Peso ML vs colore", value: $viewModel.calibration.mlSimilarityWeight, range: 0.0...1.0)
                        Divider().opacity(0.25)
                        LabeledSlider(title: "Tolleranza tonalità (°)", value: $viewModel.calibration.hueTolerance, range: 5.0...45.0)
                        LabeledSlider(title: "Tolleranza saturazione", value: $viewModel.calibration.saturationTolerance, range: 0.08...0.85)
                        LabeledSlider(title: "Tolleranza luminosità", value: $viewModel.calibration.valueTolerance, range: 0.08...0.85)
                        LabeledSlider(title: "Pixel minimi per blob", value: dualBinding($viewModel.calibration.minBlobPixelCount), range: 8.0...300.0)
                        LabeledSlider(title: "Copertura minima blob", value: $viewModel.calibration.minBlobCoverage, range: 0.10...0.95)
                        LabeledSlider(title: "Confidenza minima", value: $viewModel.calibration.minMatchConfidence, range: 0.15...0.85)
                        LabeledSlider(title: "Oggetto statico dopo (s)", value: $viewModel.calibration.staticObjectSeconds, range: 0.25...3.0)
                        Button("Ripristina predefiniti") { viewModel.resetCalibrationDefaults() }
                            .controlSize(.small)
                    }
                    .padding(.top, 6)
                }
                .font(.caption)
            }
        }
    }

    private func dualBinding(_ binding: Binding<Int>) -> Binding<Double> {
        Binding<Double>(
            get: { Double(binding.wrappedValue) },
            set: { binding.wrappedValue = Int($0.rounded()) }
        )
    }

    private func scoresText(for det: CarDetection) -> String {
        var parts: [String] = []
        if let color = det.colorConfidence {
            parts.append("Colore \(Int((color * 100).rounded()))%")
        }
        if let visual = det.visualConfidence {
            parts.append("Visivo \(Int((visual * 100).rounded()))%")
        }
        return parts.isEmpty ? "Confidenza \(Int((det.confidence * 100).rounded()))%" : parts.joined(separator: " · ")
    }

    private func crossingDirectionLabel(_ direction: CrossingDirection) -> String {
        switch direction {
        case .forward: return "Solo in avanzamento"
        case .reverse: return "Solo in retromarcia"
        case .either: return "Entrambe le direzioni"
        }
    }
}

struct DetectionScoreBadge: View {
    let detection: CarDetection
    let car: CarProfile?

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(car?.calibratedColor.swiftUIColor ?? .cyan)
                .frame(width: 7, height: 7)
            Text("#\(detection.carNumber)")
                .font(.caption.weight(.bold))
            if let color = detection.colorConfidence {
                Text("C \(Int((color * 100).rounded()))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.green)
            }
            if let visual = detection.visualConfidence {
                Text("V \(Int((visual * 100).rounded()))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.cyan)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.08), in: Capsule())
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
