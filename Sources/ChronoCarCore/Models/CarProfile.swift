// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

public struct RGBColor: Codable, Equatable, Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
    }
}

public struct HSVColor: Codable, Equatable, Sendable, Hashable {
    /// Hue in degrees [0, 360)
    public var hue: Double
    /// Saturation in [0, 1]
    public var saturation: Double
    /// Brightness/Value in [0, 1]
    public var value: Double

    public init(hue: Double, saturation: Double, value: Double) {
        var normalizedHue = hue.truncatingRemainder(dividingBy: 360.0)
        if normalizedHue < 0 { normalizedHue += 360.0 }
        self.hue = normalizedHue
        self.saturation = min(1, max(0, saturation))
        self.value = min(1, max(0, value))
    }

    public init(red: Double, green: Double, blue: Double) {
        let r = min(1, max(0, red))
        let g = min(1, max(0, green))
        let b = min(1, max(0, blue))
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        var h: Double = 0
        if delta > 1e-6 {
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
        }
        if h < 0 { h += 360.0 }
        let s = maxC > 1e-6 ? (delta / maxC) : 0.0
        self.init(hue: h, saturation: s, value: maxC)
    }

    public var rgbComponents: RGBColor {
        let c = value * saturation
        let x = c * (1.0 - abs((hue / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = value - c

        let (r1, g1, b1): (Double, Double, Double)
        switch hue {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return RGBColor(red: r1 + m, green: g1 + m, blue: b1 + m)
    }

    public func hueDistance(to other: HSVColor) -> Double {
        let diff = abs(hue - other.hue)
        return min(diff, 360.0 - diff)
    }
}

public struct CarProfile: Identifiable, Codable, Equatable, Sendable, Hashable {
    public var id: UUID
    public var carNumber: Int
    public var name: String
    public var driverName: String
    public var calibratedColor: HSVColor
    public var qrPayload: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        carNumber: Int,
        name: String,
        driverName: String = "",
        calibratedColor: HSVColor,
        qrPayload: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.carNumber = carNumber
        self.name = name
        self.driverName = driverName
        self.calibratedColor = calibratedColor
        self.qrPayload = qrPayload
        self.isEnabled = isEnabled
    }

    /// Provides 8 high-contrast default 1:43 RC car profiles with well-separated hues.
    public static func defaultRoster(activeCount: Int = 6) -> [CarProfile] {
        let presets: [(String, HSVColor)] = [
            ("Rosso Corsa #1", HSVColor(hue: 4, saturation: 0.92, value: 0.92)),
            ("Blu Elettrico #2", HSVColor(hue: 215, saturation: 0.90, value: 0.92)),
            ("Giallo Modena #3", HSVColor(hue: 50, saturation: 0.95, value: 0.96)),
            ("Verde Lime #4", HSVColor(hue: 120, saturation: 0.88, value: 0.88)),
            ("Arancio Gulf #5", HSVColor(hue: 26, saturation: 0.95, value: 0.96)),
            ("Magenta Neon #6", HSVColor(hue: 312, saturation: 0.88, value: 0.92)),
            ("Ciano Ice #7", HSVColor(hue: 185, saturation: 0.88, value: 0.92)),
            ("Viola GT #8", HSVColor(hue: 268, saturation: 0.82, value: 0.88))
        ]
        return presets.enumerated().map { idx, preset in
            let number = idx + 1
            return CarProfile(
                carNumber: number,
                name: preset.0,
                driverName: "Pilota \(number)",
                calibratedColor: preset.1,
                qrPayload: "C\(number)",
                isEnabled: number <= activeCount
            )
        }
    }
}
