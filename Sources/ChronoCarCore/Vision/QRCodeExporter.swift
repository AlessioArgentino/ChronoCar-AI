// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

public enum QRCodeExporter {
    public static func exportPNG(
        car: CarProfile,
        format: QRCodeFormat,
        targetSizeMM: Double = 16.0,
        dpi: Double = 300.0
    ) throws -> Data {
        let matrix = try MicroQREncoder.encode(payload: car.qrPayload, format: format)
        let qz = format == .microQR ? 2 : 4
        let totalModules = matrix.moduleCount + qz * 2
        let targetInches = max(0.2, targetSizeMM / 25.4)
        let targetPixels = max(totalModules * 4, Int(round(targetInches * dpi)))
        let moduleSizePx = max(4, targetPixels / totalModules)

        let cgImage = try MicroQREncoder.renderCGImage(
            matrix: matrix,
            moduleSizePx: moduleSizePx,
            quietZoneModules: qz
        )

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw QREncodingError.imageRenderFailed
        }

        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]
        CGImageDestinationAddImage(dest, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw QREncodingError.imageRenderFailed
        }
        return mutableData as Data
    }

    public static func exportSVG(
        car: CarProfile,
        format: QRCodeFormat,
        targetSizeMM: Double = 16.0
    ) throws -> String {
        let matrix = try MicroQREncoder.encode(payload: car.qrPayload, format: format)
        let qz = format == .microQR ? 2 : 4
        let total = matrix.moduleCount + qz * 2
        let sizeStr = abs(targetSizeMM.rounded() - targetSizeMM) < 0.01
            ? "\(Int(targetSizeMM.rounded()))"
            : String(format: "%.1f", targetSizeMM)

        var rects: [String] = []
        for r in 0..<matrix.moduleCount {
            for c in 0..<matrix.moduleCount where matrix.modules[r][c] {
                rects.append(#"<rect x="\#(c + qz)" y="\#(r + qz)" width="1" height="1"/>"#)
            }
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(sizeStr)mm" height="\(sizeStr)mm" viewBox="0 0 \(total) \(total)" shape-rendering="crispEdges">
          <title>ChronoCar #\(car.carNumber) (\(car.qrPayload))</title>
          <rect width="\(total)" height="\(total)" fill="#FFFFFF"/>
          <g fill="#000000">
            \(rects.joined(separator: "\n    "))
          </g>
        </svg>
        """
    }

    /// Exports an A4 (210x297 mm) printable sticker sheet PDF with exact millimeter sizing and cut marks.
    public static func exportA4StickerSheetPDF(
        cars: [CarProfile],
        format: QRCodeFormat,
        stickerSizeMM: Double = 16.0,
        copiesPerCar: Int = 4
    ) throws -> Data {
        let mmToPt: Double = 72.0 / 25.4
        let pageWidthPt = 210.0 * mmToPt
        let pageHeightPt = 297.0 * mmToPt
        var mediaBox = CGRect(x: 0, y: 0, width: pageWidthPt, height: pageHeightPt)

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw QREncodingError.imageRenderFailed
        }

        let clampedStickerMM = min(35.0, max(10.0, stickerSizeMM))
        let stickerPt = clampedStickerMM * mmToPt
        let cellPaddingPt = 6.0 * mmToPt
        let labelHeightPt = 4.5 * mmToPt
        let cellWidthPt = stickerPt + cellPaddingPt
        let cellHeightPt = stickerPt + labelHeightPt + cellPaddingPt
        let marginPt = 14.0 * mmToPt
        let headerPt = 18.0 * mmToPt

        let usableW = pageWidthPt - marginPt * 2
        let cols = max(1, Int(floor(usableW / cellWidthPt)))

        struct StickerItem {
            let car: CarProfile
            let matrix: QRCodeMatrix
        }

        var items: [StickerItem] = []
        for car in cars.filter(\.isEnabled) {
            let matrix = try MicroQREncoder.encode(payload: car.qrPayload, format: format)
            for _ in 0..<max(1, copiesPerCar) {
                items.append(StickerItem(car: car, matrix: matrix))
            }
        }
        if items.isEmpty, let first = cars.first {
            let matrix = try MicroQREncoder.encode(payload: first.qrPayload, format: format)
            items.append(StickerItem(car: first, matrix: matrix))
        }

        var idx = 0
        let qz = format == .microQR ? 2 : 4

        while idx < items.count {
            ctx.beginPDFPage(nil)

            // Header bar
            drawText(
                "ChronoCar 1:43 — Foglio Adesivi \(format.displayName) (\(Int(round(clampedStickerMM)))×\(Int(round(clampedStickerMM))) mm)",
                at: CGPoint(x: marginPt, y: pageHeightPt - marginPt - 10),
                fontSize: 11,
                bold: true,
                in: ctx
            )
            drawText(
                "Stampa al 100% (scala reale, senza adattamento pagina) e ritaglia lungo i bordi tratteggiati.",
                at: CGPoint(x: marginPt, y: pageHeightPt - marginPt - 24),
                fontSize: 8.5,
                bold: false,
                in: ctx
            )

            var yCursor = pageHeightPt - marginPt - headerPt - cellHeightPt
            while yCursor >= marginPt && idx < items.count {
                for col in 0..<cols {
                    guard idx < items.count else { break }
                    let item = items[idx]
                    idx += 1

                    let xOrigin = marginPt + Double(col) * cellWidthPt
                    let cellRect = CGRect(x: xOrigin, y: yCursor, width: cellWidthPt, height: cellHeightPt)

                    // Light cut guide box
                    ctx.saveGState()
                    ctx.setStrokeColor(gray: 0.72, alpha: 1.0)
                    ctx.setLineWidth(0.5)
                    ctx.setLineDash(phase: 0, lengths: [2, 2])
                    ctx.stroke(cellRect)
                    ctx.restoreGState()

                    // White sticker background + crisp QR modules
                    let qrX = xOrigin + cellPaddingPt * 0.5
                    let qrY = yCursor + labelHeightPt + cellPaddingPt * 0.5
                    let totalModules = Double(item.matrix.moduleCount + qz * 2)
                    let modPt = stickerPt / totalModules

                    ctx.setFillColor(gray: 1.0, alpha: 1.0)
                    ctx.fill(CGRect(x: qrX, y: qrY, width: stickerPt, height: stickerPt))

                    ctx.setFillColor(gray: 0.0, alpha: 1.0)
                    for r in 0..<item.matrix.moduleCount {
                        for c in 0..<item.matrix.moduleCount where item.matrix.modules[r][c] {
                            let mx = qrX + Double(c + qz) * modPt
                            let my = qrY + Double(totalModules - 1 - Double(r + qz)) * modPt
                            ctx.fill(CGRect(x: mx, y: my, width: modPt + 0.05, height: modPt + 0.05))
                        }
                    }

                    // Car number + payload caption under sticker
                    drawText(
                        "#\(item.car.carNumber) [\(item.car.qrPayload)]",
                        at: CGPoint(x: qrX, y: yCursor + 3),
                        fontSize: 7.5,
                        bold: true,
                        in: ctx
                    )
                }
                yCursor -= cellHeightPt
            }

            ctx.endPDFPage()
        }

        ctx.closePDF()
        return pdfData as Data
    }

    private static func drawText(_ text: String, at point: CGPoint, fontSize: CGFloat, bold: Bool, in ctx: CGContext) {
        let fontName = bold ? "Helvetica-Bold" as CFString : "Helvetica" as CFString
        let font = CTFontCreateWithName(fontName, fontSize, nil)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: CGColor(gray: 0.1, alpha: 1.0)
        ]
        let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.saveGState()
        ctx.textPosition = point
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
