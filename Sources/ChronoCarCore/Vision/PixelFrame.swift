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
}
