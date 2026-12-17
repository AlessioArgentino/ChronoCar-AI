// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import ChronoCarCore
import UniformTypeIdentifiers

/// Car roster editing plus Micro-QR / standard-QR sticker export (PNG, SVG, A4 PDF sheet).
struct QRStudio: View {
    @ObservedObject var viewModel: RaceViewModel
    @State private var selectedCarIndex = 0
    @State private var format: QRCodeFormat = .microQR
    @State private var stickerSizeMM: Double = 16.0
    @State private var copiesPerCar: Int = 4
    @State private var statusMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Auto (max 8)").font(.headline)
            List {
                ForEach(viewModel.roster.indices, id: \.self) { index in
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { viewModel.roster[index].isEnabled },
                            set: { newValue in
                                viewModel.roster[index].isEnabled = newValue
                                viewModel.saveRoster()
                            }
                        )) {
                            Text("#\(viewModel.roster[index].carNumber) \(viewModel.roster[index].driverName)")
                        }
                        Text(viewModel.roster[index].qrPayload)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Anteprima") { selectedCarIndex = index }
                    }
                    .onTapGesture { selectedCarIndex = index }
                }
            }
            .listStyle(.plain)
            .frame(maxHeight: 260)

            GroupBox("Esporta adesivi") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Formato QR", selection: $format) {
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

                    HStack {
                        Button("Esporta PNG") { exportPNG() }
                        Button("Esporta SVG") { exportSVG() }
                        Button("Esporta foglio A4 PDF") { exportPDFSheet() }
                        Button("Salva auto") { viewModel.saveRoster() }
                    }
                    if !statusMessage.isEmpty {
                        Text(statusMessage).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }
        }
        .padding(16)
    }

    private func exportPNG() {
        guard viewModel.roster.indices.contains(selectedCarIndex) else { return }
        let car = viewModel.roster[selectedCarIndex]
        guard let url = savePanelURL([.png], suggested: "car\(car.carNumber)-\(car.qrPayload).png") else { return }
        do {
            let data = try QRCodeExporter.exportPNG(car: car, format: format, targetSizeMM: stickerSizeMM)
            try data.write(to: url, options: [.atomic])
            statusMessage = "PNG scritto in \(url.lastPathComponent)."
        } catch {
            statusMessage = "Esportazione PNG non riuscita: \(error.localizedDescription)"
        }
    }

    private func exportSVG() {
        guard viewModel.roster.indices.contains(selectedCarIndex) else { return }
        let car = viewModel.roster[selectedCarIndex]
        guard let url = savePanelURL([.svg], suggested: "car\(car.carNumber)-\(car.qrPayload).svg") else { return }
        do {
            let svg = try QRCodeExporter.exportSVG(car: car, format: format, targetSizeMM: stickerSizeMM)
            try svg.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "SVG scritto in \(url.lastPathComponent)."
        } catch {
            statusMessage = "Esportazione SVG non riuscita: \(error.localizedDescription)"
        }
    }

    private func exportPDFSheet() {
        let activeCars = viewModel.roster.filter(\.isEnabled)
        guard let url = savePanelURL([.pdf], suggested: "chronocar-foglio-adesivi.pdf") else { return }
        do {
            let data = try QRCodeExporter.exportA4StickerSheetPDF(
                cars: activeCars,
                format: format,
                stickerSizeMM: stickerSizeMM,
                copiesPerCar: copiesPerCar
            )
            try data.write(to: url, options: [.atomic])
            statusMessage = "Foglio PDF scritto in \(url.lastPathComponent)."
        } catch {
            statusMessage = "Esportazione PDF non riuscita: \(error.localizedDescription)"
        }
    }

    private func savePanelURL(_ allowed: [UTType], suggested: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = allowed
        panel.nameFieldStringValue = suggested
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}