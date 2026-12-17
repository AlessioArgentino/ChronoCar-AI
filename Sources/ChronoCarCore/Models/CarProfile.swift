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

/// Robust multi-sample color profile for a car, collected by dragging a box around
/// the bodywork. Samples are stored in HSV (for compatibility/UI) and converted to
/// Lab on demand for lighting-tolerant matching and automatic tolerance sizing.
public struct CarColorProfile: Codable, Equatable, Sendable, Hashable {
    public var primarySamples: [HSVColor]
    public var secondarySamples: [HSVColor]
    /// Number of calibration drags merged into this profile.
    public var passes: Int

    public init(primarySamples: [HSVColor] = [], secondarySamples: [HSVColor] = [], passes: Int = 0) {
        self.primarySamples = primarySamples
        self.secondarySamples = secondarySamples
        self.passes = passes
    }

    public var isEmpty: Bool { primarySamples.isEmpty && secondarySamples.isEmpty }

    public var primaryColor: HSVColor? {
        Self.robustHSV(from: primarySamples)
    }

    public var secondaryColor: HSVColor? {
        Self.robustHSV(from: secondarySamples)
    }

    /// 80th percentile Lab distance of the primary samples from their median:
    /// a measure of how noisy/mixed the calibration sample was.
    public var spreadLab: Double {
        guard primarySamples.count > 1 else { return 0 }
        let labs = primarySamples.map { ColorMath.lab(from: $0) }
        let medianL = Self.median(labs.map(\.l))
        let medianA = Self.median(labs.map(\.a))
        let medianB = Self.median(labs.map(\.b))
        let center = LabColor(l: medianL, a: medianA, b: medianB)
        let distances = labs.map { ColorMath.deltaE($0, center) }.sorted()
        let idx = min(distances.count - 1, Int(Double(distances.count - 1) * 0.8))
        return distances[idx]
    }

    /// Merges another sampling pass, keeping a bounded reservoir of the most recent samples.
    public mutating func merge(_ other: CarColorProfile, maxPrimary: Int = 48, maxSecondary: Int = 32) {
        guard !other.isEmpty else { return }
        primarySamples.append(contentsOf: other.primarySamples)
        if primarySamples.count > maxPrimary {
            primarySamples.removeFirst(primarySamples.count - maxPrimary)
        }
        if !other.secondarySamples.isEmpty {
            secondarySamples.append(contentsOf: other.secondarySamples)
            if secondarySamples.count > maxSecondary {
                secondarySamples.removeFirst(secondarySamples.count - maxSecondary)
            }
        }
        passes += max(1, other.passes)
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Circularly averaged hue (saturation-weighted) with median saturation/value.
    /// Falls back to achromatic hue 0 when the samples are grey/white/black.
    static func robustHSV(from samples: [HSVColor]) -> HSVColor? {
        guard !samples.isEmpty else { return nil }
        var sinSum = 0.0
        var cosSum = 0.0
        var sats: [Double] = []
        var vals: [Double] = []
        sats.reserveCapacity(samples.count)
        vals.reserveCapacity(samples.count)
        for hsv in samples {
            let rad = hsv.hue * .pi / 180.0
            let w = max(0.05, hsv.saturation)
            sinSum += sin(rad) * w
            cosSum += cos(rad) * w
            sats.append(hsv.saturation)
            vals.append(hsv.value)
        }
        sats.sort()
        vals.sort()
        let medianS = sats[sats.count / 2]
        let medianV = vals[vals.count / 2]
        var meanHue = atan2(sinSum, cosSum) * 180.0 / .pi
        if meanHue < 0 { meanHue += 360.0 }
        if medianS < 0.12 { meanHue = 0 }
        return HSVColor(hue: meanHue, saturation: medianS, value: medianV)
    }
}

/// Result of one guided calibration pass: the sampled colors, optional secondary
/// color and Vision FeaturePrint embedding (computed over the whole dragged box).
public struct CarCalibrationSample: Equatable, Sendable {
    public let sample: CarRegionSample
    public let profile: CarColorProfile

    public init(sample: CarRegionSample, profile: CarColorProfile) {
        self.sample = sample
        self.profile = profile
    }
}

public struct CarProfile: Identifiable, Codable, Equatable, Sendable, Hashable {
    public var id: UUID
    public var carNumber: Int
    public var name: String
    public var driverName: String
    public var calibratedColor: HSVColor
    public var secondaryColor: HSVColor?
    public var appearanceSamplesData: [Data]
    public var qrPayload: String
    public var isEnabled: Bool
    /// Multi-sample colour statistics collected via the guided calibration box.
    public var colorProfile: CarColorProfile?

    public var hasVisualModel: Bool {
        !appearanceSamplesData.isEmpty
    }

    public init(
        id: UUID = UUID(),
        carNumber: Int,
        name: String,
        driverName: String = "",
        calibratedColor: HSVColor,
        secondaryColor: HSVColor? = nil,
        appearanceSamplesData: [Data] = [],
        qrPayload: String,
        isEnabled: Bool = true,
        colorProfile: CarColorProfile? = nil
    ) {
        self.id = id
        self.carNumber = carNumber
        self.name = name
        self.driverName = driverName
        self.calibratedColor = calibratedColor
        self.secondaryColor = secondaryColor
        self.appearanceSamplesData = appearanceSamplesData
        self.qrPayload = qrPayload
        self.isEnabled = isEnabled
        self.colorProfile = colorProfile
    }

    private enum CodingKeys: String, CodingKey {
        case id, carNumber, name, driverName, calibratedColor, secondaryColor, appearanceSamplesData, qrPayload, isEnabled, colorProfile
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        carNumber = try container.decode(Int.self, forKey: .carNumber)
        name = try container.decode(String.self, forKey: .name)
        driverName = try container.decodeIfPresent(String.self, forKey: .driverName) ?? ""
        calibratedColor = try container.decode(HSVColor.self, forKey: .calibratedColor)
        secondaryColor = try container.decodeIfPresent(HSVColor.self, forKey: .secondaryColor)
        appearanceSamplesData = try container.decodeIfPresent([Data].self, forKey: .appearanceSamplesData) ?? []
        qrPayload = try container.decode(String.self, forKey: .qrPayload)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        colorProfile = try container.decodeIfPresent(CarColorProfile.self, forKey: .colorProfile)
    }

    /// Provides 8 high-contrast default 1:43 RC car profiles with well-separated hues.
    public static func defaultRoster(activeCount: Int = 2) -> [CarProfile] {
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
            let deterministicID = UUID(uuidString: "00000000-0000-0000-0000-00000000000\(number)") ?? UUID()
            return CarProfile(
                id: deterministicID,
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
