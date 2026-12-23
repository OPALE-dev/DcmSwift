import Foundation

/// An 8-bit image produced by `DICOMImageRenderer`, independent of any
/// platform graphics framework.
public struct DICOMRenderedImage: Equatable, Sendable {
    public enum Format: Equatable, Sendable {
        /// One byte per pixel, 0 black.
        case gray8
        /// Three bytes per pixel: red, green, blue.
        case rgb8

        public var bytesPerPixel: Int { self == .gray8 ? 1 : 3 }
    }

    public let width: Int
    public let height: Int
    public let format: Format
    /// Row-major pixels without row padding.
    public let pixels: [UInt8]

    public init(width: Int, height: Int, format: Format, pixels: [UInt8]) {
        precondition(pixels.count == width * height * format.bytesPerPixel)
        self.width = width
        self.height = height
        self.format = format
        self.pixels = pixels
    }
}

/// Window Center, Window Width, and VOI LUT Function (PS3.3 C.11.2.1.2-3).
public struct DICOMWindow: Equatable, Sendable {
    public enum Function: String, Equatable, Sendable {
        case linear = "LINEAR"
        case linearExact = "LINEAR_EXACT"
        case sigmoid = "SIGMOID"
    }

    public let center: Double
    public let width: Double
    public let function: Function

    public init(center: Double, width: Double, function: Function = .linear) {
        self.center = center
        self.width = width
        self.function = function
    }

    /// The window from the least to the greatest of finite values; nil without one.
    public init?(spanning values: some Sequence<Double>) {
        var low = Double.infinity, high = -Double.infinity
        for value in values where value.isFinite {
            low = min(low, value)
            high = max(high, value)
        }
        guard low <= high else { return nil }
        let width = max(high - low, 1e-6)
        self.init(center: low + width / 2, width: width, function: .linearExact)
    }

    /// Maps an input value to `minimum...maximum` with the normative
    /// pseudo-code of the selected function.
    public func apply(_ x: Double, minimum: Double = 0, maximum: Double = 255) -> Double {
        let c = center
        let w = width
        switch function {
        case .linear:
            if x <= c - 0.5 - (w - 1) / 2 { return minimum }
            if x > c - 0.5 + (w - 1) / 2 { return maximum }
            return ((x - (c - 0.5)) / (w - 1) + 0.5) * (maximum - minimum) + minimum
        case .linearExact:
            if x <= c - w / 2 { return minimum }
            if x > c + w / 2 { return maximum }
            return ((x - c) / w + 0.5) * (maximum - minimum) + minimum
        case .sigmoid:
            return (maximum - minimum) / (1 + exp(-4 * (x - c) / w)) + minimum
        }
    }

    /// The windows of a VOI LUT Macro, in order.
    static func windows(in source: DICOMAttributeScope) throws -> [DICOMWindow] {
        guard let centers = source.doubles("WindowCenter"), let widths = source.doubles("WindowWidth") else {
            return []
        }
        guard centers.count == widths.count else {
            throw DICOMPixelDataError.invalidAttribute("WindowWidth", "\(widths.count) Values for \(centers.count) centers")
        }
        let functionName = source.strings("VOILUTFunction").first.flatMap { $0.isEmpty ? nil : $0 } ?? "LINEAR"
        guard let function = DICOMWindow.Function(rawValue: functionName) else {
            throw DICOMPixelDataError.invalidAttribute("VOILUTFunction", functionName)
        }
        // A center or a width that is no number ("nan", "1e999") makes no window.
        return zip(centers, widths).map { DICOMWindow(center: $0, width: $1, function: function) }.filter { $0.center.isFinite && $0.width.isFinite }
    }

    func validate() throws {
        guard center.isFinite, width.isFinite else { throw DICOMPixelDataError.invalidAttribute("WindowCenter", "\(center), \(width)") }
        switch function {
        case .linear:
            guard width >= 1 else { throw DICOMPixelDataError.invalidAttribute("WindowWidth", "\(width) is below 1") }
        case .linearExact, .sigmoid:
            guard width > 0 else { throw DICOMPixelDataError.invalidAttribute("WindowWidth", "\(width) is not positive") }
        }
    }
}

/// Values of Interest selection for grayscale rendering.
public enum DICOMVOISelection: Equatable, Sendable {
    /// The first window, else the first VOI LUT, else `identity`.
    case automatic
    case window(DICOMWindow)
    /// An Item of VOI LUT Sequence (0028,3010).
    case lookupTable(index: Int)
    /// The identity VOI: the full possible output range of the Modality
    /// transformation is mapped to the display range (PS3.3 C.11.2.1.2.2).
    case identity
    /// The range of values actually present in the frame.
    case minimumMaximum
}

public struct DICOMRenderingOptions: Equatable, Sendable {
    public var voi: DICOMVOISelection
    /// Displays MONOCHROME1 images with their minimum value as white.
    public var honorsMonochrome1: Bool
    /// Inverts the output of the VOI of a grayscale image, after the
    /// polarity of MONOCHROME1: an inverted MONOCHROME1 image shows its
    /// minimum value as black.
    public var inverts: Bool
    /// Colors a grayscale image after its VOI and its inversion; color
    /// images are not changed.
    public var palette: DICOMColorPalette?
    /// The stages of the grayscale pipeline applied; the others pass their
    /// input through. Without ``DICOMGrayscalePipeline/Stages/polarity``,
    /// MONOCHROME1 is shown as MONOCHROME2, whatever ``honorsMonochrome1``.
    public var stages: DICOMGrayscalePipeline.Stages
    /// The stages of the color pipeline applied.
    public var colorStages: DICOMColorPipeline.Stages
    /// A channel of a color image shown alone as gray, 0 to 2: R, G or B,
    /// or Y, Cb or Cr when the conversion is skipped.
    public var channel: Int?
    /// Shows the colors a grayscale image carries: its Supplemental Palette
    /// where Pixel Presentation is COLOR or MIXED (PS3.3 C.7.6.19), and its
    /// Enhanced Palette Color LUT (C.7.6.23). Off, the frames show in gray.
    public var showsImageColors: Bool

    public init(voi: DICOMVOISelection = .automatic, honorsMonochrome1: Bool = true, inverts: Bool = false,
                palette: DICOMColorPalette? = nil, stages: DICOMGrayscalePipeline.Stages = .all,
                colorStages: DICOMColorPipeline.Stages = .all, channel: Int? = nil, showsImageColors: Bool = true) {
        self.voi = voi
        self.honorsMonochrome1 = honorsMonochrome1
        self.inverts = inverts
        self.palette = palette
        self.stages = stages
        self.colorStages = colorStages
        self.channel = channel
        self.showsImageColors = showsImageColors
    }
}

/// Renders native or decodable encapsulated Pixel Data through the grayscale pipeline (Modality LUT or
/// Rescale, VOI LUT or window, MONOCHROME1 polarity) or the color
/// conversions of PS3.3 C.7.6.3.1.2, on every platform.
///
/// Frame-level values come from the Per-Frame Functional Groups, then the
/// Shared Functional Groups, then the top-level Data Set.
public struct DICOMImageRenderer {
    public let description: DICOMPixelDescription
    /// Native Pixel Data, when the Pixel Data is not encapsulated.
    public let pixelData: DICOMNativePixelData?
    /// Encapsulated Pixel Data, decoded frame by frame by a registered codec.
    public let encapsulatedPixelData: DICOMEncapsulatedPixelData?
    private let scope: DICOMAttributeScope
    /// The thickness map the image is, if it is one.
    private let thicknessMap: DICOMOphthalmicThicknessMap?
    private let shared: DICOMAttributeScope?
    private let perFrame: [DICOMAttributeScope]

    /// Prepares the rendering of a Data Set's native or encapsulated Pixel
    /// Data with the default ``DICOMImageLimits``.
    ///
    /// - Parameter dataset: The Data Set holding the image.
    public init(dataset: DataSet) throws {
        try self.init(dataset: dataset, limits: DICOMImageLimits())
    }

    /// Prepares the rendering of a Data Set's native or encapsulated Pixel
    /// Data.
    ///
    /// - Parameters:
    ///   - dataset: The Data Set holding the image.
    ///   - limits: The dimensions, buffer size, and frame count accepted
    ///     before any frame is decoded or rendered.
    public init(dataset: DataSet, limits: DICOMImageLimits) throws {
        let scope = DICOMAttributeScope(dataset: dataset)
        if scope.element("PixelData") is DataSequence {
            let encapsulated = try DICOMEncapsulatedPixelData(dataset: dataset, limits: limits)
            guard DICOMCodecRegistry.decoder(for: encapsulated.transferSyntaxUID) != nil else {
                throw DICOMPixelDataError.encapsulatedPixelData(transferSyntax: encapsulated.transferSyntaxUID)
            }
            self.pixelData = nil
            self.encapsulatedPixelData = encapsulated
            self.description = encapsulated.description
        } else {
            let pixelData = try DICOMNativePixelData(dataset: dataset, limits: limits)
            self.pixelData = pixelData
            self.encapsulatedPixelData = nil
            self.description = pixelData.description
        }
        self.scope = scope
        thicknessMap = DICOMOphthalmicThicknessMap(dataSet: dataset)
        self.shared = scope.items("SharedFunctionalGroupsSequence").first.map(DICOMAttributeScope.init(item:))
        self.perFrame = scope.items("PerFrameFunctionalGroupsSequence").map(DICOMAttributeScope.init(item:))
    }

    // MARK: Frame-level attributes

    /// The Functional Group macro Item that applies to a frame.
    private func macro(_ sequence: String, frame: Int) -> DICOMAttributeScope? {
        if frame < perFrame.count, let item = perFrame[frame].items(sequence).first {
            return DICOMAttributeScope(item: item)
        }
        return shared?.items(sequence).first.map(DICOMAttributeScope.init(item:))
    }

    /// Rescale Slope and Intercept for a frame; identity when absent.
    public func rescale(frame: Int = 0) throws -> (slope: Double, intercept: Double) {
        let source = macro("PixelValueTransformationSequence", frame: frame) ?? scope
        let slope = source.doubles("RescaleSlope")?.first ?? 1
        let intercept = source.doubles("RescaleIntercept")?.first ?? 0
        guard slope.isFinite, intercept.isFinite, slope != 0 else {
            throw DICOMPixelDataError.invalidAttribute("RescaleSlope", "\(slope)")
        }
        return (slope, intercept)
    }

    /// The windows a frame proposes, in order.
    public func windows(frame: Int = 0) throws -> [DICOMWindow] {
        let source = macro("FrameVOILUTSequence", frame: frame) ?? scope
        return try DICOMWindow.windows(in: source)
    }

    /// Whether an image of a modality, without a window nor a VOI LUT, is better shown over the values of
    /// its frame than over the possible ones: NM and PET count or measure activity, an ophthalmic map (OPM)
    /// a thickness in micrometers, in 16 bits of which their values are a small part.
    public static func showsMeasuredValues(modality: String?) -> Bool {
        ["NM", "PT", "OPM"].contains(modality?.trimmingCharacters(in: CharacterSet(charactersIn: " \0")).uppercased() ?? "")
    }

    /// The window over the values a frame measures, for an image ``showsMeasuredValues(modality:)`` tells
    /// without a window nor a VOI LUT of its own; nil for another. The values an Ophthalmic Thickness Map
    /// does not map to a thickness, such as those of the pixels not measured, are left out.
    public func measuredWindow(frame: Int = 0) throws -> DICOMWindow? {
        guard description.photometricInterpretation.isMonochrome, scope.items("VOILUTSequence").isEmpty,
              Self.showsMeasuredValues(modality: scope.strings("Modality").first),
              // A window that cannot be read is none: the frame shows still.
              (try? windows(frame: frame))?.isEmpty ?? true else { return nil }
        let values = try modalityValues(frame: frame)
        guard let thicknessMap, thicknessMap.mapping != nil, description.sampleFormat == .integer,
              scope.items("ModalityLUTSequence").isEmpty else { return DICOMWindow(spanning: values) }
        let stored = try storedValues(frame: frame)
        return DICOMWindow(spanning: zip(stored, values).lazy.filter { thicknessMap.thickness(ofStored: Double($0.0)) != nil }.map(\.1))
            ?? DICOMWindow(spanning: values)
    }

    private var modalityLookupTable: DICOMLookupTable? {
        get throws {
            guard let item = scope.items("ModalityLUTSequence").first else { return nil }
            let lut = DICOMAttributeScope(item: item)
            guard let descriptor = lut.element("LUTDescriptor") else {
                throw DICOMPixelDataError.invalidLookupTable("ModalityLUTSequence", "missing LUT Descriptor")
            }
            return try DICOMLookupTable(
                descriptor: descriptor, data: lut.element("LUTData"),
                signedFirstValue: description.isSigned, name: "ModalityLUTSequence")
        }
    }

    private func voiLookupTable(index: Int, signedInput: Bool) throws -> DICOMLookupTable {
        let items = scope.items("VOILUTSequence")
        guard items.indices.contains(index) else {
            throw DICOMPixelDataError.invalidLookupTable("VOILUTSequence", "no Item \(index)")
        }
        let lut = DICOMAttributeScope(item: items[index])
        guard let descriptor = lut.element("LUTDescriptor") else {
            throw DICOMPixelDataError.invalidLookupTable("VOILUTSequence", "missing LUT Descriptor")
        }
        return try DICOMLookupTable(
            descriptor: descriptor, data: lut.element("LUTData"),
            signedFirstValue: signedInput, name: "VOILUTSequence")
    }

    // MARK: Frames

    /// Native samples of a frame and the index to read them at: the frame
    /// itself for native Pixel Data, or 0 in a decoded single-frame source.
    private func source(of frame: Int) throws -> (pixels: DICOMNativePixelData, index: Int) {
        if let pixelData {
            return (pixelData, frame)
        }
        guard let encapsulatedPixelData else { throw DICOMPixelDataError.missingPixelData }
        guard (0..<description.numberOfFrames).contains(frame) else {
            throw DICOMPixelDataError.frameOutOfRange(frame, numberOfFrames: description.numberOfFrames)
        }
        let decoded = try encapsulatedPixelData.decodedFrame(frame)
        // Rendered images take their size from the Image Pixel Module; a
        // decoder must not return a frame of another size.
        guard decoded.description.rows == description.rows, decoded.description.columns == description.columns,
              decoded.description.numberOfFrames == 1 else {
            throw DICOMCodecError.corruptedData(
                "decoded frame is \(decoded.description.columns)x\(decoded.description.rows), "
                    + "image is \(description.columns)x\(description.rows)")
        }
        // The decoder's description may carry the default limits; the
        // renderer's own limits bound the buffers computed from the frame.
        var frameDescription = decoded.description
        frameDescription.limits = description.limits
        return (try DICOMNativePixelData(description: frameDescription, decodedFrames: decoded.data), 0)
    }

    /// Stored sample values of a frame, decoding it first when encapsulated.
    public func storedValues(frame: Int = 0) throws -> [Int64] {
        let source = try source(of: frame)
        return try source.pixels.storedValues(frame: source.index)
    }

    // MARK: Rendering

    public func render(frame: Int = 0, options: DICOMRenderingOptions = DICOMRenderingOptions()) throws
        -> DICOMRenderedImage {
        let source = try source(of: frame)
        let frameDescription = source.pixels.description
        switch frameDescription.photometricInterpretation {
        case .monochrome1, .monochrome2:
            return try renderGrayscale(frame: frame, source: source, options: options)
        case .rgb, .ybrFull, .ybrFull422, .paletteColor:
            let pipeline = try colorPipeline(source: source)
            let samples = try source.pixels.storedValues(frame: source.index)
            let gray = pipeline.displaysGray(stages: options.colorStages, channel: options.channel)
            try description.limits.checkBuffer(count: description.pixelsPerFrame, bytesPerElement: gray ? 1 : 3)
            return pipeline.display(samples, width: description.columns, height: description.rows,
                                    stages: options.colorStages, channel: options.channel)
        default:
            throw DICOMPixelDataError.unsupportedPhotometricInterpretation(
                frameDescription.photometricInterpretation.rawValue)
        }
    }

    /// Output of the Modality transformation for every pixel of a frame:
    /// Modality LUT, else Rescale Slope and Intercept. Floating point Pixel
    /// Data is returned unchanged.
    public func modalityValues(frame: Int = 0) throws -> [Double] {
        try modalityValues(frame: frame, source: source(of: frame))
    }

    private func modalityValues(
        frame: Int, source: (pixels: DICOMNativePixelData, index: Int)
    ) throws -> [Double] {
        guard source.pixels.description.photometricInterpretation.isMonochrome else {
            throw DICOMPixelDataError.unsupportedPhotometricInterpretation(
                source.pixels.description.photometricInterpretation.rawValue)
        }
        if description.sampleFormat != .integer {
            return try source.pixels.floatingPointValues(frame: source.index)
        }
        let stored = try source.pixels.storedValues(frame: source.index)
        if let lut = try modalityLookupTable {
            return stored.map { Double(lut.entry(for: Int($0))) }
        }
        let (slope, intercept) = try rescale(frame: frame)
        return stored.map { Double($0) * slope + intercept }
    }

    /// The grayscale pipeline of a frame, its VOI resolved from the options.
    ///
    /// - Parameters:
    ///   - frame: The frame, whose Functional Groups give its rescale and windows.
    ///   - options: The VOI selection, the polarity and the inversion asked.
    public func grayscalePipeline(frame: Int = 0, options: DICOMRenderingOptions = DICOMRenderingOptions()) throws
        -> DICOMGrayscalePipeline {
        let source = try source(of: frame)
        return try grayscalePipeline(frame: frame, source: source, options: options, values: nil)
    }

    private func grayscalePipeline(
        frame: Int, source: (pixels: DICOMNativePixelData, index: Int), options: DICOMRenderingOptions,
        values: [Double]?
    ) throws -> DICOMGrayscalePipeline {
        guard source.pixels.description.photometricInterpretation.isMonochrome else {
            throw DICOMPixelDataError.unsupportedPhotometricInterpretation(
                source.pixels.description.photometricInterpretation.rawValue)
        }
        let stored = description.storedValueRange
        let storedRange = Double(stored.lowerBound)...Double(stored.upperBound)
        let modality: DICOMGrayscalePipeline.Modality
        let possibleRange: ClosedRange<Double>
        if description.sampleFormat != .integer {
            modality = .none
            possibleRange = storedRange
        } else if let lut = try modalityLookupTable {
            let type = scope.items("ModalityLUTSequence").first
                .flatMap { DICOMAttributeScope(item: $0).strings("ModalityLUTType").first }
            modality = .lookupTable(lut, type: type)
            // The possible range of the Modality output (PS3.3 C.11.1.1.1).
            possibleRange = 0...Double(lut.maximumEntryValue)
        } else {
            let (slope, intercept) = try rescale(frame: frame)
            let source = macro("PixelValueTransformationSequence", frame: frame) ?? scope
            modality = .rescale(slope: slope, intercept: intercept, type: source.strings("RescaleType").first)
            let ends = [storedRange.lowerBound * slope + intercept, storedRange.upperBound * slope + intercept]
            possibleRange = ends.min()!...ends.max()!
        }

        var selection = options.voi
        if selection == .automatic {
            if let window = try windows(frame: frame).first {
                selection = .window(window)
            } else if !scope.items("VOILUTSequence").isEmpty {
                selection = .lookupTable(index: 0)
            } else if description.sampleFormat == .integer {
                selection = .identity
            } else {
                // Floating point Pixel Data has no bounded possible range.
                selection = .minimumMaximum
            }
        }
        let voi: DICOMGrayscalePipeline.VOI
        switch selection {
        case .automatic:
            preconditionFailure("resolved above")
        case .window(let window):
            try window.validate()
            voi = .window(window)
        case .lookupTable(let index):
            let table = try voiLookupTable(index: index, signedInput: possibleRange.lowerBound < 0)
            let explanation = DICOMAttributeScope(item: scope.items("VOILUTSequence")[index]).strings("LUTExplanation").first
            voi = .lookupTable(index: index, table: table, explanation: explanation)
        case .identity:
            voi = .identity(possibleRange)
        case .minimumMaximum:
            let finite = (try values ?? modalityValues(frame: frame, source: source)).filter(\.isFinite)
            voi = .minimumMaximum((finite.min() ?? 0)...(finite.max() ?? 0))
        }

        let presentation: DICOMGrayscalePipeline.Presentation
        if let item = scope.items("PresentationLUTSequence").first {
            let lut = DICOMAttributeScope(item: item)
            guard let descriptor = lut.element("LUTDescriptor") else {
                throw DICOMPixelDataError.invalidLookupTable("PresentationLUTSequence", "missing LUT Descriptor")
            }
            presentation = .lookupTable(try DICOMLookupTable(
                descriptor: descriptor, data: lut.element("LUTData"), signedFirstValue: false, name: "PresentationLUTSequence"))
        } else if scope.strings("PresentationLUTShape").first == "INVERSE" {
            presentation = .inverse
        } else {
            presentation = .identity
        }
        return DICOMGrayscalePipeline(
            modality: modality, modalityRange: possibleRange, storedRange: storedRange, voi: voi,
            presentation: presentation,
            isMonochrome1: options.honorsMonochrome1 && source.pixels.description.photometricInterpretation == .monochrome1,
            inverts: options.inverts)
    }

    private func renderGrayscale(
        frame: Int, source: (pixels: DICOMNativePixelData, index: Int), options: DICOMRenderingOptions
    ) throws -> DICOMRenderedImage {
        let inputs: [Double]
        if description.sampleFormat != .integer {
            inputs = try source.pixels.floatingPointValues(frame: source.index)
        } else {
            inputs = try source.pixels.storedValues(frame: source.index).map(Double.init)
        }
        let values = options.voi == .minimumMaximum || (options.voi == .automatic && description.sampleFormat != .integer)
            ? try modalityValues(frame: frame, source: source) : nil
        let pipeline = try grayscalePipeline(frame: frame, source: source, options: options, values: values)
        try description.limits.checkBuffer(count: inputs.count, bytesPerElement: 1)
        let pixels = pipeline.display(inputs, stages: options.stages)
        let gray = DICOMRenderedImage(width: description.columns, height: description.rows, format: .gray8, pixels: pixels)
        let shown = options.palette?.apply(to: gray) ?? gray
        guard options.showsImageColors, description.sampleFormat == .integer else { return shown }
        if let blended = try blendedFrame(frame) { return blended }
        if let supplemental = try supplementalPalette(frame: frame) {
            return supplemental.apply(to: shown, stored: try source.pixels.storedValues(frame: source.index))
        }
        return shown
    }

    // MARK: Colors of a grayscale image

    /// The Supplemental Palette that colors a frame: the image has one and
    /// the frame's Pixel Presentation is COLOR or MIXED.
    public func supplementalPalette(frame: Int = 0) throws -> DICOMSupplementalPalette? {
        guard DICOMPixelPresentation.of(scope, frame: frame)?.showsSupplementalColors == true else { return nil }
        return try DICOMSupplementalPalette(scope: scope)
    }

    /// The Enhanced Palette Color LUT of the image, nil without one.
    public func enhancedPalette() throws -> DICOMEnhancedPalette? {
        try DICOMEnhancedPalette(scope: scope)
    }

    /// The frames blended with a frame through the Enhanced Palette Color
    /// LUT, by path: nil when its Data Type does not go through a palette.
    /// The n-th frame of a Data Type goes with the n-th of each other one.
    public func blendedFrames(with frame: Int) throws -> [DICOMEnhancedPalette.DataPath: Int]? {
        guard let palette = try enhancedPalette(), palette.blends,
              let type = DICOMEnhancedPalette.dataType(of: scope, frame: frame),
              let assignment = palette.assignment(of: type), assignment.path != .primaryPValues else { return nil }
        var types: [String] = []
        for index in 0..<description.numberOfFrames {
            types.append(DICOMEnhancedPalette.dataType(of: scope, frame: index) ?? "")
        }
        let rank = types[..<frame].filter { $0 == type }.count
        var frames: [DICOMEnhancedPalette.DataPath: Int] = [:]
        for other in palette.assignments {
            let matching = types.indices.filter { types[$0] == other.dataType }
            if matching.indices.contains(rank) { frames[other.path] = matching[rank] }
        }
        return frames
    }

    /// A frame and those it goes with through the Enhanced Palette Color LUT, blended.
    private func blendedFrame(_ frame: Int) throws -> DICOMRenderedImage? {
        guard let palette = try enhancedPalette(), let frames = try blendedFrames(with: frame) else { return nil }
        func input(_ path: DICOMEnhancedPalette.DataPath) throws -> (stored: [Int64], bitsMapped: Int?)? {
            guard let index = frames[path] else { return nil }
            // The Item of the frame's own Data Type: two may share a path.
            let assignment = DICOMEnhancedPalette.dataType(of: scope, frame: index).flatMap(palette.assignment(of:))
            var stored = try storedValues(frame: index)
            if let assignment, assignment.voi != .identity {
                stored = stored.map { assignment.windowed($0, bitsStored: description.bitsStored) }
            }
            return (stored, assignment?.bitsMapped)
        }
        let primary = try input(.primarySingle) ?? input(.primaryPValues)
        let secondary = try input(.secondarySingle) ?? input(.secondaryHigh)
        let low = frames[.secondarySingle] == nil ? try input(.secondaryLow) : nil
        try description.limits.checkBuffer(count: description.pixelsPerFrame, bytesPerElement: 3)
        return palette.blend(width: description.columns, height: description.rows, bitsStored: description.bitsStored,
                             primary: primary, secondary: secondary, secondaryLow: low)
    }

    /// The color pipeline of a frame.
    ///
    /// - Parameter frame: The frame, decoded first when encapsulated: a
    ///   decoder may return it in another Photometric Interpretation.
    public func colorPipeline(frame: Int = 0) throws -> DICOMColorPipeline {
        try colorPipeline(source: source(of: frame))
    }

    private func colorPipeline(source: (pixels: DICOMNativePixelData, index: Int)) throws -> DICOMColorPipeline {
        let description = source.pixels.description
        guard description.sampleFormat == .integer else {
            throw DICOMPixelDataError.unsupportedPhotometricInterpretation("floating point color")
        }
        let conversion: DICOMColorPipeline.Conversion
        switch description.photometricInterpretation {
        case .rgb: conversion = .none
        case .ybrFull, .ybrFull422: conversion = .ybrFull
        case .paletteColor:
            let palettes = try ["Red", "Green", "Blue"].map { color -> DICOMLookupTable in
                let name = "\(color)PaletteColorLookupTableDescriptor"
                guard let descriptor = scope.element(name) else { throw DICOMPixelDataError.missingAttribute(name) }
                return try DICOMLookupTable(
                    descriptor: descriptor,
                    data: scope.element("\(color)PaletteColorLookupTableData"),
                    segmentedData: scope.element("Segmented\(color)PaletteColorLookupTableData"),
                    signedFirstValue: description.isSigned,
                    allowedBits: 8...16,
                    name: name)
            }
            guard palettes[0].entries.count == palettes[1].entries.count,
                  palettes[0].entries.count == palettes[2].entries.count,
                  palettes[0].firstValueMapped == palettes[1].firstValueMapped,
                  palettes[0].firstValueMapped == palettes[2].firstValueMapped else {
                throw DICOMPixelDataError.invalidLookupTable(
                    "PaletteColorLookupTableDescriptor", "Red, Green, and Blue descriptors differ")
            }
            conversion = .palette(red: palettes[0], green: palettes[1], blue: palettes[2],
                                  segmented: scope.element("SegmentedRedPaletteColorLookupTableData") != nil)
        default:
            throw DICOMPixelDataError.unsupportedPhotometricInterpretation(description.photometricInterpretation.rawValue)
        }
        let opticalPath = scope.items("OpticalPathSequence").first.map(DICOMAttributeScope.init(item:))
        let profile = scope.element("ICCProfile") ?? opticalPath?.element("ICCProfile")
        let colorSpace = (scope.strings("ColorSpace").first ?? opticalPath?.strings("ColorSpace").first)
            .flatMap { $0.isEmpty ? nil : $0 }
        return DICOMColorPipeline(
            photometricInterpretation: description.photometricInterpretation,
            planarConfiguration: description.planarConfiguration, bitsStored: description.bitsStored,
            pixelsPerFrame: description.pixelsPerFrame, conversion: conversion,
            iccProfile: profile?.data.flatMap { $0.isEmpty ? nil : $0 }, colorSpace: colorSpace)
    }
}
