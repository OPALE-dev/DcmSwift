//
//  DICOMDiffusionBValue.swift
//  DcmSwift
//
//  The diffusion b-value of an MR image of one frame: Diffusion b-value
//  (0018,9087, PS3.3 C.8.13.5.9) when the file gives it, else where the
//  vendors write it in their private elements (PS3.5 7.8), as dcm2niix and
//  GDCM read them, else the Sequence Name of a Siemens EPI. None of these
//  places but the first is normative: the source is given with the value.
//

import Foundation

/// The diffusion b-value of an image, in s/mm², and where it was read.
public struct DICOMDiffusionBValue: Sendable, Equatable {
    /// Where a b-value was read.
    public enum Source: String, Sendable, Equatable {
        /// Diffusion b-value (0018,9087).
        case standard
        /// B_value (0019,xx0C) of `SIEMENS MR HEADER`.
        case siemens
        /// The first value of (0043,xx39) of `GEMS_PARM_01`, less its multiple of 10⁹.
        case ge
        /// Diffusion B-Factor (2001,xx03) of `Philips Imaging DD 001`.
        case philips
        /// The `ep_b<N>` of Sequence Name (0018,0024), as Siemens names its diffusion EPI.
        case sequenceName
    }

    /// The b-value, in s/mm².
    public let value: Double
    /// Where it was read.
    public let source: Source

    /// Creates a b-value.
    /// - Parameters:
    ///   - value: the b-value, in s/mm².
    ///   - source: where it was read.
    public init(value: Double, source: Source) {
        self.value = value
        self.source = source
    }

    /// Reads the b-value of an image from the first place that gives one: the standard attribute, Siemens,
    /// GE and Philips private elements, then the Sequence Name.
    /// - Parameter dataSet: the data set of an image, its private elements read with their Private Creator.
    /// - Returns: nil when no place gives a finite b-value of zero or more.
    public init?(dataSet: DataSet) {
        let top = dataSet.datasetElements
        if let element = top.first(where: { $0.group == "0018" && $0.element.lowercased() == "9087" }),
           let value = Self.number(of: element, binary: .FD) {
            self.init(value: value, source: .standard)
        } else if let element = Self.privateElement(in: top, group: "0019", low: "0c", creator: "SIEMENS MR HEADER"),
                  let value = Self.number(of: element) {
            self.init(value: value, source: .siemens)
        } else if let element = Self.privateElement(in: top, group: "0043", low: "39", creator: "GEMS_PARM_01"),
                  let value = Self.number(of: element) {
            // The first value carries 10⁹ times a flag of the sequence on some versions.
            self.init(value: value.truncatingRemainder(dividingBy: 1_000_000_000), source: .ge)
        } else if let element = Self.privateElement(in: top, group: "2001", low: "03", creator: "Philips Imaging DD 001"),
                  let value = Self.number(of: element, binary: .FL) {
            self.init(value: value, source: .philips)
        } else if let name = top.first(where: { $0.group == "0018" && $0.element == "0024" }).flatMap(Self.text(of:)),
                  let value = Self.sequenceNameValue(name) {
            self.init(value: value, source: .sequenceName)
        } else {
            return nil
        }
    }

    /// The b-value a Siemens Sequence Name gives: `*ep_b800t`, `ep_b0`, `*ep_b1000#1`.
    /// - Parameter name: the Sequence Name (0018,0024).
    /// - Returns: nil when it holds no `ep_b` followed by digits.
    public static func sequenceNameValue(_ name: String) -> Double? {
        guard let range = name.range(of: "ep_b", options: .caseInsensitive) else { return nil }
        let digits = name[range.upperBound...].prefix(while: \.isASCII).prefix(while: \.isNumber)
        return digits.isEmpty ? nil : Double(digits)
    }

    /// The element of a block reserved by a Private Creator, by its group and low byte.
    private static func privateElement(in elements: [DataElement], group: String, low: String, creator: String) -> DataElement? {
        let wanted = creator.uppercased()
        return elements.first { element in
            element.group == group && element.tag.isPrivateDataElement && element.element.suffix(2).lowercased() == low
                && element.privateCreator?.trimmingCharacters(in: .whitespaces).uppercased() == wanted
        }
    }

    /// The first number of an element: its binary value when it has the VR given (or is OB or UN of its width),
    /// else its text.
    private static func number(of element: DataElement, binary: VR.VR? = nil) -> Double? {
        var value: Double?
        if element.vr == .FD { value = element.float64Values?.first }
        else if element.vr == .FL { value = element.float32Values?.first.map(Double.init) }
        else if let binary, [.OB, .UN].contains(element.vr), let data = element.data,
                data.count == (binary == .FD ? 8 : 4), !isText(data) {
            value = binary == .FD ? data.toFloat64(byteOrder: element.byteOrder) : Double(data.toFloat32(byteOrder: element.byteOrder))
        } else if let text = text(of: element) {
            value = Double(text.split(separator: "\\").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "")
        }
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// The text of an element, an OB or UN one read as ASCII.
    private static func text(of element: DataElement) -> String? {
        if let values = element.textValues { return values.joined(separator: "\\") }
        guard let data = element.data, isText(data) else { return nil }
        return String(decoding: data, as: Unicode.ASCII.self).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
    }

    /// Whether bytes are printable ASCII, padded at their end with a null.
    private static func isText(_ data: Data) -> Bool {
        let text = data.reversed().drop { $0 == 0 }
        return !text.isEmpty && text.allSatisfy { (0x20...0x7E).contains($0) }
    }
}
