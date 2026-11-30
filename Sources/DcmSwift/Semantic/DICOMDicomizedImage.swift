import Foundation

/// An image from outside DICOM, such as a scan, a screenshot, or a photograph,
/// in a new instance: a Secondary Capture Image (PS3.3 A.8), single-frame or
/// multi-frame, or a VL Photographic Image (A.32.4).
///
/// Its pixels are either decoded samples, stored native, or a JPEG file kept
/// as it is, its bytes the one Fragment of encapsulated Pixel Data under the
/// JPEG Transfer Syntax of its process (PS3.5 8.2.1, A.4.1): no decoding and
/// no loss beyond the one the file already holds.
public struct DICOMDicomizedImage: Sendable {
    /// The IOD of the instance.
    public enum Kind: String, CaseIterable, Sendable {
        /// Secondary Capture: a scan, a screenshot, a drawing. A single frame
        /// is a Secondary Capture Image; several frames, such as the pages of
        /// a TIFF file, a Multi-frame Grayscale Byte, Grayscale Word, or True
        /// Color Secondary Capture Image.
        case secondaryCapture
        /// A VL Photographic Image: a photograph, a single frame of 8 bits.
        case photograph
    }

    /// Decoded samples: rows × columns × samples per pixel for each frame,
    /// color by pixel (R, G, B), 16-bit samples little endian.
    public struct Samples: Sendable, Equatable {
        public var rows: Int
        public var columns: Int
        /// 1 for grayscale, 3 for RGB.
        public var samplesPerPixel: Int
        /// 8 or 16.
        public var bitsAllocated: Int
        /// The frames, each `rows * columns * samplesPerPixel * bitsAllocated / 8` bytes.
        public var frames: [Data]

        /// - Parameters:
        ///   - rows: Rows (0028,0010).
        ///   - columns: Columns (0028,0011).
        ///   - samplesPerPixel: 1 for grayscale, 3 for RGB.
        ///   - bitsAllocated: 8 or 16; 16-bit samples are little endian.
        ///   - frames: The frames, each of rows × columns × samples per pixel samples.
        public init(rows: Int, columns: Int, samplesPerPixel: Int, bitsAllocated: Int, frames: [Data]) {
            self.rows = rows
            self.columns = columns
            self.samplesPerPixel = samplesPerPixel
            self.bitsAllocated = bitsAllocated
            self.frames = frames
        }

        var frameLength: Int { rows * columns * samplesPerPixel * bitsAllocated / 8 }
    }

    /// The pixels of the image.
    public enum Pixels: Sendable {
        /// Decoded samples, stored native.
        case samples(Samples)
        /// A JPEG file, kept as it is.
        case jpeg(Data)
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The samples do not describe an image DICOM can hold here.
        case unsupportedSamples(String)
        /// The JPEG file cannot be kept as it is: its process has no DICOM
        /// Transfer Syntax, or its structure is not understood. Decode it
        /// and pass its samples instead.
        case unsupportedJPEG(String)
        /// A VL Photographic Image holds one frame of 8-bit samples.
        case notAPhotograph(String)

        public var description: String {
            switch self {
            case .unsupportedSamples(let reason): return "unsupported samples: \(reason)"
            case .unsupportedJPEG(let reason): return "JPEG kept as it is impossible: \(reason)"
            case .notAPhotograph(let reason): return "not a VL Photographic Image: \(reason)"
            }
        }
    }

    public var kind: Kind
    public var pixels: Pixels
    /// Derivation Description (0008,2111) of a Secondary Capture, or Image
    /// Comments (0020,4000): where the image comes from, such as its file name.
    public var origin: String
    /// The lossy compression decoded samples went through before, as a
    /// Lossy Image Compression Method (0028,2114) such as ISO_10918_1 for
    /// JPEG or ISO_23008_2 for HEVC; nil when none. A JPEG kept as it is
    /// says so itself.
    public var lossyMethod: String?

    /// - Parameters:
    ///   - kind: The IOD of the instance.
    ///   - pixels: Decoded samples, or a JPEG file kept as it is.
    ///   - origin: Where the image comes from, such as its file name.
    ///   - lossyMethod: The lossy compression decoded samples went through
    ///     before, such as ISO_10918_1; nil when none.
    public init(kind: Kind, pixels: Pixels, origin: String = "", lossyMethod: String? = nil) {
        self.kind = kind
        self.pixels = pixels
        self.origin = origin
        self.lossyMethod = lossyMethod
    }

    // MARK: - Instance

    /// A new instance holding the image.
    ///
    /// - Parameters:
    ///   - context: An instance of the same patient and study, whose Patient
    ///     and General Study attributes are copied; without it, a new study
    ///     is made with empty patient attributes.
    ///   - seriesInstanceUID: The series of the instance, to gather several
    ///     images in one series; a new series when nil.
    ///   - seriesNumber: Series Number (0020,0011).
    ///   - instanceNumber: Instance Number (0020,0013).
    ///   - date: The date and time of the conversion.
    /// - Returns: The Data Set, its Transfer Syntax the one its pixels need.
    /// - Throws: ``Failure`` when the pixels cannot be held as asked.
    public func dataSet(context: DataSet? = nil, seriesInstanceUID: String? = nil, seriesNumber: Int = 1,
                        instanceNumber: Int = 1, date: Date = Date()) throws -> DataSet {
        let image = try ImageDescription(pixels)
        if kind == .photograph {
            guard image.frames == 1 else { throw Failure.notAPhotograph("\(image.frames) frames") }
            guard image.bitsAllocated == 8 else { throw Failure.notAPhotograph("\(image.bitsAllocated)-bit samples") }
        }
        let sopClass = sopClassUID(image)
        let dataSet = DataSet()
        func set(_ name: String, _ value: String) { _ = dataSet.set(value: value, forTagName: name) }
        let (day, time) = DICOMNewInstance.dateAndTime(date)

        DICOMNewInstance.setCharacterSet(of: dataSet, texts: [origin], context: context)
        set("SOPClassUID", sopClass)
        set("SOPInstanceUID", DICOMNewInstance.newUID())
        DICOMNewInstance.setPatientAndStudy(of: dataSet, context: context, day: day, time: time)
        // General Series.
        set("Modality", kind == .photograph ? "XC" : "OT")
        set("SeriesInstanceUID", seriesInstanceUID ?? DICOMNewInstance.newUID())
        set("SeriesNumber", String(seriesNumber))
        // General Equipment, and SC Equipment.
        set("Manufacturer", "DcmSwift")
        if kind == .secondaryCapture {
            // Workstation: the image was made outside DICOM, then converted
            // (PS3.3 C.8.6.1, Conversion Type).
            set("ConversionType", "WSD")
            set("SecondaryCaptureDeviceManufacturer", "DcmSwift")
            set("SecondaryCaptureDeviceSoftwareVersions", DICOMImplementation.versionName)
            set("DateOfSecondaryCapture", day)
            set("TimeOfSecondaryCapture", time)
        }
        // General Image.
        set("InstanceNumber", String(instanceNumber))
        set("PatientOrientation", "")
        set("ContentDate", day)
        set("ContentTime", time)
        _ = dataSet.set(textValues: kind == .photograph ? ["ORIGINAL", "PRIMARY"] : ["DERIVED", "SECONDARY"],
                        forTagName: "ImageType")
        set("BurnedInAnnotation", "NO")
        if !origin.isEmpty {
            set(kind == .photograph ? "ImageComments" : "DerivationDescription", origin)
        }
        if kind == .photograph {
            // Acquisition Context: no context known (Type 2, empty).
            addEmptySequence("AcquisitionContextSequence", to: dataSet)
        }
        // Image Pixel.
        set("SamplesPerPixel", String(image.samplesPerPixel))
        set("PhotometricInterpretation", image.photometric)
        set("Rows", String(image.rows))
        set("Columns", String(image.columns))
        set("BitsAllocated", String(image.bitsAllocated))
        set("BitsStored", String(image.bitsStored))
        set("HighBit", String(image.bitsStored - 1))
        set("PixelRepresentation", "0")
        if image.samplesPerPixel > 1 { set("PlanarConfiguration", "0") }
        if image.frames > 1 {
            // Multi-frame, SC Multi-frame Image and Vector: the frames are
            // pages (C.8.6.3).
            set("NumberOfFrames", String(image.frames))
            if let pointer = DataElement(withTagName: "FrameIncrementPointer", dataset: dataSet) {
                pointer.vr = .AT
                _ = pointer.setValue(DataTag(withGroup: "0018", element: "2001"))
                dataSet.add(element: pointer)
            }
            _ = dataSet.set(textValues: (1...image.frames).map(String.init), forTagName: "PageNumberVector")
        }
        if image.frames > 1, image.photometric == "MONOCHROME2" {
            // Grayscale multi-frame SC: identity rescale and presentation,
            // and a window over the stored range (C.8.6.3, C.11.2).
            set("RescaleIntercept", "0")
            set("RescaleSlope", "1")
            set("RescaleType", "US")
            set("PresentationLUTShape", "IDENTITY")
            let top = (1 << image.bitsStored) - 1
            set("WindowCenter", String(format: "%.1f", Double(top) / 2 + 0.5))
            set("WindowWidth", String(top + 1))
        }
        if let method = image.isLossy ? "ISO_10918_1" : lossyMethod {
            // Once lossy, always: the history goes with the pixels (C.7.6.1.1.5).
            set("LossyImageCompression", "01")
            set("LossyImageCompressionMethod", method)
        }
        addPixelData(image, to: dataSet)
        dataSet.transferSyntax = TransferSyntax(image.transferSyntaxUID)
        dataSet.sortElements()
        return dataSet
    }

    /// The SOP Class of the instance (PS3.4 B.5).
    func sopClassUID(_ image: ImageDescription) -> String {
        if kind == .photograph { return "1.2.840.10008.5.1.4.1.1.77.1.4" }
        guard image.frames > 1 else { return "1.2.840.10008.5.1.4.1.1.7" }
        if image.samplesPerPixel == 3 { return "1.2.840.10008.5.1.4.1.1.7.4" }
        return image.bitsAllocated == 8 ? "1.2.840.10008.5.1.4.1.1.7.2" : "1.2.840.10008.5.1.4.1.1.7.3"
    }

    private func addPixelData(_ image: ImageDescription, to dataSet: DataSet) {
        let tag = DataTag(withGroup: "7fe0", element: "0010")
        switch pixels {
        case .samples(let samples):
            guard let element = DataElement(withTagName: "PixelData", dataset: dataSet) else { return }
            element.vr = samples.bitsAllocated == 8 ? .OB : .OW
            var bytes = samples.frames.reduce(into: Data()) { $0.append($1) }
            if bytes.count % 2 == 1 { bytes.append(0) }
            _ = element.setValue(bytes)
            dataSet.add(element: element)
        case .jpeg(let jpeg):
            // An empty Basic Offset Table, then the file as the one Fragment
            // of the one frame, padded to an even length (PS3.5 A.4).
            let sequence = PixelSequence(withTag: tag)
            sequence.vr = .OB
            sequence.length = -1
            sequence.dataset = dataSet
            for value in [Data(), jpeg.count % 2 == 1 ? jpeg + Data([0]) : jpeg] {
                let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
                item.data = value
                item.length = value.count
                sequence.items.append(item)
            }
            dataSet.add(element: sequence)
        }
    }

    private func addEmptySequence(_ name: String, to dataSet: DataSet) {
        guard let tag = DicomSpec.shared.dataTag(forName: name) else { return }
        let sequence = DataSequence(withTag: tag)
        sequence.vr = .SQ
        sequence.length = -1
        dataSet.add(element: sequence)
    }

    // MARK: - Description of the pixels

    /// The Image Pixel attributes the pixels call for, and their Transfer Syntax.
    struct ImageDescription {
        var rows: Int
        var columns: Int
        var samplesPerPixel: Int
        var bitsAllocated: Int
        var bitsStored: Int
        var photometric: String
        var frames: Int
        var transferSyntaxUID: String
        var isLossy: Bool

        init(_ pixels: Pixels) throws {
            switch pixels {
            case .samples(let samples):
                guard samples.rows > 0, samples.columns > 0, samples.rows <= 0xFFFF, samples.columns <= 0xFFFF else {
                    throw Failure.unsupportedSamples("\(samples.rows) × \(samples.columns) pixels")
                }
                guard [1, 3].contains(samples.samplesPerPixel) else {
                    throw Failure.unsupportedSamples("\(samples.samplesPerPixel) samples per pixel")
                }
                guard [8, 16].contains(samples.bitsAllocated) else {
                    throw Failure.unsupportedSamples("\(samples.bitsAllocated)-bit samples")
                }
                guard !samples.frames.isEmpty, samples.frames.allSatisfy({ $0.count == samples.frameLength }) else {
                    throw Failure.unsupportedSamples("frames of the wrong length")
                }
                if samples.frames.count > 1, samples.samplesPerPixel == 3, samples.bitsAllocated == 16 {
                    // No multi-frame Secondary Capture holds 16-bit color (A.8.5).
                    throw Failure.unsupportedSamples("16-bit color in several frames")
                }
                rows = samples.rows
                columns = samples.columns
                samplesPerPixel = samples.samplesPerPixel
                bitsAllocated = samples.bitsAllocated
                bitsStored = samples.bitsAllocated
                photometric = samples.samplesPerPixel == 3 ? "RGB" : "MONOCHROME2"
                frames = samples.frames.count
                transferSyntaxUID = TransferSyntax.explicitVRLittleEndian
                isLossy = false
            case .jpeg(let data):
                let header = try DICOMJPEGHeader(data)
                rows = header.rows
                columns = header.columns
                samplesPerPixel = header.components
                bitsAllocated = header.precision > 8 ? 16 : 8
                bitsStored = header.precision
                photometric = header.photometricInterpretation
                frames = 1
                transferSyntaxUID = header.transferSyntaxUID
                isLossy = true
            }
        }
    }
}

/// The frame header of a JPEG file (ISO/IEC 10918-1 B.2.2), and the DICOM
/// attributes it calls for when kept as it is (PS3.5 8.2.1).
public struct DICOMJPEGHeader: Sendable, Equatable {
    /// The Start Of Frame marker: 0xC0 baseline, 0xC1 extended sequential.
    public var process: UInt8
    public var precision: Int
    public var rows: Int
    public var columns: Int
    public var components: Int
    /// Horizontal and vertical sampling factors of each component.
    public var sampling: [(h: Int, v: Int)]
    /// The color transform of an Adobe APP14 segment: 0 RGB, 1 YCbCr; nil
    /// without one.
    public var adobeTransform: Int?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.process == rhs.process && lhs.precision == rhs.precision && lhs.rows == rhs.rows
            && lhs.columns == rhs.columns && lhs.components == rhs.components && lhs.adobeTransform == rhs.adobeTransform
            && lhs.sampling.map { [$0.h, $0.v] } == rhs.sampling.map { [$0.h, $0.v] }
    }

    /// Reads the header of a JPEG file.
    ///
    /// - Parameter data: The JPEG file.
    /// - Throws: ``DICOMDicomizedImage/Failure/unsupportedJPEG(_:)`` when the
    ///   file is not a JPEG of a process DICOM holds as it is: baseline
    ///   (Process 1) or extended sequential of 8 or 12 bits (Processes 2
    ///   and 4), Huffman coded, one or three components.
    public init(_ data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            throw DICOMDicomizedImage.Failure.unsupportedJPEG("no Start Of Image marker")
        }
        var position = 2
        var adobe: Int?
        while position + 4 <= bytes.count {
            guard bytes[position] == 0xFF else {
                throw DICOMDicomizedImage.Failure.unsupportedJPEG("no marker at offset \(position)")
            }
            let marker = bytes[position + 1]
            if marker == 0xFF { position += 1; continue }  // fill byte
            let length = Int(bytes[position + 2]) << 8 | Int(bytes[position + 3])
            let segment = position + 4
            guard length >= 2, segment + length - 2 <= bytes.count else {
                throw DICOMDicomizedImage.Failure.unsupportedJPEG("segment 0x\(String(marker, radix: 16, uppercase: true)) cut short")
            }
            if marker == 0xEE, length >= 14, Array(bytes[segment..<segment + 5]) == Array("Adobe".utf8) {
                adobe = Int(bytes[segment + 11])
            }
            switch marker {
            case 0xC0, 0xC1:
                guard length >= 8 else { throw DICOMDicomizedImage.Failure.unsupportedJPEG("frame header cut short") }
                process = marker
                precision = Int(bytes[segment])
                rows = Int(bytes[segment + 1]) << 8 | Int(bytes[segment + 2])
                columns = Int(bytes[segment + 3]) << 8 | Int(bytes[segment + 4])
                components = Int(bytes[segment + 5])
                guard length >= 8 + 3 * components else {
                    throw DICOMDicomizedImage.Failure.unsupportedJPEG("frame header cut short")
                }
                sampling = (0..<components).map {
                    let factors = bytes[segment + 6 + 3 * $0 + 1]
                    return (h: Int(factors >> 4), v: Int(factors & 0x0F))
                }
                adobeTransform = adobe
                // An APP14 segment after the frame header still counts.
                var later = segment + length - 2
                while adobeTransform == nil, later + 4 <= bytes.count, bytes[later] == 0xFF, bytes[later + 1] != 0xDA {
                    let size = Int(bytes[later + 2]) << 8 | Int(bytes[later + 3])
                    if bytes[later + 1] == 0xEE, size >= 14, later + 4 + 12 <= bytes.count,
                       Array(bytes[later + 4..<later + 9]) == Array("Adobe".utf8) {
                        adobeTransform = Int(bytes[later + 4 + 11])
                    }
                    later += 2 + size
                }
                guard [1, 3].contains(components) else {
                    throw DICOMDicomizedImage.Failure.unsupportedJPEG("\(components) components")
                }
                guard precision == 8 || (precision == 12 && process == 0xC1) else {
                    throw DICOMDicomizedImage.Failure.unsupportedJPEG("\(precision)-bit samples")
                }
                guard rows > 0 else {
                    throw DICOMDicomizedImage.Failure.unsupportedJPEG("the number of lines comes after the scan (DNL)")
                }
                return
            case 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF:
                let names: [UInt8: String] = [0xC2: "progressive", 0xC3: "lossless", 0xC9: "arithmetic coded",
                                              0xCA: "progressive arithmetic coded", 0xCB: "lossless arithmetic coded"]
                throw DICOMDicomizedImage.Failure.unsupportedJPEG("\(names[marker] ?? "hierarchical") process")
            case 0xDA, 0xD9:
                throw DICOMDicomizedImage.Failure.unsupportedJPEG("no frame header before the scan")
            default:
                position = segment + length - 2
            }
        }
        throw DICOMDicomizedImage.Failure.unsupportedJPEG("no frame header")
    }

    /// The Transfer Syntax of the process: JPEG Baseline (Process 1) for an
    /// 8-bit baseline file, JPEG Extended (Process 2 & 4) otherwise.
    public var transferSyntaxUID: String {
        process == 0xC0 ? "1.2.840.10008.1.2.4.50" : "1.2.840.10008.1.2.4.51"
    }

    /// The Photometric Interpretation of the file as it is (PS3.5 8.2.1):
    /// MONOCHROME2 for one component; three are RGB when an Adobe segment
    /// says so, otherwise YCbCr: YBR_FULL_422 with chrominance subsampled,
    /// YBR_FULL without.
    public var photometricInterpretation: String {
        guard components == 3 else { return "MONOCHROME2" }
        if adobeTransform == 0 { return "RGB" }
        let luma = sampling[0]
        let subsampled = sampling.dropFirst().contains { $0.h < luma.h || $0.v < luma.v }
        return subsampled ? "YBR_FULL_422" : "YBR_FULL"
    }
}
