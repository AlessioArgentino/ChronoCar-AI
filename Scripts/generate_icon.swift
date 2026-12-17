// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

// Generates a racing-themed iconset (PNGs at all macOS icon sizes) for iconutil.
// Usage: swift Scripts/generate_icon.swift <output-iconset-dir>

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let iconSpecs: [(side: Int, name: String)] = [
    (16, "icon_16x16"),
    (32, "icon_16x16@2x"),
    (32, "icon_32x32"),
    (64, "icon_32x32@2x"),
    (128, "icon_128x128"),
    (256, "icon_128x128@2x"),
    (256, "icon_256x256"),
    (512, "icon_256x256@2x"),
    (512, "icon_512x512"),
    (1024, "icon_512x512@2x"),
]

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write("Usage: swift Scripts/generate_icon.swift <iconset-dir>\n".data(using: .utf8)!)
    exit(1)
}

let outputDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

for spec in iconSpecs {
    let image = drawIcon(side: spec.side)
    let url = outputDirectory.appendingPathComponent("\(spec.name).png")
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
        data,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        FileHandle.standardError.write("Failed to create image destination\n".data(using: .utf8)!)
        exit(1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    try data.write(to: url, options: [.atomic])
}

print("Iconset written to \(outputDirectory.path)")

/// Racing-themed icon: dark rounded tile, orange speed arc, checkered strip.
func drawIcon(side: Int) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bytesPerRow = side * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * side)
    guard let context = CGContext(
        data: &pixels,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to create CGContext for icon")
    }

    let inset = CGFloat(side) * 0.04
    let cornerRadius = CGFloat(side) * 0.22
    let tileRect = CGRect(x: inset, y: inset, width: CGFloat(side) - 2 * inset, height: CGFloat(side) - 2 * inset)

    // Tile background: vertical dark gradient clipped to the rounded square.
    context.saveGState()
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    context.addPath(tilePath)
    context.clip()
    // Two-color vertical ramp; nil locations = evenly spaced 0...1.
    guard let gradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.13, green: 0.13, blue: 0.16, alpha: 1.0),  // top-ish charcoal
            CGColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1.0),  // near-black
        ] as CFArray,
        locations: nil
    ) else {
        fatalError("Failed to create gradient for icon")
    }
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: CGFloat(side)),
        end: CGPoint(x: 0, y: 0),
        options: []
    )

    // Orange speed arc (speedometer sweep across the upper half).
    let arcCenter = CGPoint(x: CGFloat(side) / 2, y: CGFloat(side) * 0.42)
    let arcRadius = CGFloat(side) * 0.30
    context.addArc(center: arcCenter, radius: arcRadius, startAngle: .pi * 0.15, endAngle: .pi * 0.85, clockwise: false)
    context.setStrokeColor(red: 1.0, green: 0.42, blue: 0.0, alpha: 1.0)
    context.setLineWidth(CGFloat(side) * 0.085)
    context.setLineCap(.round)
    context.strokePath()

    // Checkered strip along the bottom of the tile.
    let squareSize = CGFloat(side) / 10.0
    let stripY = CGFloat(side) * 0.14
    let columns = Int((tileRect.width / squareSize).rounded())
    for column in 0..<columns {
        let isWhite = column % 2 == 0
        context.setFillColor(red: isWhite ? 0.95 : 0.25, green: isWhite ? 0.95 : 0.25, blue: isWhite ? 0.95 : 0.27, alpha: 1.0)
        context.fill(CGRect(
            x: tileRect.minX + CGFloat(column) * squareSize,
            y: stripY,
            width: squareSize,
            height: squareSize
        ))
    }
    context.restoreGState()

    guard let image = context.makeImage() else {
        fatalError("Failed to render icon")
    }
    return image
}