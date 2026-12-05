import Foundation

extension DICOMParametricMap {
    public typealias MakingError = DICOMSegmentation.MakingError

    /// How the values of a map are stored (PS3.3 C.8.32.2).
    public enum Encoding: Sendable {
        /// Float Pixel Data (7FE0,0008), 32 bits, the values as they are.
        case float
        /// Double Float Pixel Data (7FE0,0009), 64 bits.
        case double
        /// Pixel Data on 16 unsigned bits, the values from their lowest to
        /// their highest mapped by the Real World Value Slope and Intercept.
        case integer
    }

    /// What the values of a map are: the Real World Value Mapping of its
    /// frames (PS3.3 C.7.6.16.2.11).
    public struct Quantity: Sendable {
        /// LUT Label (0040,9210), 16 characters at most.
        public var label: String
        /// LUT Explanation (0028,3003).
        public var explanation: String
        /// Measurement Units Code Sequence (0040,08EA): a UCUM code (CID 7181).
        public var units: DICOMCode
        /// The quantity, written as the Quantity Definition Sequence
        /// (0040,9220) (CID 7180); none when nil.
        public var quantity: DICOMCode?

        /// - Parameters:
        ///   - label: LUT Label (0040,9210).
        ///   - explanation: LUT Explanation (0028,3003).
        ///   - units: the UCUM units.
        ///   - quantity: the Quantity Definition, if any.
        public init(label: String, explanation: String, units: DICOMCode, quantity: DICOMCode? = nil) {
            self.label = label
            self.explanation = explanation
            self.units = units
            self.quantity = quantity
        }

        /// SUVbw, in g/ml, coded as in PS3.16 CID 85.
        public static let suvBodyWeight = Quantity(
            label: "SUVbw", explanation: "Standardized Uptake Value body weight",
            units: DICOMCode("g/ml{SUVbw}", scheme: "UCUM", meaning: "Standardized Uptake Value body weight"),
            quantity: DICOMCode("126401", scheme: "DCM", meaning: "SUVbw"))
    }

    /// A Parametric Map (PS3.3 A.75) of source images of one series and
    /// geometry, one frame per source image: `values[image]` holds, row by
    /// row, the values of the map on a source image, pixel for pixel.
    ///
    /// - Parameters:
    ///   - sources: the source images, of one series and geometry, in a
    ///     Frame of Reference.
    ///   - sourceFrames: when the sources are frames of multi-frame images,
    ///     the frame of each, from 0. Nil for single-frame images.
    ///   - values: the values of the map on each source image.
    ///   - quantity: what the values are, and their units.
    ///   - derivation: how the values were derived from the sources
    ///     (Derivation Code Sequence, CID 7203).
    ///   - encoding: how the values are stored.
    ///   - seriesNumber: Series Number (0020,0011) of the new series.
    ///   - instanceNumber: Instance Number (0020,0013).
    ///   - contentLabel: Content Label (0070,0080), a code string.
    ///   - contentDescription: Content Description (0070,0081).
    ///   - contentQualification: PRODUCT, RESEARCH, or SERVICE (0018,9004).
    /// - Throws: ``MakingError`` with what the IOD requires and is missing:
    ///   a Frame of Reference, the plane of a source image, a value of each
    ///   pixel, a finite value.
    public static func make(
        sources: [DataSet], sourceFrames: [Int]? = nil, values: [[Double]], quantity: Quantity, derivation: DICOMCode,
        encoding: Encoding = .float, seriesNumber: Int = 1, instanceNumber: Int = 1,
        contentLabel: String = "MAP", contentDescription: String = "", contentQualification: String = "RESEARCH"
    ) throws -> DataSet {
        guard let first = sources.first else { throw MakingError(description: "no source image") }
        guard !(first.string(forTag: "FrameOfReferenceUID") ?? "").trimmingCharacters(in: .whitespaces).isEmpty else {
            throw MakingError(description: "the source images have no Frame of Reference UID (0020,0052), which a Parametric Map requires")
        }
        guard !quantity.label.isEmpty, quantity.label.count <= 16 else {
            throw MakingError(description: "the LUT Label (0040,9210) has 1 to 16 characters")
        }
        guard !quantity.explanation.isEmpty, !quantity.units.value.isEmpty else {
            throw MakingError(description: "the LUT Explanation (0028,3003) and the units are required")
        }
        guard ["PRODUCT", "RESEARCH", "SERVICE"].contains(contentQualification) else {
            throw MakingError(description: "the Content Qualification is PRODUCT, RESEARCH, or SERVICE")
        }
        let planes = try DICOMSourcePlanes(sources: sources, sourceFrames: sourceFrames, strict: true)
        let size = planes.rows * planes.columns
        guard values.count == sources.count, values.allSatisfy({ $0.count == size }) else {
            throw MakingError(description: "one map of \(planes.rows) x \(planes.columns) per source image is needed")
        }
        guard values.allSatisfy({ $0.allSatisfy(\.isFinite) }) else { throw MakingError(description: "a value is not finite") }
        let lowest = values.lazy.compactMap { $0.min() }.min() ?? 0
        let highest = values.lazy.compactMap { $0.max() }.max() ?? 0
        if encoding == .float, max(abs(lowest), abs(highest)) > Double(Float.greatestFiniteMagnitude) {
            throw MakingError(description: "a value is beyond the range of 32-bit floats")
        }

        let builder = DICOMDataSetBuilder()
        let modality = first.string(forTag: "Modality")?.trimmingCharacters(in: .whitespaces)
        builder.derivedImage(of: first, sopClassUID: sopClassUID, modality: modality.flatMap { $0.isEmpty ? nil : $0 } ?? "OT",
                             seriesNumber: seriesNumber, instanceNumber: instanceNumber, contentLabel: contentLabel,
                             contentDescription: contentDescription, imageType: ["DERIVED", "PRIMARY", "VOLUME", "QUANTITY"])
        // Parametric Map Image.
        builder.set("PixelPresentation", "MONOCHROME")
        builder.set("PresentationLUTShape", "IDENTITY")
        builder.set("BurnedInAnnotation", "NO")
        builder.set("RecognizableVisualFeatures", "NO")
        builder.set("ContentQualification", contentQualification)
        builder.sequence("AcquisitionContextSequence", items: [])
        builder.set("SamplesPerPixel", UInt16(1), vr: .US)
        builder.set("PhotometricInterpretation", "MONOCHROME2")
        builder.set("Rows", UInt16(planes.rows), vr: .US)
        builder.set("Columns", UInt16(planes.columns), vr: .US)
        builder.set("NumberOfFrames", String(sources.count))
        builder.dimensions([("00200032", "00209113")])

        // The stored values, and how they map to the values.
        let slope: Double, intercept: Double
        let window: (center: Double, width: Double)
        switch encoding {
        case .float, .double:
            slope = 1
            intercept = 0
            window = ((lowest + highest) / 2, max(highest - lowest, 1e-6))
            builder.set("BitsAllocated", UInt16(encoding == .float ? 32 : 64), vr: .US)
        case .integer:
            intercept = lowest
            slope = highest > lowest ? (highest - lowest) / 65535 : 1
            window = (32767.5, 65536)
            builder.set("BitsAllocated", UInt16(16), vr: .US)
            builder.set("BitsStored", UInt16(16), vr: .US)
            builder.set("HighBit", UInt16(15), vr: .US)
            builder.set("PixelRepresentation", UInt16(0), vr: .US)
        }
        let double = { (value: Double) in Data(withUnsafeBytes(of: value.bitPattern.littleEndian) { Array($0) }) }
        builder.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
            builder.planeGroups(planes, in: shared)
            builder.sequence("PixelValueTransformationSequence", in: shared, items: [{ item in
                builder.set("RescaleIntercept", "0", in: item)
                builder.set("RescaleSlope", "1", in: item)
                builder.set("RescaleType", "US", in: item)
            }])
            builder.sequence("FrameVOILUTSequence", in: shared, items: [{ item in
                builder.set("WindowCenter", DICOMSourcePlanes.decimal(window.center), in: item)
                builder.set("WindowWidth", DICOMSourcePlanes.decimal(window.width), in: item)
            }])
            builder.sequence("RealWorldValueMappingSequence", in: shared, items: [{ item in
                if encoding == .integer {
                    builder.set("RealWorldValueFirstValueMapped", UInt16(0), vr: .US, in: item)
                    builder.set("RealWorldValueLastValueMapped", UInt16(65535), vr: .US, in: item)
                } else {
                    builder.set("DoubleFloatRealWorldValueFirstValueMapped", double(lowest), vr: .FD, in: item)
                    builder.set("DoubleFloatRealWorldValueLastValueMapped", double(highest), vr: .FD, in: item)
                }
                builder.set("RealWorldValueIntercept", double(intercept), vr: .FD, in: item)
                builder.set("RealWorldValueSlope", double(slope), vr: .FD, in: item)
                builder.set("LUTExplanation", quantity.explanation, in: item)
                builder.set("LUTLabel", quantity.label, in: item)
                builder.code("MeasurementUnitsCodeSequence", quantity.units, in: item)
                if let code = quantity.quantity {
                    builder.sequence("QuantityDefinitionSequence", in: item, items: [{ definition in
                        builder.set("ValueType", "CODE", in: definition)
                        builder.code("ConceptNameCodeSequence", DICOMCode("246205007", scheme: "SCT", meaning: "Quantity"), in: definition)
                        builder.code("ConceptCodeSequence", code, in: definition)
                    }])
                }
            }])
            builder.sequence("ParametricMapFrameTypeSequence", in: shared, items: [{ item in
                builder.set("FrameType", ["DERIVED", "PRIMARY", "VOLUME", "QUANTITY"], in: item)
            }])
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: sources.indices.map { image in
            { group in
                builder.derivationImage(of: sources[image], frame: sourceFrames?[image], code: derivation, in: group)
                builder.sequence("FrameContentSequence", in: group, items: [{ content in
                    let index = UInt32(planes.positionIndex[image])
                    builder.set("DimensionIndexValues", Data((0..<4).map { UInt8(truncatingIfNeeded: index >> UInt32($0 * 8)) }),
                                vr: .UL, in: content)
                }])
                builder.sequence("PlanePositionSequence", in: group, items: [{ item in
                    builder.set("ImagePositionPatient", planes.positions[image], in: item)
                }])
            }
        })
        builder.commonInstanceReference(sources)

        // Pixels, little endian, frame after frame.
        var data = Data()
        switch encoding {
        case .float:
            data.reserveCapacity(values.count * size * 4)
            for frame in values { for value in frame { withUnsafeBytes(of: Float(value).bitPattern.littleEndian) { data.append(contentsOf: $0) } } }
            builder.set("FloatPixelData", data, vr: .OF)
        case .double:
            data.reserveCapacity(values.count * size * 8)
            for frame in values { for value in frame { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } } }
            builder.set("DoubleFloatPixelData", data, vr: .OD)
        case .integer:
            data.reserveCapacity(values.count * size * 2)
            for frame in values {
                for value in frame {
                    let stored = UInt16(min(65535, max(0, ((value - intercept) / slope).rounded())))
                    data.append(contentsOf: [UInt8(stored & 0xFF), UInt8(stored >> 8)])
                }
            }
            builder.set("PixelData", data, vr: .OW)
        }
        return builder.finish()
    }
}
