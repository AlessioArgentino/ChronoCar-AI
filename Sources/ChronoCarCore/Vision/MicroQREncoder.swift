// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreImage

public struct QRCodeMatrix: Equatable, Sendable {
    public let payload: String
    public let format: QRCodeFormat
    public let moduleCount: Int
    /// Row-major `moduleCount x moduleCount` grid (`true` = dark module, `false` = light module).
    public let modules: [[Bool]]

    public init(payload: String, format: QRCodeFormat, modules: [[Bool]]) {
        self.payload = payload
        self.format = format
        self.moduleCount = modules.count
        self.modules = modules
    }
}

public enum QREncodingError: Error, LocalizedError {
    case emptyPayload
    case payloadTooLongForMicroQR(String)
    case coreImageGenerationFailed
    case imageRenderFailed

    public var errorDescription: String? {
        switch self {
        case .emptyPayload:
            return "Il payload del codice QR non può essere vuoto."
        case .payloadTooLongForMicroQR(let payload):
            return "Payload '\(payload)' troppo lungo per Micro QR (max 10 cifre o 6 caratteri alfanumerici)."
        case .coreImageGenerationFailed:
            return "Impossibile generare il codice QR tramite CoreImage."
        case .imageRenderFailed:
            return "Impossibile renderizzare l'immagine del codice QR."
        }
    }
}

public enum MicroQREncoder {
    private static let alphanumericTable: [Character: Int] = {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:")
        var dict: [Character: Int] = [:]
        for (i, ch) in chars.enumerated() {
            dict[ch] = i
        }
        return dict
    }()

    // GF(256) log/antilog tables with primitive polynomial 0x11D
    private static let gfExp: [UInt8] = {
        var exp = [UInt8](repeating: 0, count: 512)
        var x = 1
        for i in 0..<255 {
            exp[i] = UInt8(x)
            exp[i + 255] = UInt8(x)
            x <<= 1
            if (x & 0x100) != 0 {
                x ^= 0x11D
            }
        }
        return exp
    }()

    private static let gfLog: [Int] = {
        var log = [Int](repeating: 0, count: 256)
        for i in 0..<255 {
            log[Int(gfExp[i])] = i
        }
        return log
    }()

    public static func encode(payload: String, format: QRCodeFormat) throws -> QRCodeMatrix {
        switch format {
        case .microQR:
            return try encodeMicroQR(payload: payload)
        case .compactStandardQR:
            return try encodeCompactStandardQR(payload: payload)
        }
    }

    /// Encodes payload into an ISO/IEC 18004 Micro QR M2-L (13x13) matrix (or M3-L 15x15 if needed).
    public static func encodeMicroQR(payload: String) throws -> QRCodeMatrix {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QREncodingError.emptyPayload }

        let upper = trimmed.uppercased()
        let isNumeric = upper.allSatisfy(\.isASCII) && upper.allSatisfy { $0 >= "0" && $0 <= "9" }
        let isAlphanumeric = upper.allSatisfy { alphanumericTable[$0] != nil }

        // Prefer M2-L (13x13, 40 data bits, 5 EC bytes) for crisp 1:43 roof tags
        if isNumeric && upper.count <= 10 {
            return try buildMicroQRM2L(payload: trimmed, encodedText: upper, isNumeric: true)
        }
        if isAlphanumeric && upper.count <= 6 {
            return try buildMicroQRM2L(payload: trimmed, encodedText: upper, isNumeric: false)
        }
        // Fallback to M3-L (15x15, 84 data bits, 6 EC bytes) if user provides longer ID
        if isNumeric && upper.count <= 18 {
            return try buildMicroQRM3L(payload: trimmed, encodedText: upper, mode: .numeric)
        }
        if isAlphanumeric && upper.count <= 11 {
            return try buildMicroQRM3L(payload: trimmed, encodedText: upper, mode: .alphanumeric)
        }
        if let utf8 = trimmed.data(using: .utf8), utf8.count <= 7 {
            return try buildMicroQRM3L(payload: trimmed, encodedText: trimmed, mode: .byte)
        }

        throw QREncodingError.payloadTooLongForMicroQR(payload)
    }

    /// Encodes payload into a standard Version 1 QR (21x21) via CoreImage CIQRCodeGenerator.
    public static func encodeCompactStandardQR(payload: String) throws -> QRCodeMatrix {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QREncodingError.emptyPayload }
        guard let data = trimmed.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw QREncodingError.coreImageGenerationFailed
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else {
            throw QREncodingError.coreImageGenerationFailed
        }

        let extent = outputImage.extent.integral
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, height > 0 else { throw QREncodingError.coreImageGenerationFailed }

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(outputImage, from: extent) else {
            throw QREncodingError.coreImageGenerationFailed
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let bmp = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw QREncodingError.coreImageGenerationFailed
        }
        bmp.interpolationQuality = .none
        bmp.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var grid = Array(repeating: Array(repeating: false, count: width), count: height)
        for r in 0..<height {
            for c in 0..<width {
                let offset = (r * width + c) * 4
                let luminance = Int(pixels[offset])
                grid[r][c] = luminance < 128
            }
        }
        // CoreImage CIQRCodeGenerator includes a 1-module white border; strip it so moduleCount is exact (e.g. 21x21).
        if height > 2 && width > 2 {
            let topBlank = grid[0].allSatisfy { !$0 }
            let bottomBlank = grid[height - 1].allSatisfy { !$0 }
            let leftBlank = grid.allSatisfy { !$0[0] }
            let rightBlank = grid.allSatisfy { !$0[width - 1] }
            if topBlank && bottomBlank && leftBlank && rightBlank {
                grid = (1..<(height - 1)).map { Array(grid[$0][1..<(width - 1)]) }
            }
        }
        return QRCodeMatrix(payload: trimmed, format: .compactStandardQR, modules: grid)
    }

    public static func renderCGImage(
        matrix: QRCodeMatrix,
        moduleSizePx: Int = 10,
        quietZoneModules: Int? = nil
    ) throws -> CGImage {
        let qz = quietZoneModules ?? (matrix.format == .microQR ? 2 : 4)
        let totalModules = matrix.moduleCount + qz * 2
        let sidePx = totalModules * max(1, moduleSizePx)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: sidePx,
            height: sidePx,
            bitsPerComponent: 8,
            bytesPerRow: sidePx,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw QREncodingError.imageRenderFailed
        }

        ctx.setShouldAntialias(false)
        ctx.setFillColor(gray: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: sidePx, height: sidePx))

        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        for r in 0..<matrix.moduleCount {
            for c in 0..<matrix.moduleCount {
                if matrix.modules[r][c] {
                    // Flip Y so row 0 is at the visual top
                    let x = (c + qz) * moduleSizePx
                    let y = (totalModules - 1 - (r + qz)) * moduleSizePx
                    ctx.fill(CGRect(x: x, y: y, width: moduleSizePx, height: moduleSizePx))
                }
            }
        }
        guard let image = ctx.makeImage() else {
            throw QREncodingError.imageRenderFailed
        }
        return image
    }

    public static func rotate(cgImage: CGImage, degrees: Double) throws -> CGImage {
        let normalized = ((degrees.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        if abs(normalized) < 0.01 { return cgImage }
        let ciImage = CIImage(cgImage: cgImage)
        let radians = -normalized * .pi / 180.0
        let rotated = ciImage.transformed(by: CGAffineTransform(rotationAngle: radians))
        let translated = rotated.transformed(by: CGAffineTransform(translationX: -rotated.extent.minX, y: -rotated.extent.minY))
        let context = CIContext()
        guard let out = context.createCGImage(translated, from: translated.extent.integral) else {
            throw QREncodingError.imageRenderFailed
        }
        return out
    }

    // MARK: - ISO/IEC 18004 Micro QR Implementation

    private enum M3Mode {
        case numeric
        case alphanumeric
        case byte
    }

    private static func buildMicroQRM2L(payload: String, encodedText: String, isNumeric: Bool) throws -> QRCodeMatrix {
        // M2-L: 13x13, symbolNumber = 1 (0b001), 5 data codewords (40 bits), 5 EC codewords
        var bits: [Int] = []
        if isNumeric {
            appendBits(&bits, value: 0, length: 1) // Numeric mode indicator (1 bit for M2)
            appendBits(&bits, value: encodedText.count, length: 4)
            appendNumericData(&bits, text: encodedText)
        } else {
            appendBits(&bits, value: 1, length: 1) // Alphanumeric mode indicator (1 bit for M2)
            appendBits(&bits, value: encodedText.count, length: 3)
            appendAlphanumericData(&bits, text: encodedText)
        }

        let dataBitCapacity = 40
        let terminatorLen = min(5, max(0, dataBitCapacity - bits.count))
        appendBits(&bits, value: 0, length: terminatorLen)
        while bits.count % 8 != 0 && bits.count < dataBitCapacity {
            bits.append(0)
        }
        let padBytes = [0xEC, 0x11]
        var padIndex = 0
        while bits.count < dataBitCapacity {
            appendBits(&bits, value: padBytes[padIndex % 2], length: 8)
            padIndex += 1
        }

        let dataCodewords = bitsToBytes(bits)
        let ecCodewords = reedSolomonEC(data: dataCodewords, ecCount: 5)
        let allStreamBits = bytesToBits(dataCodewords + ecCodewords)

        let grid = assembleMicroQRGrid(size: 13, symbolNumber: 1, streamBits: allStreamBits)
        return QRCodeMatrix(payload: payload, format: .microQR, modules: grid)
    }

    private static func buildMicroQRM3L(payload: String, encodedText: String, mode: M3Mode) throws -> QRCodeMatrix {
        // M3-L: 15x15, symbolNumber = 3 (0b011), 84 data bits (10.5 bytes), 6 EC codewords
        var bits: [Int] = []
        switch mode {
        case .numeric:
            appendBits(&bits, value: 0b00, length: 2)
            appendBits(&bits, value: encodedText.count, length: 5)
            appendNumericData(&bits, text: encodedText)
        case .alphanumeric:
            appendBits(&bits, value: 0b01, length: 2)
            appendBits(&bits, value: encodedText.count, length: 4)
            appendAlphanumericData(&bits, text: encodedText)
        case .byte:
            let utf8 = Array(encodedText.utf8)
            appendBits(&bits, value: 0b10, length: 2)
            appendBits(&bits, value: utf8.count, length: 4)
            for b in utf8 {
                appendBits(&bits, value: Int(b), length: 8)
            }
        }

        let dataBitCapacity = 84
        let terminatorLen = min(7, max(0, dataBitCapacity - bits.count))
        appendBits(&bits, value: 0, length: terminatorLen)
        while bits.count % 8 != 0 && bits.count < dataBitCapacity {
            bits.append(0)
        }
        // Pad full bytes up to 80 bits, then final 4-bit half codeword = 0000
        let padBytes = [0xEC, 0x11]
        var padIndex = 0
        while bits.count + 8 <= 80 {
            appendBits(&bits, value: padBytes[padIndex % 2], length: 8)
            padIndex += 1
        }
        while bits.count < dataBitCapacity {
            bits.append(0)
        }

        // For RS ECC on M3-L, the 11th codeword has its 4 bits in the upper nibble (bits << 4)
        var paddedForRS = bits
        while paddedForRS.count < 88 {
            paddedForRS.append(0)
        }
        let dataCodewords = bitsToBytes(paddedForRS)
        let ecCodewords = reedSolomonEC(data: dataCodewords, ecCount: 6)
        // Stream bits: exact 84 data bits + 48 EC bits = 132 bits
        let allStreamBits = Array(bits.prefix(84)) + bytesToBits(ecCodewords)

        let grid = assembleMicroQRGrid(size: 15, symbolNumber: 3, streamBits: allStreamBits)
        return QRCodeMatrix(payload: payload, format: .microQR, modules: grid)
    }

    private static func assembleMicroQRGrid(size: Int, symbolNumber: Int, streamBits: [Int]) -> [[Bool]] {
        var base = Array(repeating: Array(repeating: false, count: size), count: size)
        var reserved = Array(repeating: Array(repeating: false, count: size), count: size)

        // 1. Finder pattern (7x7 at 0,0) + separator (row 7 / col 7)
        for r in 0..<8 {
            for c in 0..<8 {
                reserved[r][c] = true
                if r < 7 && c < 7 {
                    let isBorder = r == 0 || r == 6 || c == 0 || c == 6
                    let isInner = r >= 2 && r <= 4 && c >= 2 && c <= 4
                    base[r][c] = isBorder || isInner
                } else {
                    base[r][c] = false
                }
            }
        }

        // 2. Timing patterns at row 0 (cols 8..<size) and col 0 (rows 8..<size)
        for i in 8..<size {
            let dark = (i % 2) == 0
            base[0][i] = dark
            reserved[0][i] = true
            base[i][0] = dark
            reserved[i][0] = true
        }

        // 3. Reserve format info cells
        for col in 1...8 { reserved[8][col] = true }
        for row in 1...8 { reserved[row][8] = true }

        // 4. Zigzag place data+EC bits across column pairs from size-1 down to 1
        var bitIdx = 0
        var col = size - 1
        var goingUp = true
        while col > 0 {
            let rowSequence: [Int] = goingUp ? Array((1..<size).reversed()) : Array(1..<size)
            for row in rowSequence {
                for dc in 0...1 {
                    let c = col - dc
                    if c >= 1 && !reserved[row][c] {
                        let bit = bitIdx < streamBits.count ? (streamBits[bitIdx] == 1) : false
                        base[row][c] = bit
                        bitIdx += 1
                    }
                }
            }
            col -= 2
            goingUp.toggle()
        }

        // 5. Try all 4 Micro QR masks and pick highest edge score
        var bestScore = -1
        var bestGrid = base

        for maskIndex in 0..<4 {
            var candidate = base
            for r in 1..<size {
                for c in 1..<size where !reserved[r][c] {
                    if shouldInvert(mask: maskIndex, row: r, col: c) {
                        candidate[r][c].toggle()
                    }
                }
            }
            applyFormatInfo(to: &candidate, symbolNumber: symbolNumber, maskIndex: maskIndex)
            let score = evaluateMicroQRMaskScore(grid: candidate, size: size)
            if score > bestScore {
                bestScore = score
                bestGrid = candidate
            }
        }

        return bestGrid
    }

    private static func shouldInvert(mask: Int, row r: Int, col c: Int) -> Bool {
        switch mask {
        case 0: return r % 2 == 0
        case 1: return ((r / 2) + (c / 3)) % 2 == 0
        case 2: return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
        default: return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0
        }
    }

    private static func applyFormatInfo(to grid: inout [[Bool]], symbolNumber: Int, maskIndex: Int) {
        let data5 = ((symbolNumber & 0b111) << 2) | (maskIndex & 0b11)
        var rem = data5 << 10
        let gen = 0x537 // x^10 + x^8 + x^5 + x^4 + x^2 + x + 1
        for shift in stride(from: 4, through: 0, by: -1) {
            if (rem & (1 << (shift + 10))) != 0 {
                rem ^= (gen << shift)
            }
        }
        let format15 = ((data5 << 10) | rem) ^ 0x4445

        // Bit 14 (MSB) at (8,1) .. Bit 7 at (8,8) .. Bit 0 (LSB) at (1,8)
        let coords: [(Int, Int)] = [
            (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 6), (8, 7), (8, 8),
            (7, 8), (6, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8)
        ]
        for (idx, pos) in coords.enumerated() {
            let bitPos = 14 - idx
            grid[pos.0][pos.1] = ((format15 >> bitPos) & 1) == 1
        }
    }

    private static func evaluateMicroQRMaskScore(grid: [[Bool]], size: Int) -> Int {
        var sum1 = 0
        var sum2 = 0
        for i in 1..<size {
            if grid[i][size - 1] { sum1 += 1 }
            if grid[size - 1][i] { sum2 += 1 }
        }
        return min(sum1, sum2) * 16 + max(sum1, sum2)
    }

    // MARK: - Bit & Reed-Solomon Helpers

    private static func appendBits(_ bits: inout [Int], value: Int, length: Int) {
        guard length > 0 else { return }
        for shift in stride(from: length - 1, through: 0, by: -1) {
            bits.append((value >> shift) & 1)
        }
    }

    private static func appendNumericData(_ bits: inout [Int], text: String) {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let remaining = chars.count - i
            if remaining >= 3 {
                let val = Int(String(chars[i..<(i + 3)])) ?? 0
                appendBits(&bits, value: val, length: 10)
                i += 3
            } else if remaining == 2 {
                let val = Int(String(chars[i..<(i + 2)])) ?? 0
                appendBits(&bits, value: val, length: 7)
                i += 2
            } else {
                let val = Int(String(chars[i..<(i + 1)])) ?? 0
                appendBits(&bits, value: val, length: 4)
                i += 1
            }
        }
    }

    private static func appendAlphanumericData(_ bits: inout [Int], text: String) {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count {
                let a = alphanumericTable[chars[i]] ?? 0
                let b = alphanumericTable[chars[i + 1]] ?? 0
                appendBits(&bits, value: a * 45 + b, length: 11)
                i += 2
            } else {
                let a = alphanumericTable[chars[i]] ?? 0
                appendBits(&bits, value: a, length: 6)
                i += 1
            }
        }
    }

    private static func bitsToBytes(_ bits: [Int]) -> [UInt8] {
        var bytes: [UInt8] = []
        var i = 0
        while i < bits.count {
            var val: UInt8 = 0
            for b in 0..<8 {
                val <<= 1
                if i + b < bits.count && bits[i + b] == 1 {
                    val |= 1
                }
            }
            bytes.append(val)
            i += 8
        }
        return bytes
    }

    private static func bytesToBits(_ bytes: [UInt8]) -> [Int] {
        var bits: [Int] = []
        bits.reserveCapacity(bytes.count * 8)
        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                bits.append(Int((byte >> shift) & 1))
            }
        }
        return bits
    }

    private static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        return gfExp[gfLog[Int(a)] + gfLog[Int(b)]]
    }

    private static func rsGeneratorPolynomial(ecCount: Int) -> [UInt8] {
        var poly: [UInt8] = [1]
        for i in 0..<ecCount {
            let root = gfExp[i]
            var next = [UInt8](repeating: 0, count: poly.count + 1)
            for j in 0..<poly.count {
                next[j] ^= poly[j]
                next[j + 1] ^= gfMul(poly[j], root)
            }
            poly = next
        }
        return poly
    }

    private static func reedSolomonEC(data: [UInt8], ecCount: Int) -> [UInt8] {
        let gen = rsGeneratorPolynomial(ecCount: ecCount)
        var remainder = [UInt8](repeating: 0, count: ecCount)
        for byte in data {
            let factor = byte ^ remainder[0]
            remainder.removeFirst()
            remainder.append(0)
            for j in 0..<ecCount {
                remainder[j] ^= gfMul(gen[j + 1], factor)
            }
        }
        return remainder
    }
}
