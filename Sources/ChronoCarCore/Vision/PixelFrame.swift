// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation
import CoreGraphics
import CoreVideo
import CoreImage

public enum PixelFrameError: Error {
    case unsupportedPixelFormat
    case bufferAccessFailed
}

/// Persisted track background reference: a downscaled RGBA snapshot of the empty
/// track together with its dimensions and the source camera/simulator ID.
public struct StoredBackgroundReference: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let rgba: Data
    public let cameraID: String?
    public let originalWidth: Int
    public let originalHeight: Int

    public init?(
        frame: PixelFrame,
        maxDimension: Int = 320,
        cameraID: String?
    ) {
        guard frame.width > 0, frame.height > 0, let bytes = frame.rgbaBytes() else { return nil }
        let maxSide = max(frame.width, frame.height)
        let targetMax = max(32, min(maxDimension, maxSide))
        let scale = Double(targetMax) / Double(maxSide)
        let tw = max(1, Int((Double(frame.width) * min(1.0, scale)).rounded()))
        let th = max(1, Int((Double(frame.height) * min(1.0, scale)).rounded()))

        var stored = bytes
        if tw != frame.width || th != frame.height {
            let cs = CGColorSpaceCreateDeviceRGB()
            let src = bytes
            let srcProvider = CGDataProvider(data: Data(src) as CFData)
            guard let provider = srcProvider,
                  let cg = CGImage(
                      width: frame.width,
                      height: frame.height,
                      bitsPerComponent: 8,
                      bitsPerPixel: 32,
                      bytesPerRow: frame.width * 4,
                      space: cs,
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                      provider: provider,
                      decode: nil,
                      shouldInterpolate: false,
                      intent: .defaultIntent
                  ),
                  let dstCtx = CGContext(
                      data: &stored,
                      width: tw,
                      height: th,
                      bitsPerComponent: 8,
                      bytesPerRow: tw * 4,
                      space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            _ = src
            dstCtx.interpolationQuality = .medium
            dstCtx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
            stored = Array(stored.prefix(tw * th * 4))
        } else {
            // Ensure alpha is fully opaque and keep exact dimensions.
            for i in stride(from: 3, to: stored.count, by: 4) {
                stored[i] = 255
            }
        }
        self.width = tw
        self.height = th
        self.rgba = Data(stored)
        self.cameraID = cameraID
        self.originalWidth = frame.width
        self.originalHeight = frame.height
    }

    public var pixelFrame: PixelFrame? {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        return PixelFrame(rgba: [UInt8](rgba), width: width, height: height)
    }
}

/// Provides unified read access to BGRA/RGBA pixel bytes from either a live `CVPixelBuffer` or a `CGImage`.
public struct PixelFrame: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let isBGRA: Bool
    public let cgImage: CGImage?
    public let pixelBuffer: CVPixelBuffer?

    private let ownedRGBA: [UInt8]?

    public init(cgImage: CGImage) {
        self.width = cgImage.width
        self.height = cgImage.height
        self.cgImage = cgImage
        self.pixelBuffer = nil
        self.isBGRA = false
        let bpr = cgImage.width * 4
        self.bytesPerRow = bpr
        var data = [UInt8](repeating: 0, count: bpr * cgImage.height)
        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: &data,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        }
        self.ownedRGBA = data
    }

    public init(rgba: [UInt8], width: Int, height: Int) {
        let w = max(0, width)
        let h = max(0, height)
        self.width = w
        self.height = h
        self.bytesPerRow = w * 4
        self.isBGRA = false
        self.cgImage = nil
        self.pixelBuffer = nil
        let expected = w * h * 4
        if rgba.count == expected {
            self.ownedRGBA = rgba
        } else {
            var padded = [UInt8](repeating: 0, count: max(0, expected))
            let copyCount = min(expected, rgba.count)
            if copyCount > 0 { padded.replaceSubrange(0..<copyCount, with: rgba[0..<copyCount]) }
            self.ownedRGBA = padded
        }
    }

    public init(pixelBuffer: CVPixelBuffer) {
        self.width = CVPixelBufferGetWidth(pixelBuffer)
        self.height = CVPixelBufferGetHeight(pixelBuffer)
        self.bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let fmt = CVPixelBufferGetPixelFormatType(pixelBuffer)
        self.isBGRA = (fmt == kCVPixelFormatType_32BGRA)
        self.pixelBuffer = pixelBuffer
        self.cgImage = nil
        self.ownedRGBA = nil
    }

    public func withUnsafeBytes<T>(_ body: (_ baseAddress: UnsafePointer<UInt8>, _ bytesPerRow: Int, _ isBGRA: Bool) -> T) -> T? {
        if let ownedRGBA {
            return ownedRGBA.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return nil }
                return body(base, bytesPerRow, false)
            }
        }
        guard let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let raw = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let ptr = raw.assumingMemoryBound(to: UInt8.self)
        return body(ptr, CVPixelBufferGetBytesPerRow(pixelBuffer), isBGRA)
    }

    public func makeCIImage() -> CIImage? {
        if let pixelBuffer {
            return CIImage(cvPixelBuffer: pixelBuffer)
        }
        if let cgImage {
            return CIImage(cgImage: cgImage)
        }
        return nil
    }

    /// Returns a tightly packed RGBA8888 copy of the frame pixels.
    public func rgbaBytes() -> [UInt8]? {
        if let ownedRGBA { return ownedRGBA }
        return withUnsafeBytes { ptr, bpr, isBGRA in
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let row = ptr + y * bpr
                let dst = y * width * 4
                for x in 0..<width {
                    let off = x * 4
                    let d = dst + off
                    if isBGRA {
                        out[d] = row[off + 2]
                        out[d + 1] = row[off + 1]
                        out[d + 2] = row[off]
                        out[d + 3] = 255
                    } else {
                        out[d] = row[off]
                        out[d + 1] = row[off + 1]
                        out[d + 2] = row[off + 2]
                        out[d + 3] = 255
                    }
                }
            }
            return out
        }
    }

    /// Box-filtered downscale used for background references and light-weight
    /// previews, avoiding a full-resolution CoreGraphics redraw per captured frame.
    public func downscaled(maxDimension: Int) -> PixelFrame? {
        guard width > 0, height > 0 else { return nil }
        let maxSide = max(width, height)
        let targetMax = max(16, min(maxDimension, maxSide))
        if targetMax >= maxSide {
            guard let bytes = rgbaBytes() else { return nil }
            return PixelFrame(rgba: bytes, width: width, height: height)
        }
        let scale = Double(targetMax) / Double(maxSide)
        let tw = max(1, Int((Double(width) * scale).rounded()))
        let th = max(1, Int((Double(height) * scale).rounded()))
        var out = [UInt8](repeating: 255, count: tw * th * 4)
        let processed: Bool? = withUnsafeBytes { ptr, bpr, isBGRA in
            for y in 0..<th {
                let sy0 = (y * height) / th
                let sy1 = min(height, max(sy0 + 1, ((y + 1) * height) / th))
                for x in 0..<tw {
                    let sx0 = (x * width) / tw
                    let sx1 = min(width, max(sx0 + 1, ((x + 1) * width) / tw))
                    var sr = 0, sg = 0, sb = 0, n = 0
                    for sy in sy0..<sy1 {
                        let row = ptr + sy * bpr
                        for sx in sx0..<sx1 {
                            let off = sx * 4
                            if isBGRA {
                                sb += Int(row[off])
                                sg += Int(row[off + 1])
                                sr += Int(row[off + 2])
                            } else {
                                sr += Int(row[off])
                                sg += Int(row[off + 1])
                                sb += Int(row[off + 2])
                            }
                            n += 1
                        }
                    }
                    let d = (y * tw + x) * 4
                    if n > 0 {
                        out[d] = UInt8(sr / n)
                        out[d + 1] = UInt8(sg / n)
                        out[d + 2] = UInt8(sb / n)
                    } else {
                        out[d] = 0
                        out[d + 1] = 0
                        out[d + 2] = 0
                    }
                    out[d + 3] = 255
                }
            }
            return true
        }
        guard let processed, processed else { return nil }
        return PixelFrame(rgba: out, width: tw, height: th)
    }

    /// Materializes a CGImage (useful for thumbnails/eyedropper on camera pixel buffers).
    public func makeCGImage() -> CGImage? {
        if let cgImage { return cgImage }
        guard width > 0, height > 0, let bytes = rgbaBytes() else { return nil }
        var mutable = bytes
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &mutable,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        return ctx.makeImage()
    }

    /// Per-channel median across a burst of frames: removes moving cars/noise when
    /// capturing the empty-track background reference.
    public static func medianFrame(from frames: [PixelFrame]) -> PixelFrame? {
        guard let first = frames.first else { return nil }
        let w = first.width
        let h = first.height
        guard w > 0, h > 0 else { return nil }
        let valid = frames.filter { $0.width == w && $0.height == h }
        let buffers = valid.compactMap { $0.rgbaBytes() }
        guard let single = buffers.first else { return nil }
        let count = w * h * 4
        if buffers.count == 1 {
            return PixelFrame(rgba: single, width: w, height: h)
        }
        let n = buffers.count
        var out = [UInt8](repeating: 0, count: count)
        var vals = [UInt8](repeating: 0, count: n)
        for i in stride(from: 0, to: count, by: 4) {
            for c in 0..<3 {
                for f in 0..<n {
                    vals[f] = buffers[f][i + c]
                }
                vals.sort()
                out[i + c] = vals[n / 2]
            }
            out[i + 3] = 255
        }
        return PixelFrame(rgba: out, width: w, height: h)
    }
}
