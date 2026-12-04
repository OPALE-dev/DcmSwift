//
//  DICOMRealWorldValueMapping.swift
//  DcmSwift
//
//  The Real World Value Mapping Macro (PS3.3 C.7.6.16.2.11): what the
//  stored values of an image stand for, in a unit, by a slope and an
//  intercept or by a table, over a range of stored values. It is found in
//  an image, at its top level or in its Functional Groups, and in a Real
//  World Value Mapping object (A.46, C.25.2), which gives mappings to the
//  images it names.
//

import Foundation

/// An Item of a Real World Value Mapping Sequence (0040,9096).
public struct DICOMRealWorldValueMapping: Sendable, Equatable {
    /// LUT Label (0040,9210) and LUT Explanation (0028,3003).
    public let label: String?
    public let explanation: String?
    /// Measurement Units Code Sequence (0040,08EA).
    public let units: DICOMCode?
    /// What is measured: the concept of the first Item of Quantity Definition Sequence (0040,9220).
    public let quantity: DICOMCode?
    /// The stored values mapped, both ends included: Real World Value First
    /// and Last Value Mapped, or their Double Float forms; nil when the
    /// Item gives none: every stored value is then mapped.
    public let firstValueMapped: Double?
    public let lastValueMapped: Double?
    /// Real World Value Slope and Intercept; nil when the Item maps by a table.
    public let slope: Double?
    public let intercept: Double?
    /// Real World Value LUT Data (0040,9212): the value of each stored value from the first one mapped.
    public let lutData: [Double]

    /// Whether the Item maps by a table.
    public var isTable: Bool { slope == nil && !lutData.isEmpty }

    /// The unit as written beside a value: its code value (UCUM), else its meaning.
    public var unitText: String? { units.map { $0.value.isEmpty ? $0.meaning : $0.value } }

    /// The real world value of a stored value; nil outside the range mapped,
    /// or when the Item gives neither a slope nor a table.
    /// - Parameter stored: a stored value of the image.
    public func value(ofStored stored: Double) -> Double? {
        if let firstValueMapped, stored < firstValueMapped { return nil }
        if let lastValueMapped, stored > lastValueMapped { return nil }
        if let slope { return stored * slope + (intercept ?? 0) }
        guard !lutData.isEmpty else { return nil }
        let index = Int((stored - (firstValueMapped ?? 0)).rounded())
        return lutData.indices.contains(index) ? lutData[index] : nil
    }

    /// An Item of a Real World Value Mapping Sequence; nil when it maps nothing.
    /// - Parameter item: the Item.
    public init?(item: DataItem) {
        func text(_ name: String) -> String? {
            let value = item.element(withName: name)?.decodedTexts?.first?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value?.isEmpty == false ? value : nil
        }
        func number(_ name: String) -> Double? { item.element(withName: name)?.decodedNumbers.first }
        func code(_ element: DataElement?) -> DICOMCode? { (element as? DataSequence)?.items.first.flatMap(DICOMCode.init(item:)) }
        label = text("LUTLabel")
        explanation = text("LUTExplanation")
        units = code(item.element(withName: "MeasurementUnitsCodeSequence"))
        quantity = (item.element(withName: "QuantityDefinitionSequence") as? DataSequence)?.items.first
            .flatMap { code($0.element(withName: "ConceptCodeSequence")) }
        firstValueMapped = number("DoubleFloatRealWorldValueFirstValueMapped") ?? number("RealWorldValueFirstValueMapped")
        lastValueMapped = number("DoubleFloatRealWorldValueLastValueMapped") ?? number("RealWorldValueLastValueMapped")
        slope = number("RealWorldValueSlope")
        intercept = number("RealWorldValueIntercept")
        lutData = slope == nil ? item.element(withName: "RealWorldValueLUTData")?.decodedNumbers ?? [] : []
        guard slope != nil || !lutData.isEmpty else { return nil }
    }

    /// The Items of a Real World Value Mapping Sequence.
    static func mappings(in element: DataElement?) -> [DICOMRealWorldValueMapping] {
        ((element as? DataSequence)?.items ?? []).compactMap(DICOMRealWorldValueMapping.init(item:))
    }

    /// The mappings an image holds for one of its frames: those of its
    /// frame in the Per-Frame Functional Groups, else those shared by its
    /// frames, else those at its top level.
    /// - Parameters:
    ///   - dataSet: the Data Set of the image.
    ///   - frame: the frame, from 0.
    public static func mappings(of dataSet: DataSet, frame: Int = 0) -> [DICOMRealWorldValueMapping] {
        let perFrame = (dataSet.element(forTagName: "PerFrameFunctionalGroupsSequence") as? DataSequence)?.items ?? []
        if perFrame.indices.contains(frame) {
            let found = mappings(in: perFrame[frame].element(withName: "RealWorldValueMappingSequence"))
            if !found.isEmpty { return found }
        }
        if let shared = (dataSet.element(forTagName: "SharedFunctionalGroupsSequence") as? DataSequence)?.items.first {
            let found = mappings(in: shared.element(withName: "RealWorldValueMappingSequence"))
            if !found.isEmpty { return found }
        }
        return mappings(in: dataSet.element(forTagName: "RealWorldValueMappingSequence"))
    }
}

/// A Real World Value Mapping object: mappings, each for images it names (PS3.3 A.46, C.25.2).
public struct DICOMRealWorldValueMappingObject: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.67"

    /// An image the mappings of an Item apply to.
    public struct ImageReference: Sendable, Equatable {
        public let sopInstanceUID: String
        /// Referenced Frame Number, from 1; empty for every frame.
        public let frames: [Int]
    }

    /// An Item of Referenced Image Real World Value Mapping Sequence (0040,9094).
    public struct Group: Sendable {
        public let mappings: [DICOMRealWorldValueMapping]
        public let images: [ImageReference]
    }

    public let contentLabel: String?
    public let contentDescription: String?
    public let groups: [Group]

    /// The mappings the object gives to a frame of an image.
    /// - Parameters:
    ///   - sopInstanceUID: the SOP Instance UID of the image.
    ///   - frame: the frame, from 0.
    public func mappings(for sopInstanceUID: String, frame: Int = 0) -> [DICOMRealWorldValueMapping] {
        groups.filter { group in
            group.images.contains { $0.sopInstanceUID == sopInstanceUID && ($0.frames.isEmpty || $0.frames.contains(frame + 1)) }
        }.flatMap(\.mappings)
    }

    /// The SOP Instance UIDs of the images the object gives mappings to.
    public var referencedSOPInstanceUIDs: Set<String> { Set(groups.flatMap { $0.images.map(\.sopInstanceUID) }) }

    /// A Real World Value Mapping object; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        func trimmed(_ text: String?) -> String? {
            let value = text?.trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
            return value?.isEmpty == false ? value : nil
        }
        guard trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        contentLabel = trimmed(dataSet.string(forTag: "ContentLabel"))
        contentDescription = trimmed(dataSet.string(forTag: "ContentDescription"))
        groups = ((dataSet.element(forTagName: "ReferencedImageRealWorldValueMappingSequence") as? DataSequence)?.items ?? []).map { item in
            let images = ((item.element(withName: "ReferencedImageSequence") as? DataSequence)?.items ?? []).compactMap { image -> ImageReference? in
                guard let uid = trimmed(image.element(withName: "ReferencedSOPInstanceUID")?.decodedTexts?.first) else { return nil }
                return ImageReference(sopInstanceUID: uid,
                                      frames: image.element(withName: "ReferencedFrameNumber")?.decodedNumbers.map { Int($0) } ?? [])
            }
            return Group(mappings: DICOMRealWorldValueMapping.mappings(in: item.element(withName: "RealWorldValueMappingSequence")),
                         images: images)
        }
    }
}
