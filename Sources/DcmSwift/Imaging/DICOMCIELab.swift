import Foundation

/// A color as DICOM stores it in CIELab (PS3.3 C.10.7.1.1): L* from 0 to
/// 100 as 0 to 0xFFFF, a* and b* from -128 to 127 as 0 to 0xFFFF, under
/// the D50 illuminant of the ICC Profile Connection Space; as Recommended
/// Display CIELab Value (0062,000D) of a segment, or of a graphic.
public struct DICOMCIELab: Sendable, Equatable {
    public let l: Double
    public let a: Double
    public let b: Double

    /// The three scaled values as stored; nil unless there are three.
    public init?(scaled values: [Int]) {
        guard values.count == 3 else { return nil }
        l = Double(values[0]) / 65535 * 100
        a = Double(values[1]) / 65535 * 255 - 128
        b = Double(values[2]) / 65535 * 255 - 128
    }

    public init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    /// The CIELab color of an sRGB color, components from 0 to 1: the
    /// sRGB transfer function and primaries (IEC 61966-2-1), XYZ adapted
    /// from D65 to D50 by the Bradford transform, then CIELab under D50.
    public init(red: Double, green: Double, blue: Double) {
        func decode(_ value: Double) -> Double {
            let clipped = min(1, max(0, value))
            return clipped <= 0.04045 ? clipped / 12.92 : pow((clipped + 0.055) / 1.055, 2.4)
        }
        let r = decode(red), g = decode(green), b = decode(blue)
        let x65 = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b
        let y65 = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z65 = 0.0193339 * r + 0.1191920 * g + 0.9503041 * b
        // Bradford D65 to D50.
        let x = 1.0478112 * x65 + 0.0228866 * y65 - 0.0501270 * z65
        let y = 0.0295424 * x65 + 0.9904844 * y65 - 0.0170491 * z65
        let z = -0.0092345 * x65 + 0.0150436 * y65 + 0.7521316 * z65
        let epsilon = 216.0 / 24389, kappa = 24389.0 / 27
        func f(_ t: Double) -> Double { t > epsilon ? cbrt(t) : (kappa * t + 16) / 116 }
        let fx = f(x / 0.9642), fy = f(y), fz = f(z / 0.8249)
        self.init(l: min(100, max(0, 116 * fy - 16)), a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    /// The scaled values to store.
    public var scaled: [Int] {
        [Int((l / 100 * 65535).rounded()), Int(((a + 128) / 255 * 65535).rounded()), Int(((b + 128) / 255 * 65535).rounded())]
    }

    /// The color in sRGB, components from 0 to 1, clipped: CIELab D50 to
    /// XYZ, adapted to D65 by the Bradford transform, then the sRGB
    /// primaries and transfer function (IEC 61966-2-1).
    public var sRGB: (red: Double, green: Double, blue: Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        let epsilon = 216.0 / 24389, kappa = 24389.0 / 27
        func inverse(_ f: Double) -> Double { f * f * f > epsilon ? f * f * f : (116 * f - 16) / kappa }
        // D50 white of the ICC PCS.
        let x = inverse(fx) * 0.9642, y = (l > kappa * epsilon ? fy * fy * fy : l / kappa), z = inverse(fz) * 0.8249
        // Bradford D50 to D65.
        let x65 = 0.9555766 * x - 0.0230393 * y + 0.0631636 * z
        let y65 = -0.0282895 * x + 1.0099416 * y + 0.0210077 * z
        let z65 = 0.0122982 * x - 0.0204830 * y + 1.3299098 * z
        let linear = (3.2404542 * x65 - 1.5371385 * y65 - 0.4985314 * z65,
                      -0.9692660 * x65 + 1.8760108 * y65 + 0.0415560 * z65,
                      0.0556434 * x65 - 0.2040259 * y65 + 1.0572252 * z65)
        func encode(_ value: Double) -> Double {
            let clipped = min(1, max(0, value))
            return clipped <= 0.0031308 ? 12.92 * clipped : 1.055 * pow(clipped, 1 / 2.4) - 0.055
        }
        return (encode(linear.0), encode(linear.1), encode(linear.2))
    }
}

extension DICOMSegmentation.Segment {
    /// Its Recommended Display CIELab Value, if it has one.
    public var displayCIELab: DICOMCIELab? { displayColor.flatMap(DICOMCIELab.init(scaled:)) }
}
