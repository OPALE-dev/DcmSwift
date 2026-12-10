//
//  DICOMRTStructureSetMaking.swift
//  DcmSwift
//
//  An RT Structure Set made from masks of source images (PS3.3 A.19,
//  C.8.8.5 Structure Set, C.8.8.6 ROI Contour, C.8.8.8 RT ROI
//  Observations): each ROI as the closed contours of its pixels on each
//  image, along the edges of the pixels, so that filling them gives the
//  pixels back.
//

import Foundation

public enum DICOMMaskContours {
    /// The closed contours of a mask, along the edges of its pixels: the
    /// center of pixel (column, row) is at (column, row), its corners half
    /// a pixel away. A hole is a contour of its own, inside another; the
    /// points along a straight edge are left out.
    ///
    /// - Parameters:
    ///   - mask: row by row, `columns × rows` values.
    ///   - columns: the columns of the mask.
    ///   - rows: the rows of the mask.
    public static func contours(of mask: [Bool], columns: Int, rows: Int) -> [[(x: Double, y: Double)]] {
        guard columns > 0, rows > 0, mask.count == columns * rows else { return [] }
        let inside = { (column: Int, row: Int) in column >= 0 && row >= 0 && column < columns && row < rows && mask[row * columns + column] }
        // The corners, numbered row by row on a grid one larger than the pixels; each edge leaves a corner for the next,
        // the pixel inside on its right as it is walked.
        let width = columns + 1
        var next: [Int: [Int]] = [:]
        for row in 0..<rows {
            for column in 0..<columns where mask[row * columns + column] {
                let topLeft = row * width + column, topRight = topLeft + 1, bottomLeft = topLeft + width, bottomRight = bottomLeft + 1
                if !inside(column, row - 1) { next[topLeft, default: []].append(topRight) }
                if !inside(column + 1, row) { next[topRight, default: []].append(bottomRight) }
                if !inside(column, row + 1) { next[bottomRight, default: []].append(bottomLeft) }
                if !inside(column - 1, row) { next[bottomLeft, default: []].append(topLeft) }
            }
        }
        var contours: [[(x: Double, y: Double)]] = []
        for start in next.keys.sorted() {
            while let first = next[start]?.popLast() {
                var corners = [start], current = first
                while current != start {
                    corners.append(current)
                    guard let following = next[current]?.popLast() else { break }
                    current = following
                }
                // The corners along a straight edge say nothing.
                var kept: [Int] = []
                for (index, corner) in corners.enumerated() {
                    let before = corners[(index + corners.count - 1) % corners.count], after = corners[(index + 1) % corners.count]
                    if corner - before != after - corner { kept.append(corner) }
                }
                if kept.count >= 3 { contours.append(kept.map { (Double($0 % width) - 0.5, Double($0 / width) - 0.5) }) }
            }
        }
        return contours
    }
}

extension DICOMRTStructureSet {
    /// The description of an ROI to make.
    public struct ROIDescription: Sendable {
        public var name: String
        /// ROI Display Color, RGB from 0 to 255.
        public var color: (red: Int, green: Int, blue: Int)?
        /// AUTOMATIC, SEMIAUTOMATIC, or MANUAL.
        public var generationAlgorithm: String
        /// RT ROI Interpreted Type, such as GTV or ORGAN; empty when unknown.
        public var interpretedType: String
        /// Its mask on each source image, row by row, or nil when it is absent there.
        public var masks: [[Bool]?]

        public init(name: String, color: (red: Int, green: Int, blue: Int)? = nil, generationAlgorithm: String = "MANUAL",
                    interpretedType: String = "", masks: [[Bool]?]) {
            self.name = name
            self.color = color
            self.generationAlgorithm = generationAlgorithm
            self.interpretedType = interpretedType
            self.masks = masks
        }
    }

    public struct MakingError: Error, CustomStringConvertible {
        public let description: String
    }

    /// An RT Structure Set of ROIs given as masks of source images of one
    /// series and Frame of Reference: on each image, the CLOSED_PLANAR
    /// contours of the pixels of the ROI, in the patient, with the image
    /// they were drawn on. ROIs are numbered from 1 in the order given.
    ///
    /// - Parameters:
    ///   - sources: the images the masks are drawn on, in order.
    ///   - sourceFrames: when the sources are frames of multi-frame
    ///     images, the frame of each, from 0: placed by its functional groups
    ///     and referenced with its Referenced Frame Number (C.8.8.5.3).
    ///   - rois: the ROIs, each with a mask for every source.
    ///   - label: Structure Set Label (3006,0002).
    ///   - seriesNumber: Series Number (0020,0011).
    ///   - instanceNumber: Instance Number (0020,0013).
    /// - Returns: the RT Structure Set.
    /// - Throws: ``MakingError`` when the sources cannot be placed or the masks do not match them.
    public static func make(sources: [DataSet], sourceFrames: [Int]? = nil, rois: [ROIDescription], label: String = "ROIS",
                            seriesNumber: Int = 1, instanceNumber: Int = 1) throws -> DataSet {
        guard let first = sources.first else { throw MakingError(description: "no source image") }
        if let sourceFrames, sourceFrames.count != sources.count {
            throw MakingError(description: "one frame per source image is needed")
        }
        let geometries = sources.indices.map { DICOMImageGeometry(dataset: sources[$0], frame: sourceFrames?[$0] ?? 0) }
        guard let frameOfReference = first.string(forTag: "FrameOfReferenceUID"), !frameOfReference.isEmpty else {
            throw MakingError(description: "the source images have no Frame of Reference")
        }
        guard !rois.isEmpty, rois.allSatisfy({ $0.masks.count == sources.count }) else {
            throw MakingError(description: "one mask per ROI and source image is needed")
        }
        // The contours of each ROI on each image, in the patient.
        var contours: [[(image: Int, points: [[Double]])]] = []
        for roi in rois {
            var found: [(image: Int, points: [[Double]])] = []
            for (image, mask) in roi.masks.enumerated() {
                guard let mask else { continue }
                guard let geometry = geometries[image], mask.count == geometry.columns * geometry.rows else {
                    throw MakingError(description: "source image \(image + 1) lacks its plane, or its mask is not of its size")
                }
                for contour in DICOMMaskContours.contours(of: mask, columns: geometry.columns, rows: geometry.rows) {
                    found.append((image, contour.map { geometry.patientPosition(of: .init(column: $0.x, row: $0.y)) }))
                }
            }
            contours.append(found)
        }
        guard contours.contains(where: { !$0.isEmpty }) else { throw MakingError(description: "every mask is empty") }

        let builder = DICOMDataSetBuilder()
        let (day, time) = DICOMDataSetBuilder.dateAndTime()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.481.3")
        builder.set("SOPInstanceUID", DICOMDataSetBuilder.newUID())
        // Patient, General Study.
        builder.copy(["PatientName", "PatientID", "PatientBirthDate", "PatientSex", "StudyInstanceUID", "StudyDate",
                      "StudyTime", "ReferringPhysicianName", "StudyID", "AccessionNumber"], from: first)
        builder.copy(["SpecificCharacterSet"], from: first, empty: false)
        // RT Series, General Equipment.
        builder.set("Modality", "RTSTRUCT")
        builder.set("SeriesInstanceUID", DICOMDataSetBuilder.newUID())
        builder.set("SeriesNumber", String(seriesNumber))
        builder.set("OperatorsName", "")
        builder.set("Manufacturer", "DcmSwift")
        builder.set("ManufacturerModelName", "DcmSwift")
        builder.set("SoftwareVersions", DICOMImplementation.versionName)
        // Structure Set.
        builder.set("InstanceNumber", String(instanceNumber))
        builder.set("StructureSetLabel", String(label.prefix(16)))
        builder.set("StructureSetDate", day)
        builder.set("StructureSetTime", time)
        let image = { (item: DataItem, index: Int) in
            let source = sources[index]
            builder.set("ReferencedSOPClassUID", source.string(forTag: "SOPClassUID") ?? "", in: item)
            builder.set("ReferencedSOPInstanceUID", source.string(forTag: "SOPInstanceUID") ?? "", in: item)
            if let sourceFrames { builder.set("ReferencedFrameNumber", String(sourceFrames[index] + 1), in: item) }
        }
        builder.sequence("ReferencedFrameOfReferenceSequence", items: [{ frame in
            builder.set("FrameOfReferenceUID", frameOfReference, in: frame)
            builder.sequence("RTReferencedStudySequence", in: frame, items: [{ study in
                // Detached Study Management, as PS3.3 C.8.8.5 names the study.
                builder.set("ReferencedSOPClassUID", "1.2.840.10008.3.1.2.3.1", in: study)
                builder.set("ReferencedSOPInstanceUID", first.string(forTag: "StudyInstanceUID") ?? "", in: study)
                builder.sequence("RTReferencedSeriesSequence", in: study, items: [{ series in
                    builder.set("SeriesInstanceUID", first.string(forTag: "SeriesInstanceUID") ?? "", in: series)
                    builder.sequence("ContourImageSequence", in: series, items: sources.indices.map { index in { image($0, index) } })
                }])
            }])
        }])
        builder.sequence("StructureSetROISequence", items: rois.enumerated().map { index, roi in
            { item in
                builder.set("ROINumber", String(index + 1), in: item)
                builder.set("ReferencedFrameOfReferenceUID", frameOfReference, in: item)
                builder.set("ROIName", roi.name, in: item)
                builder.set("ROIGenerationAlgorithm", roi.generationAlgorithm, in: item)
            }
        })
        // ROI Contour.
        let number = { (value: Double) -> String in
            var text = String(format: "%.4f", value)
            while text.contains("."), text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text == "-0" ? "0" : text
        }
        builder.sequence("ROIContourSequence", items: rois.enumerated().map { index, roi in
            { item in
                builder.set("ReferencedROINumber", String(index + 1), in: item)
                if let color = roi.color { builder.set("ROIDisplayColor", [String(color.red), String(color.green), String(color.blue)], in: item) }
                builder.sequence("ContourSequence", in: item, items: contours[index].map { contour in
                    { shape in
                        builder.sequence("ContourImageSequence", in: shape, items: [{ image($0, contour.image) }])
                        builder.set("ContourGeometricType", "CLOSED_PLANAR", in: shape)
                        builder.set("NumberOfContourPoints", String(contour.points.count), in: shape)
                        builder.set("ContourData", contour.points.flatMap { $0.map(number) }, in: shape)
                    }
                })
            }
        })
        // RT ROI Observations.
        builder.sequence("RTROIObservationsSequence", items: rois.enumerated().map { index, roi in
            { item in
                builder.set("ObservationNumber", String(index + 1), in: item)
                builder.set("ReferencedROINumber", String(index + 1), in: item)
                builder.set("RTROIInterpretedType", roi.interpretedType, in: item)
                builder.set("ROIInterpreter", "", in: item)
            }
        })
        builder.set("ApprovalStatus", "UNAPPROVED")
        return builder.finish()
    }
}
