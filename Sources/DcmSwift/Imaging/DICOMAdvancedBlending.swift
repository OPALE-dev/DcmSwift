//
//  DICOMAdvancedBlending.swift
//  DcmSwift
//
//  The Advanced Blending Presentation State (PS3.3 A.33.7): several series
//  blended into one true color image. Its inputs (C.11.33), each a series or
//  some of its images, with its window or its thresholds (C.11.33.1) and its
//  palette; its blending steps (C.11.34), each EQUAL or FOREGROUND, chained
//  by their Blending Input Number into one output. The colors of an input and
//  the blending of a pixel follow PS3.4 N.2.6. A state is read as far as it
//  goes, and written from its parts.
//

import Foundation

extension DICOMPresentationState {
    /// Advanced Blending Presentation State Storage.
    public static let advancedBlendingSOPClassUID = "1.2.840.10008.5.1.4.1.1.11.8"

    /// A color of a blended pixel, each channel from 0 to 255.
    public struct RGB: Sendable, Equatable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red; self.green = green; self.blue = blue
        }

        public init(gray: Double) { self.init(red: gray, green: gray, blue: gray) }
    }

    /// The Advanced Blending Presentation State and Display Modules (C.11.33, C.11.34).
    public struct AdvancedBlending: Sendable, Equatable {
        /// An Item of Threshold Sequence (0070,1B11): which values of an input are shown.
        public struct Threshold: Sendable, Equatable {
            /// Threshold Type (0070,1B13).
            public enum Kind: String, Sendable, Equatable, CaseIterable {
                case rangeInclusive = "RANGE_INCL"
                case rangeExclusive = "RANGE_EXCL"
                case greaterOrEqual = "GREATER_OR_EQUAL"
                case lessOrEqual = "LESS_OR_EQUAL"
                case greaterThan = "GREATER_THAN"
                case lessThan = "LESS_THAN"

                /// How many values Threshold Value Sequence holds for it.
                public var valueCount: Int { self == .rangeInclusive || self == .rangeExclusive ? 2 : 1 }
            }

            public let kind: Kind
            /// Threshold Value (0070,1B14) of each Item of Threshold Value Sequence: two for a range, the lower first.
            public let values: [Double]

            /// A threshold; nil when the values do not fit its type.
            public init?(kind: Kind, values: [Double]) {
                guard values.count == kind.valueCount, kind.valueCount == 1 || values[0] <= values[1] else { return nil }
                self.kind = kind
                self.values = values
            }

            /// Whether a value is shown (C.11.33.1.2.1).
            public func shows(_ value: Double) -> Bool {
                switch kind {
                case .rangeInclusive: values[0] <= value && value <= values[1]
                case .rangeExclusive: value < values[0] || value > values[1]
                case .greaterOrEqual: value >= values[0]
                case .lessOrEqual: value <= values[0]
                case .greaterThan: value > values[0]
                case .lessThan: value < values[0]
                }
            }
        }

        /// An Item of Advanced Blending Sequence (0070,1B01): a series, or some of its images, and how its values become colors.
        public struct Input: Sendable, Equatable {
            /// Blending Input Number (0070,1B02), from 1.
            public let number: Int
            public let studyInstanceUID: String
            public let seriesInstanceUID: String
            /// Its images; empty for every image of the series.
            public let references: [ImageReference]
            /// The SOP Instance UIDs of its Referenced Spatial Registration Sequence: what places it in the Frame of Reference of the state.
            public let registrations: [String]
            /// The window of the first Item of its Softcopy VOI LUT Sequence.
            public let window: (center: Double, width: Double)?
            public let thresholds: [Threshold]
            /// Its Palette Color Lookup Table Sequence; gray without one.
            public let palette: DICOMColorPalette?
            /// Time Series Blending (0070,1B07) is TRUE.
            public let isTimeSeries: Bool
            /// Geometry for Display (0070,1B08) is TRUE: the blending is made on its planes.
            public let givesGeometry: Bool

            public init(number: Int, studyInstanceUID: String, seriesInstanceUID: String, references: [ImageReference] = [],
                        registrations: [String] = [], window: (center: Double, width: Double)? = nil, thresholds: [Threshold] = [],
                        palette: DICOMColorPalette? = nil, isTimeSeries: Bool = false, givesGeometry: Bool = false) {
                self.number = number
                self.studyInstanceUID = studyInstanceUID
                self.seriesInstanceUID = seriesInstanceUID
                self.references = references
                self.registrations = registrations
                self.window = window
                self.thresholds = thresholds
                self.palette = palette
                self.isTimeSeries = isTimeSeries
                self.givesGeometry = givesGeometry
            }

            public static func == (a: Input, b: Input) -> Bool {
                a.number == b.number && a.studyInstanceUID == b.studyInstanceUID && a.seriesInstanceUID == b.seriesInstanceUID
                    && a.references == b.references && a.registrations == b.registrations && a.window?.center == b.window?.center
                    && a.window?.width == b.window?.width && a.thresholds == b.thresholds && a.palette == b.palette
                    && a.isTimeSeries == b.isTimeSeries && a.givesGeometry == b.givesGeometry
            }

            /// Whether it holds an image of a series.
            public func holds(_ sopInstanceUID: String, frame: Int = 0, seriesInstanceUID: String? = nil) -> Bool {
                references.isEmpty ? seriesInstanceUID == self.seriesInstanceUID : references.contains { $0.holds(sopInstanceUID, frame: frame) }
            }

            /// Whether a value is shown: inside one of its thresholds, or any value without them.
            public func shows(_ value: Double) -> Bool {
                thresholds.isEmpty || thresholds.contains { $0.shows(value) }
            }

            /// The values spread over the gray levels or the entries of the palette: its window (C.11.2.1.2.1, LINEAR),
            /// else those its thresholds keep within the values of the input, else every value of the input.
            public func range(minimum: Double, maximum: Double) -> ClosedRange<Double> {
                if let window, window.width >= 1 {
                    let lower = window.center - 0.5 - (window.width - 1) / 2, upper = window.center - 0.5 + (window.width - 1) / 2
                    return lower...max(upper, lower + 1e-6)
                }
                var lower = minimum, upper = maximum
                let bounds = thresholds.compactMap { threshold -> (Double, Double)? in
                    switch threshold.kind {
                    case .rangeInclusive: (threshold.values[0], threshold.values[1])
                    case .greaterOrEqual, .greaterThan: (threshold.values[0], maximum)
                    case .lessOrEqual, .lessThan: (minimum, threshold.values[0])
                    case .rangeExclusive: nil
                    }
                }
                if !bounds.isEmpty, bounds.count == thresholds.count {
                    lower = max(minimum, bounds.map(\.0).min() ?? minimum)
                    upper = min(maximum, bounds.map(\.1).max() ?? maximum)
                }
                return lower...max(upper, lower + 1e-6)
            }

            /// The color of a value through its thresholds, its window and its palette (PS3.4 N.2.6); nil for a padding
            /// pixel: a value it does not show, or none.
            public func color(of value: Double, range: ClosedRange<Double>) -> RGB? {
                guard !value.isNaN, shows(value) else { return nil }
                let fraction = min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
                guard let palette else { return RGB(gray: (fraction * 255).rounded()) }
                let color = palette.color(at: Int((fraction * 255).rounded()))
                return RGB(red: Double(color.red), green: Double(color.green), blue: Double(color.blue))
            }
        }

        /// Blending Mode (0070,1B06).
        public enum Mode: String, Sendable, Equatable, CaseIterable {
            /// Every input not padding weighs the same.
            case equal = "EQUAL"
            /// The first input over the second, at the Relative Opacity.
            case foreground = "FOREGROUND"
        }

        /// An Item of Blending Display Sequence (0070,1B04): one blending.
        public struct Step: Sendable, Equatable {
            public let mode: Mode
            /// The Blending Input Number of each Item of its Blending Display Input Sequence, in order.
            public let inputs: [Int]
            /// Relative Opacity (0070,0403) of the first input, for FOREGROUND.
            public let relativeOpacity: Double?
            /// Its own Blending Input Number, when its result is blended again; nil for the output shown.
            public let output: Int?

            /// A step; nil when it does not fit its mode: two inputs and an opacity from 0 to 1 for FOREGROUND, one input at least for EQUAL.
            public init?(mode: Mode, inputs: [Int], relativeOpacity: Double? = nil, output: Int? = nil) {
                switch mode {
                case .foreground:
                    guard inputs.count == 2, let relativeOpacity, (0...1).contains(relativeOpacity) else { return nil }
                case .equal:
                    guard !inputs.isEmpty else { return nil }
                }
                self.mode = mode
                self.inputs = inputs
                self.relativeOpacity = relativeOpacity
                self.output = output
            }

            /// The blend of the colors of its inputs (PS3.4 N.2.6); nil when every one is padding.
            public func blend(_ colors: [RGB?]) -> RGB? {
                switch mode {
                case .foreground:
                    let opacity = relativeOpacity ?? 1
                    switch (colors.first ?? nil, colors.count > 1 ? colors[1] : nil) {
                    case (nil, nil): return nil
                    case (let first?, nil): return first
                    case (nil, let second?): return second
                    case (let first?, let second?):
                        return RGB(red: opacity * first.red + (1 - opacity) * second.red,
                                   green: opacity * first.green + (1 - opacity) * second.green,
                                   blue: opacity * first.blue + (1 - opacity) * second.blue)
                    }
                case .equal:
                    let shown = colors.compactMap { $0 }
                    guard !shown.isEmpty else { return nil }
                    let weight = 1 / Double(shown.count)
                    return shown.reduce(RGB(gray: 0)) {
                        RGB(red: $0.red + $1.red * weight, green: $0.green + $1.green * weight, blue: $0.blue + $1.blue * weight)
                    }
                }
            }
        }

        /// By their Blending Input Number.
        public let inputs: [Input]
        /// In the order they are made: each after those whose result it blends; the output shown last.
        public let steps: [Step]

        /// The parts of a state; nil when the steps do not make one output from the inputs and from each other.
        public init?(inputs: [Input], steps: [Step]) {
            let inputs = inputs.sorted { $0.number < $1.number }
            guard !inputs.isEmpty, let ordered = Self.order(steps, inputs: Set(inputs.map(\.number))) else { return nil }
            self.inputs = inputs
            self.steps = ordered
        }

        /// The steps in the order they can be made, the output last; nil when an input is missing, a number is given
        /// twice, or no single step gives the output.
        static func order(_ steps: [Step], inputs: Set<Int>) -> [Step]? {
            let outputs = steps.compactMap(\.output)
            guard steps.filter({ $0.output == nil }).count == 1, Set(outputs).count == outputs.count,
                  inputs.isDisjoint(with: outputs) else { return nil }
            var available = inputs, left = steps, ordered: [Step] = []
            while !left.isEmpty {
                guard let next = left.firstIndex(where: { $0.output != nil && Set($0.inputs).isSubset(of: available) })
                        ?? (left.count == 1 && Set(left[0].inputs).isSubset(of: available) ? 0 : nil) else { return nil }
                let step = left.remove(at: next)
                if let output = step.output { available.insert(output) }
                ordered.append(step)
            }
            return ordered
        }

        /// The input that holds an image; nil when none does.
        public func input(holding sopInstanceUID: String, frame: Int = 0, seriesInstanceUID: String? = nil) -> Input? {
            inputs.first { $0.holds(sopInstanceUID, frame: frame, seriesInstanceUID: seriesInstanceUID) }
        }

        /// The color shown of a pixel from the colors of the inputs, by their order in `inputs`; nil when it is padding.
        public func blend(_ colors: [RGB?]) -> RGB? {
            var known: [Int: RGB?] = [:]
            for (input, color) in zip(inputs, colors) { known[input.number] = color }
            var result: RGB?
            for step in steps {
                result = step.blend(step.inputs.map { known[$0] ?? nil })
                if let output = step.output { known[output] = result }
            }
            return result
        }
    }

    /// Reads the Advanced Blending Sequence and the Blending Display Sequence, as far as they go.
    static func readAdvancedBlending(_ scope: DICOMAttributeScope, issues: inout [Issue]) -> AdvancedBlending? {
        var inputs: [AdvancedBlending.Input] = []
        for item in scope.items("AdvancedBlendingSequence") {
            let part = DICOMAttributeScope(item: item)
            let number = part.integer("BlendingInputNumber") ?? inputs.count + 1
            let references = part.items("ReferencedImageSequence").map { item in
                let image = DICOMAttributeScope(item: item)
                return ImageReference(sopClassUID: image.strings("ReferencedSOPClassUID").first ?? "",
                                      sopInstanceUID: image.strings("ReferencedSOPInstanceUID").first ?? "",
                                      frames: (image.doubles("ReferencedFrameNumber") ?? []).map { Int($0) })
            }
            let registrations = part.items("ReferencedSpatialRegistrationSequence").flatMap { study in
                DICOMAttributeScope(item: study).items("ReferencedSeriesSequence").flatMap { series in
                    DICOMAttributeScope(item: series).items("ReferencedSOPSequence").compactMap {
                        DICOMAttributeScope(item: $0).strings("ReferencedSOPInstanceUID").first
                    }
                }
            }
            let voi = part.items("SoftcopyVOILUTSequence").first.map(DICOMAttributeScope.init(item:))
            var window: (center: Double, width: Double)?
            if let center = voi?.doubles("WindowCenter")?.first, let width = voi?.doubles("WindowWidth")?.first { window = (center, width) }
            let thresholds = part.items("ThresholdSequence").compactMap { item -> AdvancedBlending.Threshold? in
                let threshold = DICOMAttributeScope(item: item)
                let type = threshold.strings("ThresholdType").first ?? ""
                let values = threshold.items("ThresholdValueSequence").flatMap { DICOMAttributeScope(item: $0).numbers("ThresholdValue") }
                guard let kind = AdvancedBlending.Threshold.Kind(rawValue: type), let made = AdvancedBlending.Threshold(kind: kind, values: values) else {
                    issues.append(.thresholdUnreadable(input: number, type: type, values: values.count))
                    return nil
                }
                return made
            }
            var palette: DICOMColorPalette?
            if let table = part.items("PaletteColorLookupTableSequence").first.map(DICOMAttributeScope.init(item:)) {
                do {
                    palette = try DICOMColorPalette(paletteIn: table)
                } catch {
                    issues.append(.paletteUnreadable(String(describing: error)))
                }
                // A well-known palette by its UID, when the tables are its own or absent.
                if let known = table.strings("PaletteColorLookupTableUID").first.flatMap(DICOMColorPalette.init(uid:)),
                   palette == nil || (palette?.red == known.red && palette?.green == known.green && palette?.blue == known.blue) {
                    palette = known
                }
            }
            inputs.append(AdvancedBlending.Input(
                number: number, studyInstanceUID: part.strings("StudyInstanceUID").first ?? "",
                seriesInstanceUID: part.strings("SeriesInstanceUID").first ?? "", references: references,
                registrations: registrations, window: window, thresholds: thresholds, palette: palette,
                isTimeSeries: part.strings("TimeSeriesBlending").first == "TRUE",
                givesGeometry: part.strings("GeometryForDisplay").first == "TRUE"))
        }
        guard !inputs.isEmpty else {
            issues.append(.advancedBlendingWithoutInput)
            return nil
        }
        let numbers = inputs.map(\.number).sorted()
        if numbers != Array(1...numbers.count) { issues.append(.blendingInputNumbers(numbers)) }

        var steps: [AdvancedBlending.Step] = []
        for (index, item) in scope.items("BlendingDisplaySequence").enumerated() {
            let part = DICOMAttributeScope(item: item)
            let mode = part.strings("BlendingMode").first ?? ""
            let used = part.items("BlendingDisplayInputSequence").compactMap { DICOMAttributeScope(item: $0).integer("BlendingInputNumber") }
            guard let known = AdvancedBlending.Mode(rawValue: mode) else {
                issues.append(.blendingModeUnknown(mode))
                continue
            }
            guard let step = AdvancedBlending.Step(mode: known, inputs: used, relativeOpacity: part.numbers("RelativeOpacity").first,
                                                   output: part.integer("BlendingInputNumber")) else {
                issues.append(.blendingStepUnreadable(step: index + 1))
                continue
            }
            steps.append(step)
        }
        guard let blending = AdvancedBlending(inputs: inputs, steps: steps) else {
            issues.append(.blendingWithoutOutput)
            return nil
        }
        return blending
    }

    /// An Advanced Blending Presentation State (A.33.7) of its parts: the patient and the study of an image of the
    /// study, its own series, the Frame of Reference the inputs are blended in, the inputs and steps, and the
    /// ICC Profile of its true color output.
    ///
    /// - Parameters:
    ///   - blending: the inputs and the steps; each input names its images, else stands for its whole series.
    ///   - study: an image of the study, whose Patient and General Study Modules are copied.
    ///   - frameOfReferenceUID: the Frame of Reference of the state.
    ///   - iccProfile: the ICC Profile of the output, as a profile of sRGB.
    ///   - label: Content Label: upper case letters, digits, space and underscore, 16 at most.
    ///   - stateDescription: Content Description.
    ///   - creator: Content Creator's Name.
    ///   - seriesNumber: Series Number of the new series of the state.
    public static func advancedBlendingDataSet(_ blending: AdvancedBlending, study: DataSet, frameOfReferenceUID: String, iccProfile: Data,
                                               label: String = "BLENDING", stateDescription: String = "", creator: String = "",
                                               seriesNumber: Int = 1) -> DataSet {
        let builder = DICOMDataSetBuilder()
        let (day, time) = DICOMDataSetBuilder.dateAndTime()
        let text = { (value: Double) -> String in
            var text = String(format: "%.6g", value)
            if text.count > 16 { text = String(format: "%.8e", value) }
            return text
        }
        builder.set("SOPClassUID", advancedBlendingSOPClassUID)
        builder.set("SOPInstanceUID", DICOMDataSetBuilder.newUID())
        builder.copy(["SpecificCharacterSet"], from: study, empty: false)
        // Patient, General Study.
        builder.copy(["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyInstanceUID", "StudyDate",
                      "StudyTime", "ReferringPhysicianName", "StudyID", "AccessionNumber"], from: study)
        // General and Presentation Series, Frame of Reference, General and Enhanced General Equipment.
        builder.set("Modality", "PR")
        builder.set("SeriesInstanceUID", DICOMDataSetBuilder.newUID())
        builder.set("SeriesNumber", String(seriesNumber))
        builder.set("FrameOfReferenceUID", frameOfReferenceUID)
        builder.set("PositionReferenceIndicator", "")
        builder.set("Manufacturer", "DcmSwift")
        builder.set("ManufacturerModelName", "DcmSwift")
        builder.set("DeviceSerialNumber", "0")
        builder.set("SoftwareVersions", DICOMImplementation.versionName)
        // Presentation State Identification.
        builder.set("InstanceNumber", "1")
        builder.set("ContentLabel", String(label.uppercased().map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" }.prefix(16)))
        builder.set("ContentDescription", stateDescription)
        builder.set("ContentCreatorName", creator)
        builder.set("PresentationCreationDate", day)
        builder.set("PresentationCreationTime", time)
        // Advanced Blending Presentation State.
        builder.sequence("AdvancedBlendingSequence", items: blending.inputs.map { input in
            { item in
                builder.set("BlendingInputNumber", UInt16(clamping: input.number), in: item)
                builder.set("StudyInstanceUID", input.studyInstanceUID, in: item)
                builder.set("SeriesInstanceUID", input.seriesInstanceUID, in: item)
                if !input.references.isEmpty {
                    builder.sequence("ReferencedImageSequence", in: item, items: input.references.map { reference in
                        { image in
                            builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: image)
                            builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: image)
                            if !reference.frames.isEmpty { builder.set("ReferencedFrameNumber", reference.frames.map(String.init), in: image) }
                        }
                    })
                }
                if !input.thresholds.isEmpty {
                    builder.sequence("ThresholdSequence", in: item, items: input.thresholds.map { threshold in
                        { part in
                            builder.set("ThresholdType", threshold.kind.rawValue, in: part)
                            builder.sequence("ThresholdValueSequence", in: part, items: threshold.values.map { value in
                                { entry in builder.set("ThresholdValue", Self.double(value), vr: .FD, in: entry) }
                            })
                        }
                    })
                } else if let window = input.window {
                    builder.sequence("SoftcopyVOILUTSequence", in: item, items: [{ voi in
                        builder.set("WindowCenter", text(window.center), in: voi)
                        builder.set("WindowWidth", text(window.width), in: voi)
                    }])
                }
                if let palette = input.palette {
                    builder.sequence("PaletteColorLookupTableSequence", in: item, items: [{ table in
                        for (name, entries) in [("Red", palette.red), ("Green", palette.green), ("Blue", palette.blue)] {
                            builder.set("\(name)PaletteColorLookupTableDescriptor", Self.words([256, 0, 16]), vr: .US, in: table)
                            // 16-bit entries: each 8-bit value repeated in both bytes.
                            builder.set("\(name)PaletteColorLookupTableData", Self.words(entries.map { UInt16($0) * 257 }), vr: .OW, in: table)
                        }
                        if case .wellKnown(let known) = palette.source { builder.set("PaletteColorLookupTableUID", known.uid, in: table) }
                    }])
                }
                if input.isTimeSeries { builder.set("TimeSeriesBlending", "TRUE", in: item) }
                if input.givesGeometry { builder.set("GeometryForDisplay", "TRUE", in: item) }
            }
        })
        // Advanced Blending Presentation State Display.
        builder.set("PixelPresentation", "TRUE_COLOR")
        builder.sequence("BlendingDisplaySequence", items: blending.steps.map { step in
            { item in
                builder.set("BlendingMode", step.mode.rawValue, in: item)
                builder.sequence("BlendingDisplayInputSequence", in: item, items: step.inputs.map { number in
                    { entry in builder.set("BlendingInputNumber", UInt16(clamping: number), in: entry) }
                })
                if let opacity = step.relativeOpacity, step.mode == .foreground { builder.set("RelativeOpacity", withUnsafeBytes(of: Float(opacity).bitPattern.littleEndian) { Data($0) }, vr: .FL, in: item) }
                if let output = step.output { builder.set("BlendingInputNumber", UInt16(clamping: output), in: item) }
            }
        })
        // ICC Profile.
        builder.set("ICCProfile", iccProfile.count % 2 == 0 ? iccProfile : iccProfile + [0], vr: .OB)
        // Common Instance Reference: the images of each input, by study and series; every image of a series named by none.
        let studyUID = study.string(forTag: "StudyInstanceUID")?.trimmingCharacters(in: .whitespaces.union(["\0"])) ?? ""
        let seriesItems = { (inputs: [AdvancedBlending.Input], parent: DataItem?) in
            let bySeries = Dictionary(grouping: inputs, by: \.seriesInstanceUID)
            builder.sequence("ReferencedSeriesSequence", in: parent, items: bySeries.keys.sorted().map { series in
                { item in
                    builder.set("SeriesInstanceUID", series, in: item)
                    builder.sequence("ReferencedInstanceSequence", in: item, items: bySeries[series, default: []].flatMap(\.references).map { reference in
                        { image in
                            builder.set("ReferencedSOPClassUID", reference.sopClassUID, in: image)
                            builder.set("ReferencedSOPInstanceUID", reference.sopInstanceUID, in: image)
                        }
                    })
                }
            })
        }
        let here = blending.inputs.filter { $0.studyInstanceUID.isEmpty || $0.studyInstanceUID == studyUID }
        let elsewhere = Dictionary(grouping: blending.inputs.filter { !here.contains($0) }, by: \.studyInstanceUID)
        if !here.isEmpty { seriesItems(here, nil) }
        if !elsewhere.isEmpty {
            builder.sequence("StudiesContainingOtherReferencedInstancesSequence", items: elsewhere.keys.sorted().map { study in
                { item in
                    builder.set("StudyInstanceUID", study, in: item)
                    seriesItems(elsewhere[study, default: []], item)
                }
            })
        }
        return builder.finish()
    }

    private static func words(_ values: [UInt16]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    private static func double(_ value: Double) -> Data {
        withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) }
    }
}
