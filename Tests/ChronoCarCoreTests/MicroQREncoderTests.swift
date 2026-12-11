// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import Vision
import Testing
@testable import ChronoCarCore

@Suite("Micro QR & Compact QR Encoder")
struct MicroQREncoderTests {
    private func decodeWithVision(_ cgImage: CGImage) throws -> [(payload: String, symbology: VNBarcodeSymbology)] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.microQR, .qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { obs in
            guard let payload = obs.payloadStringValue else { return nil }
            return (payload, obs.symbology)
        }
    }

    @Test("Generates ISO Micro QR M2 13x13 matrix for all 8 car payloads and Vision decodes every one")
    func microQREncodingDecodedByVision() throws {
        for index in 1...8 {
            let payload = "C\(index)"
            let matrix = try MicroQREncoder.encodeMicroQR(payload: payload)
            #expect(matrix.moduleCount == 13)
            #expect(matrix.format == .microQR)

            let image = try MicroQREncoder.renderCGImage(matrix: matrix, moduleSizePx: 8, quietZoneModules: 2)
            let decoded = try decodeWithVision(image)
            #expect(decoded.count == 1, "Failed for payload \(payload)")
            #expect(decoded.first?.payload == payload)
            #expect(decoded.first?.symbology == .microQR)
        }
    }

    @Test("Vision decodes Micro QR M2 across 90/180/270 degree car orientations and small 4px modules")
    func microQRDecodedRotatedAndSmall() throws {
        let matrix = try MicroQREncoder.encodeMicroQR(payload: "C7")
        let baseImage = try MicroQREncoder.renderCGImage(matrix: matrix, moduleSizePx: 4, quietZoneModules: 2)
        for angle in [0.0, 90.0, 180.0, 270.0] {
            let rotated = try MicroQREncoder.rotate(cgImage: baseImage, degrees: angle)
            let decoded = try decodeWithVision(rotated)
            #expect(decoded.first?.payload == "C7", "Failed at rotation \(angle)")
        }
    }

    @Test("Generates Compact Standard QR v1 21x21 decoded by Vision")
    func compactStandardQREncodingDecodedByVision() throws {
        let matrix = try MicroQREncoder.encodeCompactStandardQR(payload: "C3")
        #expect(matrix.moduleCount == 21)
        #expect(matrix.format == .compactStandardQR)

        let image = try MicroQREncoder.renderCGImage(matrix: matrix, moduleSizePx: 6, quietZoneModules: 4)
        let decoded = try decodeWithVision(image)
        #expect(decoded.first?.payload == "C3")
        #expect(decoded.first?.symbology == .qr)
    }

    @Test("Exporters produce valid PNG, SVG, and printable A4 PDF sticker sheet")
    func exportersProduceValidOutputs() throws {
        let cars = CarProfile.defaultRoster(activeCount: 8)
        let pngData = try QRCodeExporter.exportPNG(car: cars[0], format: .microQR, targetSizeMM: 16, dpi: 300)
        #expect(pngData.count > 200)
        // PNG magic header
        #expect(Array(pngData.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])

        let svgString = try QRCodeExporter.exportSVG(car: cars[0], format: .microQR, targetSizeMM: 16)
        #expect(svgString.contains("<svg"))
        #expect(svgString.contains("16mm"))
        #expect(svgString.contains("<rect"))

        let pdfData = try QRCodeExporter.exportA4StickerSheetPDF(
            cars: cars,
            format: .microQR,
            stickerSizeMM: 16,
            copiesPerCar: 3
        )
        #expect(pdfData.count > 1000)
        // PDF magic header "%PDF"
        #expect(String(data: pdfData.prefix(4), encoding: .ascii) == "%PDF")
    }
}
