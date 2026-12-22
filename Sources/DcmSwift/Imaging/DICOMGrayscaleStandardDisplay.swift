//
//  DICOMGrayscaleStandardDisplay.swift
//  DcmSwift
//
//  The Grayscale Standard Display Function (PS3.14): the luminance of each
//  Just-Noticeable Difference index, and the levels a display is driven at
//  so that P-Values, spread evenly over the indices it reaches, look evenly
//  spaced. The luminance of the display is what the caller declares: nothing
//  here measures a display nor calibrates one.
//

import Foundation

/// The Grayscale Standard Display Function (PS3.14 section 7).
public enum DICOMGrayscaleStandardDisplay {
    /// The JND indices the function is defined for.
    public static let indices: ClosedRange<Double> = 1...1023

    /// The luminance the function is defined for, in cd/m²: about 0.05 to 4000.
    public static let luminances: ClosedRange<Double> = luminance(atIndex: indices.lowerBound)...luminance(atIndex: indices.upperBound)

    /// The luminance of a JND index (PS3.14 equation 7-1).
    ///
    /// - Parameter index: A JND index, held within ``indices``.
    /// - Returns: The luminance, in cd/m².
    public static func luminance(atIndex index: Double) -> Double {
        let x = log(min(max(index, indices.lowerBound), indices.upperBound))
        // Horner's form of the two polynomials of ln(j).
        let numerator = -1.3011877 + x * (8.0242636e-2 + x * (1.3646699e-1 + x * (-2.5468404e-2 + x * 1.3635334e-3)))
        let denominator = 1 + x * (-2.5840191e-2 + x * (-1.0320229e-1 + x * (2.8745620e-2 + x * (-3.1978977e-3 + x * 1.2992634e-4))))
        return pow(10, numerator / denominator)
    }

    /// The JND index of a luminance: the inverse of ``luminance(atIndex:)`` itself, by bisection,
    /// so that an index and its luminance agree both ways; equation 7-2 of PS3.14 approaches it
    /// within a tenth of an index.
    ///
    /// - Parameter luminance: A luminance in cd/m², held within ``luminances``.
    /// - Returns: The JND index, not rounded.
    public static func index(atLuminance luminance: Double) -> Double {
        guard luminance > luminances.lowerBound else { return indices.lowerBound }
        guard luminance < luminances.upperBound else { return indices.upperBound }
        var low = indices.lowerBound, high = indices.upperBound
        for _ in 0..<50 {
            let middle = (low + high) / 2
            if self.luminance(atIndex: middle) < luminance { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    /// The level that drives a display for each P-Value, both over 8 bits: P-Values go evenly
    /// over the JND indices between the darkest and the brightest luminance of the display
    /// (PS3.14 section 7 and annex D), and each takes the level whose luminance is the nearest.
    ///
    /// - Parameters:
    ///   - minimum: The luminance of the display at its lowest level, ambient light included, in cd/m².
    ///   - maximum: Its luminance at its highest level, in cd/m².
    ///   - response: The luminance of each of the 256 levels, relative: 0 at the lowest, 1 at the highest,
    ///     never decreasing.
    /// - Returns: 256 levels, or `nil` when the luminances or the response cannot be those of a display.
    public static func levels(minimum: Double, maximum: Double, response: [Double]) -> [UInt8]? {
        guard minimum.isFinite, maximum.isFinite, minimum > 0, maximum > minimum,
              maximum > luminances.lowerBound, minimum < luminances.upperBound,
              response.count == 256, response.allSatisfy(\.isFinite),
              zip(response, response.dropFirst()).allSatisfy({ $0 <= $1 }),
              let first = response.first, let last = response.last, last > first else { return nil }
        let shown = response.map { minimum + (maximum - minimum) * ($0 - first) / (last - first) }
        let darkest = index(atLuminance: minimum), brightest = index(atLuminance: maximum)
        var level = 0
        return (0..<256).map { value in
            // The ends are those of the display, whatever its luminance: black and white stay so.
            if value == 0 { return 0 }
            if value == 255 { return 255 }
            let wanted = luminance(atIndex: darkest + (brightest - darkest) * Double(value) / 255)
            while level < 255, abs(shown[level + 1] - wanted) <= abs(shown[level] - wanted) { level += 1 }
            return UInt8(level)
        }
    }
}
