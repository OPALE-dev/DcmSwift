//
//  DICOMEnhancedPalette.swift
//  DcmSwift
//
//  The Enhanced Palette Color Lookup Table Module (PS3.3 C.7.6.23): frames
//  of each Data Type assigned to a primary or a secondary data path, each
//  path through its RGB and Alpha lookup tables, the two blended by the
//  weights of Blending LUT 1 and 2, then clamped (C.7.6.23.1 to .4).
//

import Foundation

/// The Enhanced Blending and Display Pipeline of an image.
public struct DICOMEnhancedPalette: Equatable, Sendable {
    /// Where the frames of a Data Type go (Data Path Assignment, 0028,1402).
    public enum DataPath: String, Sendable {
        case primaryPValues = "PRIMARY_PVALUES"
        case primarySingle = "PRIMARY_SINGLE"
        case secondarySingle = "SECONDARY_SINGLE"
        case secondaryHigh = "SECONDARY_HIGH"
        case secondaryLow = "SECONDARY_LOW"

        public var isPrimary: Bool { self == .primaryPValues || self == .primarySingle }
    }

    /// An Item of the Data Frame Assignment Sequence (0028,1401).
    public struct Assignment: Equatable, Sendable {
        public let dataType: String
        public let path: DataPath
        /// Bits Mapped to Color Lookup Table (0028,1403): nil for all of Bits Stored.
        public let bitsMapped: Int?
        /// The VOI of the frames, before the bits mapped (VOI LUT Macro, Table C.11-2b).
        public let voi: VOI
        /// Why the VOI of the Item cannot be used: `voi` is the identity then, and the frames show still.
        public let voiProblem: DICOMPixelDataError?

        /// A stored value through the VOI, on the values Bits Stored can hold.
        public func windowed(_ stored: Int64, bitsStored: Int) -> Int64 {
            let maximum = Double((1 << bitsStored) - 1)
            let value: Double
            switch voi {
            case .identity: return stored
            case .window(let window): value = window.apply(Double(stored), minimum: 0, maximum: maximum)
            case .table(let table): value = Double(table.entry(for: Int(clamping: stored))) * maximum / Double(max(1, table.maximumEntryValue))
            }
            return value.isFinite ? Int64(min(max(value, 0), maximum).rounded()) : 0
        }
    }

    /// The VOI of a Data Type: its first window, else its first VOI LUT, else none, as PS3.3 C.7.6.23 takes it.
    public enum VOI: Equatable, Sendable {
        case identity
        case window(DICOMWindow)
        case table(DICOMLookupTable)
    }

    /// The RGB input of the blending of a path (RGB LUT Transfer Function, 0028,140F).
    public enum RGBFunction: Equatable, Sendable {
        /// R = G = B = the input.
        case equalRGB
        case table(red: DICOMLookupTable, green: DICOMLookupTable, blue: DICOMLookupTable)
    }

    /// The Alpha of a path (Alpha LUT Transfer Function, 0028,1410).
    public enum AlphaFunction: Equatable, Sendable {
        /// No Alpha: taken as 1.
        case none
        /// The input itself.
        case identity
        case table(DICOMLookupTable)
    }

    /// An Item of the Enhanced Palette Color Lookup Table Sequence (0028,140B).
    public struct PathPalette: Equatable, Sendable {
        public let rgb: RGBFunction
        public let alpha: AlphaFunction
    }

    /// The weight of a path (Blending LUT 1 or 2 Transfer Function).
    public enum Weight: Equatable, Sendable {
        case constant(Double)
        /// One minus the weight of the primary path: Blending LUT 2 only.
        case oneMinus
        case alpha1
        case alpha2
        /// Indexed by Alpha 1, 8 bits, then Alpha 2, 8 bits.
        case table(DICOMLookupTable)
    }

    public let assignments: [Assignment]
    public let primary: PathPalette?
    public let secondary: PathPalette?
    public let weight1: Weight?
    public let weight2: Weight?

    /// The module of an image; nil without a Data Frame Assignment Sequence;
    /// throws on a value or a table that cannot be used.
    public init?(in dataset: DataSet) throws {
        try self.init(scope: DICOMAttributeScope(dataset: dataset))
    }

    init?(scope: DICOMAttributeScope) throws {
        let items = scope.items("DataFrameAssignmentSequence")
        guard !items.isEmpty else { return nil }
        assignments = try items.map { item in
            let entry = DICOMAttributeScope(item: item)
            let value = entry.strings("DataPathAssignment").first ?? ""
            guard let path = DataPath(rawValue: value) else { throw DICOMPixelDataError.invalidAttribute("DataPathAssignment", value) }
            var voi = VOI.identity, problem: DICOMPixelDataError?
            do { voi = try Self.voi(entry, signed: scope.integer("PixelRepresentation") == 1) } catch {
                problem = error as? DICOMPixelDataError ?? .invalidAttribute("DataFrameAssignmentSequence", "\(error)")
            }
            return Assignment(dataType: entry.strings("DataType").first ?? "", path: path, bitsMapped: entry.integer("BitsMappedToColorLookupTable"),
                              voi: voi, voiProblem: problem)
        }
        var palettes: [String: PathPalette] = [:]
        for item in scope.items("EnhancedPaletteColorLookupTableSequence") {
            let entry = DICOMAttributeScope(item: item)
            let id = entry.strings("DataPathID").first ?? ""
            guard id == "PRIMARY" || id == "SECONDARY" else { throw DICOMPixelDataError.invalidAttribute("DataPathID", id) }
            palettes[id] = try Self.pathPalette(entry)
        }
        primary = palettes["PRIMARY"]
        secondary = palettes["SECONDARY"]
        weight1 = try scope.items("BlendingLUT1Sequence").first.map { try Self.weight(DICOMAttributeScope(item: $0), function: "BlendingLUT1TransferFunction") }
        weight2 = try scope.items("BlendingLUT2Sequence").first.map { try Self.weight(DICOMAttributeScope(item: $0), function: "BlendingLUT2TransferFunction") }
        if weight1 == .oneMinus { throw DICOMPixelDataError.invalidAttribute("BlendingLUT1TransferFunction", "ONE_MINUS") }
    }

    /// The assignment of a Data Type; nil when its frames are not assigned.
    public func assignment(of dataType: String) -> Assignment? {
        assignments.first { $0.dataType == dataType }
    }

    /// Whether frames go through the palettes: any path other than PRIMARY_PVALUES.
    public var blends: Bool { assignments.contains { $0.path != .primaryPValues } }

    /// The Data Type of a frame: the one of a Functional Group macro of it
    /// (per-frame, then shared), else the image's.
    public static func dataType(of dataset: DataSet, frame: Int) -> String? {
        dataType(of: DICOMAttributeScope(dataset: dataset), frame: frame)
    }

    static func dataType(of scope: DICOMAttributeScope, frame: Int) -> String? {
        let perFrame = scope.items("PerFrameFunctionalGroupsSequence")
        var groups: [DataItem] = []
        if perFrame.indices.contains(frame) { groups.append(perFrame[frame]) }
        groups += scope.items("SharedFunctionalGroupsSequence").prefix(1)
        for group in groups {
            for case let sequence as DataSequence in group.elements {
                guard let item = sequence.items.first,
                      let value = DICOMAttributeScope(item: item).strings("DataType").first, !value.isEmpty else { continue }
                return value
            }
        }
        return scope.strings("DataType").first.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The input of a lookup table from a stored value: its Bits Mapped most
    /// significant bits of Bits Stored (C.7.6.23.3).
    public static func input(_ stored: Int64, bitsStored: Int, bitsMapped: Int?) -> Int {
        let mapped = min(max(bitsMapped ?? bitsStored, 1), bitsStored)
        let value = max(0, Int(clamping: stored)) & ((1 << bitsStored) - 1)
        return value >> (bitsStored - mapped)
    }

    /// The color of a pixel: the inputs of the primary and secondary paths,
    /// each with its width in bits; nil for a path without a frame.
    public func color(primary input1: (value: Int, bits: Int)?, secondary input2: (value: Int, bits: Int)?)
        -> (red: UInt8, green: UInt8, blue: UInt8) {
        let path1 = input1.map { evaluate(primary, input: $0) }
        let path2 = input2.map { evaluate(secondary, input: $0) }
        let alpha1 = path1?.alpha ?? 0, alpha2 = path2?.alpha ?? 0
        let w1 = path1 == nil ? 0 : (weight1.map { weightValue($0, alpha1: alpha1, alpha2: alpha2, other: 0) } ?? 1)
        let w2 = path2 == nil ? 0 : (weight2.map { weightValue($0, alpha1: alpha1, alpha2: alpha2, other: w1) } ?? 1)
        let zero = SIMD3<Double>(repeating: 0)
        let sum = (path1?.rgb ?? zero) * w1 + (path2?.rgb ?? zero) * w2
        func byte(_ value: Double) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        return (byte(sum.x), byte(sum.y), byte(sum.z))
    }

    /// Blends the stored values of the frames of a place: the primary frame,
    /// and the secondary one, single or high and low.
    public func blend(width: Int, height: Int, bitsStored: Int,
                      primary: (stored: [Int64], bitsMapped: Int?)?,
                      secondary: (stored: [Int64], bitsMapped: Int?)?,
                      secondaryLow: (stored: [Int64], bitsMapped: Int?)? = nil) -> DICOMRenderedImage {
        let count = width * height
        var pixels = [UInt8](repeating: 0, count: count * 3)
        let bits = { (frame: (stored: [Int64], bitsMapped: Int?)) in min(max(frame.bitsMapped ?? bitsStored, 1), bitsStored) }
        for index in 0..<count {
            var input1: (value: Int, bits: Int)?
            if let primary, primary.stored.indices.contains(index) {
                input1 = (Self.input(primary.stored[index], bitsStored: bitsStored, bitsMapped: primary.bitsMapped), bits(primary))
            }
            var input2: (value: Int, bits: Int)?
            if let secondary, secondary.stored.indices.contains(index) {
                let high = Self.input(secondary.stored[index], bitsStored: bitsStored, bitsMapped: secondary.bitsMapped)
                if let low = secondaryLow, low.stored.indices.contains(index) {
                    let lowBits = bits(low)
                    input2 = ((high << lowBits) | Self.input(low.stored[index], bitsStored: bitsStored, bitsMapped: low.bitsMapped),
                              bits(secondary) + lowBits)
                } else {
                    input2 = (high, bits(secondary))
                }
            }
            let color = color(primary: input1, secondary: input2)
            pixels[index * 3] = color.red
            pixels[index * 3 + 1] = color.green
            pixels[index * 3 + 2] = color.blue
        }
        return DICOMRenderedImage(width: width, height: height, format: .rgb8, pixels: pixels)
    }

    private static func voi(_ entry: DICOMAttributeScope, signed: Bool) throws -> VOI {
        if let window = try DICOMWindow.windows(in: entry).first {
            try window.validate()
            return .window(window)
        }
        guard let item = entry.items("VOILUTSequence").first else { return .identity }
        let lut = DICOMAttributeScope(item: item)
        guard let descriptor = lut.element("LUTDescriptor") else {
            throw DICOMPixelDataError.invalidLookupTable("VOILUTSequence", "missing LUT Descriptor")
        }
        return .table(try DICOMLookupTable(descriptor: descriptor, data: lut.element("LUTData"), signedFirstValue: signed,
                                           name: "VOILUTSequence"))
    }

    // MARK: Paths

    private func evaluate(_ palette: PathPalette?, input: (value: Int, bits: Int)) -> (rgb: SIMD3<Double>, alpha: Double) {
        let normalized = Double(input.value) / Double(max(1, (1 << input.bits) - 1))
        guard let palette else { return (SIMD3(repeating: normalized), 1) }
        let rgb: SIMD3<Double>
        switch palette.rgb {
        case .equalRGB: rgb = SIMD3(repeating: normalized)
        case .table(let red, let green, let blue):
            rgb = SIMD3(Self.normalized(red, input.value), Self.normalized(green, input.value), Self.normalized(blue, input.value))
        }
        let alpha: Double
        switch palette.alpha {
        case .none: alpha = 1
        case .identity: alpha = normalized
        case .table(let table): alpha = Self.normalized(table, input.value)
        }
        return (rgb, alpha)
    }

    private func weightValue(_ weight: Weight, alpha1: Double, alpha2: Double, other: Double) -> Double {
        switch weight {
        case .constant(let value): return min(max(value, 0), 1)
        case .oneMinus: return 1 - other
        case .alpha1: return alpha1
        case .alpha2: return alpha2
        case .table(let table):
            let index = Int((alpha1 * 255).rounded()) << 8 | Int((alpha2 * 255).rounded())
            return Self.normalized(table, index)
        }
    }

    private static func normalized(_ table: DICOMLookupTable, _ input: Int) -> Double {
        Double(table.entry(for: input)) / Double(max(1, table.maximumEntryValue))
    }

    private static func pathPalette(_ entry: DICOMAttributeScope) throws -> PathPalette {
        let rgbName = entry.strings("RGBLUTTransferFunction").first ?? ""
        let rgb: RGBFunction
        switch rgbName {
        case "EQUAL_RGB": rgb = .equalRGB
        case "TABLE":
            let tables = try ["Red", "Green", "Blue"].map { try table(entry, color: $0) }
            rgb = .table(red: tables[0], green: tables[1], blue: tables[2])
        default: throw DICOMPixelDataError.invalidAttribute("RGBLUTTransferFunction", rgbName)
        }
        let alphaName = entry.strings("AlphaLUTTransferFunction").first ?? ""
        let alpha: AlphaFunction
        switch alphaName {
        case "NONE": alpha = .none
        case "IDENTITY": alpha = .identity
        case "TABLE": alpha = .table(try table(entry, color: "Alpha"))
        default: throw DICOMPixelDataError.invalidAttribute("AlphaLUTTransferFunction", alphaName)
        }
        return PathPalette(rgb: rgb, alpha: alpha)
    }

    private static func table(_ entry: DICOMAttributeScope, color: String) throws -> DICOMLookupTable {
        let name = "\(color)PaletteColorLookupTableDescriptor"
        guard let descriptor = entry.element(name) else { throw DICOMPixelDataError.missingAttribute(name) }
        return try DICOMLookupTable(descriptor: descriptor, data: entry.element("\(color)PaletteColorLookupTableData"),
                                    signedFirstValue: false, allowedBits: 8...16, name: name)
    }

    private static func weight(_ entry: DICOMAttributeScope, function: String) throws -> Weight {
        let name = entry.strings(function).first ?? ""
        switch name {
        case "CONSTANT":
            guard let value = entry.numbers("BlendingWeightConstant").first, value.isFinite else { throw DICOMPixelDataError.missingAttribute("BlendingWeightConstant") }
            return .constant(value)
        case "ONE_MINUS": return .oneMinus
        case "ALPHA_1": return .alpha1
        case "ALPHA_2": return .alpha2
        case "TABLE":
            guard let descriptor = entry.element("BlendingLookupTableDescriptor") else {
                throw DICOMPixelDataError.missingAttribute("BlendingLookupTableDescriptor")
            }
            return .table(try DICOMLookupTable(descriptor: descriptor, data: entry.element("BlendingLookupTableData"),
                                               signedFirstValue: false, allowedBits: 1...16, name: "BlendingLookupTableDescriptor"))
        default: throw DICOMPixelDataError.invalidAttribute(function, name)
        }
    }
}
