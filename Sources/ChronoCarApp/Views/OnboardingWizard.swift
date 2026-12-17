// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import ChronoCarCore
import UniformTypeIdentifiers

/// First-launch (and re-runnable) guided setup: feed source, finish line, cars and stickers.
struct OnboardingWizard: View {
    @ObservedObject var viewModel: RaceViewModel
    @Binding var section: AppSection

    private enum Step: Int, CaseIterable, Identifiable {
        case welcome, feed, finishLine, cars, summary

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .welcome: return "Benvenuto"
            case .feed: return "Sorgente video"
            case .finishLine: return "Linea del traguardo"
            case .cars: return "Auto e adesivi"
            case .summary: return "Riepilogo"
            }
        }
    }

    @State private var step: Step = .welcome
    /// Index of the car armed for color sampling (color technology only).
    @State private var armedCarIndex: Int? = nil
    @State private var stickerFormat: QRCodeFormat = .microQR
    @State private var stickerSizeMM: Double = 16.0
    @State private var copiesPerCar: Int = 4
    @State private var stickerStatus = ""

    private var stepNumber: Int {
        let all = Step.allCases
        return (all.firstIndex(of: step) ?? 0) + 1
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .padding(20)
    }

    // MARK: - Header / footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Configurazione guidata").font(.title2.bold())
                    Text("Passo \(stepNumber) di \(Step.allCases.count) — \(step.title)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                stepDots
            }
        }
        .padding(.bottom, 12)
    }

    private var stepDots: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases) { s in
                Circle()
                    .fill(s.rawValue <= step.rawValue ? Color.accentColor : Color.gray.opacity(0.3))
                    .frame(width: 8, height: 8)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Indietro") { goBack() }
                .disabled(step == Step.allCases.first)
            Spacer()
            if step != .summary {
                Button("Salta la guida") { complete() }
            }
            if step == .summary {
                Button("Entra in Gara") { complete() }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Continua") { advance() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.top, 12)
    }

    private func advance() {
        if step == .cars {
            viewModel.eyedropperArmed = false
            armedCarIndex = nil
            viewModel.setCalibrationHighlight(carNumber: nil)
        }
        if step == .finishLine || step == .cars {
            viewModel.saveCalibration()
        }
        let all = Step.allCases
        if let i = all.firstIndex(of: step), i + 1 < all.count {
            step = all[i + 1]
        }
    }

    private func goBack() {
        let all = Step.allCases
        if let i = all.firstIndex(of: step), i > 0 {
            step = all[i - 1]
        }
    }

    private func complete() {
        viewModel.eyedropperArmed = false
        armedCarIndex = nil
        viewModel.setCalibrationHighlight(carNumber: nil)
        viewModel.saveCalibration()
        OnboardingStore.markCompleted()
        section = .live
    }

    // MARK: - Steps

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcomeStep
        case .feed: feedStep
        case .finishLine: finishLineStep
        case .cars: carsStep
        case .summary: summaryStep
        }
    }

    private var welcomeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Benvenuto in ChronoCar", systemImage: "flag.checkered")
                    .font(.title.bold())
                Text("ChronoCar rileva il passaggio delle auto sul traguardo e conta i giri, usando la fotocamera o un simulatore di pista. In pochi passi configuriamo sorgente video, linea del traguardo, auto e adesivi.")
                    .foregroundStyle(.secondary)

                Text("Come vuoi rilevare le auto?").font(.headline)
                HStack(alignment: .top, spacing: 12) {
                    ForEach(RecognitionTechnology.allCases) { tech in
                        technologyCard(tech)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func technologyCard(_ tech: RecognitionTechnology) -> some View {
        let selected = viewModel.config.recognitionTechnology == tech
        return Button {
            viewModel.setTechnology(tech)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: tech == .color ? "paintbrush" : "qrcode")
                    Text(tech.displayName).font(.headline)
                }
                Text(tech.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                selected ? Color.accentColor.opacity(0.15) : Color.gray.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var feedStep: some View {
        VStack(spacing: 12) {
            LiveCameraOverlay(viewModel: viewModel)
                .frame(maxWidth: 640)

            HStack {
                Picker("Sorgente video", selection: Binding(
                    get: { viewModel.feedSource },
                    set: { viewModel.setFeedSource($0) }
                )) {
                    ForEach(FeedSource.allCases) { source in
                        Text(source.displayName).tag(source)
                    }
                }
                .frame(width: 240)
                Spacer()
                Text(viewModel.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !viewModel.cameraAvailable {
                Text("Nessuna fotocamera rilevata: la gara usa il simulatore di pista.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("Il sorgente video è modificabile in qualsiasi momento dalla schermata Gara.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var finishLineStep: some View {
        VStack(spacing: 12) {
            LiveCameraOverlay(viewModel: viewModel)
                .frame(maxWidth: 640)

            Text("Trasna il punto verde (inizio) e il punto arancione (fine) per tracciare la linea del traguardo dove passano le auto.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Larghezza del corridoio e tollerenze di rilevamento si regolano in seguito nella sezione «Calibrazione».")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var carsStep: some View {
        if viewModel.config.recognitionTechnology == .color {
            colorCarsStep
        } else {
            stickerStep
        }
    }

    private var colorCarsStep: some View {
        VStack(spacing: 12) {
            LiveCameraOverlay(viewModel: viewModel, eyedropperTargetCarIndex: armedCarIndex)
                .frame(maxWidth: 640)

            if let armed = armedCarIndex, viewModel.roster.indices.contains(armed) {
                Text("Trascina un riquadro (o clicca) nell'anteprima sulla carrozzeria dell'auto #\(viewModel.roster[armed].carNumber) per campionarne colore e aspetto. Puoi ripetere più volte.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text("Scegli un'auto e premi «Campiona colore», poi trascina un riquadro sulla sua carrozzeria nell'anteprima.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Text("Sensibilità:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Picker("Sensibilità", selection: $viewModel.calibration.sensitivity) {
                    ForEach(CalibrationSensitivity.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                Text(viewModel.calibration.sensitivity.subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }

            List {
                ForEach(viewModel.roster.indices, id: \.self) { index in
                    let car = viewModel.roster[index]
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color(red: car.calibratedColor.rgbComponents.red,
                                        green: car.calibratedColor.rgbComponents.green,
                                        blue: car.calibratedColor.rgbComponents.blue))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                        Text("#\(car.carNumber) \(car.driverName)")
                        if !car.isEnabled {
                            Text("(non attiva)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(armedCarIndex == index ? "Campiona (arma)" : "Campiona colore") {
                            armedCarIndex = index
                            viewModel.eyedropperArmed = true
                            viewModel.setCalibrationHighlight(carNumber: car.carNumber)
                        }
                        .disabled(!car.isEnabled)
                    }
                }
            }
            .listStyle(.plain)
            .frame(maxHeight: 200)

            HStack {
                if viewModel.eyedropperArmed {
                    Button("Disarma contagocce") {
                        viewModel.eyedropperArmed = false
                        armedCarIndex = nil
                        viewModel.setCalibrationHighlight(carNumber: nil)
                    }
                }
                Spacer()
                Text(viewModel.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var stickerStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ogni auto ha un adesivo Micro QR sul tetto: stampalo e applicalo sulla carrozzeria per il rilevamento a massima precisione.")
                .font(.callout)
                .foregroundStyle(.secondary)

            GroupBox("Foglio adesivi A4") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Formato QR", selection: $stickerFormat) {
                        ForEach(QRCodeFormat.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .frame(width: 260)

                    HStack {
                        Text("Dimensione: \(Int(stickerSizeMM)) mm")
                        Slider(value: $stickerSizeMM, in: 8.0...40.0)
                    }
                    Stepper("Copie per auto: \(copiesPerCar)", value: $copiesPerCar, in: 1...12)

                    Button("Esporta foglio A4 PDF") { exportStickerSheet() }
                        .buttonStyle(.borderedProminent)
                    if !stickerStatus.isEmpty {
                        Text(stickerStatus).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            Text("La gestione completa di auto e formati PNG/SVG è nella sezione «Auto & Adesivi».")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func exportStickerSheet() {
        let activeCars = viewModel.roster.filter(\.isEnabled)
        guard !activeCars.isEmpty else {
            stickerStatus = "Nessuna auto attiva: abilitane almeno una nella sezione «Auto & Adesivi»."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "chronocar-foglio-adesivi.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try QRCodeExporter.exportA4StickerSheetPDF(
                cars: activeCars,
                format: stickerFormat,
                stickerSizeMM: stickerSizeMM,
                copiesPerCar: copiesPerCar
            )
            try data.write(to: url, options: [.atomic])
            stickerStatus = "Foglio scritto in \(url.lastPathComponent)."
        } catch {
            stickerStatus = "Esportazione non riuscita: \(error.localizedDescription)"
        }
    }

    private var summaryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Tutto pronto!").font(.title2.bold())
                Text("Ecco il riepilogo della configurazione:")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    summaryRow("Sorgente video", viewModel.feedSource.displayName)
                    summaryRow("Rilevamento", viewModel.config.recognitionTechnology.displayName)
                    summaryRow("Auto attive", "\(viewModel.roster.filter(\.isEnabled).count) su \(viewModel.roster.count)")
                    summaryRow("Linea del traguardo", "salvata")
                }
                .padding(12)
                .background(Color.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

                Text("Puoi modificare tutto in qualsiasi momento dalle sezioni «Gara», «Calibrazione» e «Auto & Adesivi». Questa configurazione guidata è sempre riapribile dal menu.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        }
    }

    private func summaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.callout)
        }
    }
}