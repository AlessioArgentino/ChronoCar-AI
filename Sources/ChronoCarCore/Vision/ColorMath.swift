// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Perceptual CIE L*a*b* (D65) colour used for lighting-robust matching.
public struct LabColor: Equatable, Sendable, Hashable {
    public let l: Double
    public let a: Double
    public let b: Double

    public init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    /// Chroma magnitude in the a*b* plane (0 = neutral grey/white/black).
    public var chroma: Double { sqrt(a * a + b * b) }
}

/// Both the regular Lab colour and its luminance-normalised chromaticity.
/// The chromaticity coordinates (a*, b* computed at Y = 1) are invariant to
/// uniform exposure/shadow scaling, which makes matching robust to lighting.
public struct ColorSample: Sendable {
    public let lab: LabColor
    public let chromatic: LabColor

    public init(lab: LabColor, chromatic: LabColor) {
        self.lab = lab
        self.chromatic = chromatic
    }
}

/// Fast sRGB -> CIELAB conversion backed by a 48x48x48 lookup table so per-pixel
/// matching stays cheap enough for 60 fps feeds.
public enum ColorMath {
    private static let lutSize = 48

    private static let lut: [ColorSample] = {
        var table = [ColorSample](
            repeating: ColorSample(lab: LabColor(l: 0, a: 0, b: 0), chromatic: LabColor(l: 100, a: 0, b: 0)),
            count: lutSize * lutSize * lutSize
        )
        for r in 0..<lutSize {
            let rf = srgbToLinear(Double(r) / Double(lutSize - 1))
            for g in 0..<lutSize {
                let gf = srgbToLinear(Double(g) / Double(lutSize - 1))
                for b in 0..<lutSize {
                    let bf = srgbToLinear(Double(b) / Double(lutSize - 1))
                    let idx = (r * lutSize + g) * lutSize + b
                    table[idx] = makeSample(r: rf, g: gf, b: bf)
                }
            }
        }
        return table
    }()

    private static func lutIndex(red: Double, green: Double, blue: Double) -> Int {
        let r = Int((min(1, max(0, red)) * Double(lutSize - 1)).rounded())
        let g = Int((min(1, max(0, green)) * Double(lutSize - 1)).rounded())
        let b = Int((min(1, max(0, blue)) * Double(lutSize - 1)).rounded())
        return (r * lutSize + g) * lutSize + b
    }

    public static func sample(red: Double, green: Double, blue: Double) -> ColorSample {
        lut[lutIndex(red: red, green: green, blue: blue)]
    }

    public static func sample(from hsv: HSVColor) -> ColorSample {
        let rgb = hsv.rgbComponents
        return sample(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    public static func lab(red: Double, green: Double, blue: Double) -> LabColor {
        sample(red: red, green: green, blue: blue).lab
    }

    public static func lab(from hsv: HSVColor) -> LabColor {
        sample(from: hsv).lab
    }

    /// Luminance-normalised Lab chromaticity (a*, b* independent of exposure).
    public static func chromatic(red: Double, green: Double, blue: Double) -> LabColor {
        sample(red: red, green: green, blue: blue).chromatic
    }

    public static func chromatic(from hsv: HSVColor) -> LabColor {
        sample(from: hsv).chromatic
    }

    /// Euclidean distance in the exposure-invariant chromaticity plane.
    public static func chromaticDistance(_ x: LabColor, _ y: LabColor) -> Double {
        let da = x.a - y.a
        let db = x.b - y.b
        return sqrt(da * da + db * db)
    }

    /// Plain CIE76 distance.
    public static func deltaE(_ x: LabColor, _ y: LabColor) -> Double {
        let dl = x.l - y.l
        let da = x.a - y.a
        let db = x.b - y.b
        return sqrt(dl * dl + da * da + db * db)
    }

    /// Exposure-tolerant distance: lightness differences are down-weighted so a
    /// car seen in shadow/bright light keeps the same identity; hue/chroma dominates.
    public static func weightedDeltaE(_ x: LabColor, _ y: LabColor, lightnessWeight: Double = 0.42) -> Double {
        let dl = x.l - y.l
        let da = x.a - y.a
        let db = x.b - y.b
        return sqrt(lightnessWeight * dl * dl + da * da + db * db)
    }

    private static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func makeSample(r: Double, g: Double, b: Double) -> ColorSample {
        // sRGB D65 -> XYZ
        let x = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z = 0.0193339 * r + 0.1191920 * g + 0.9503041 * b

        // Normalise by D65 white point
        let xn = 0.95047
        let zn = 1.08883

        func f(_ t: Double) -> Double {
            t > 0.008856 ? cbrt(t) : (7.787 * t + 16.0 / 116.0)
        }

        let fx = f(x / xn)
        let fy = f(y)
        let fz = f(z / zn)
        let lab = LabColor(
            l: 116.0 * fy - 16.0,
            a: 500.0 * (fx - fy),
            b: 200.0 * (fy - fz)
        )

        // Chromaticity: divide out luminance Y so uniform shadow/exposure scaling
        // leaves the a*/b* coordinates unchanged.
        let chromatic: LabColor
        if y > 1e-5 {
            let cxn = (x / y) / xn
            let czn = (z / y) / zn
            let cfx = f(cxn)
            let cfz = f(czn)
            chromatic = LabColor(
                l: 100.0,
                a: 500.0 * (cfx - 1.0),
                b: 200.0 * (1.0 - cfz)
            )
        } else {
            chromatic = LabColor(l: 100.0, a: 0, b: 0)
        }
        return ColorSample(lab: lab, chromatic: chromatic)
    }
}
