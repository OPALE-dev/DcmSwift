//
//  DICOMStereometricRelationship.swift
//  DcmSwift
//
//  A Stereometric Relationship (PS3.3 A.43, C.8.18): the left and right
//  images of stereo pairs of ophthalmic or visible light photographs, and how
//  the right image lies over the left one for an optimal display. Read
//  tolerantly: a pair without both images is left out and said, the other
//  deviations are said and the pair kept.
//

import Foundation

public struct DICOMStereometricRelationship: Sendable {
    public static let sopClassUID = "1.2.840.10008.5.1.4.1.1.77.1.5.3"

    /// An image of a pair: the Image SOP Instance Reference Macro (PS3.3 Table 10-3).
    public struct Image: Sendable, Equatable {
        /// Referenced SOP Class UID (0008,1150).
        public let sopClassUID: String?
        /// Referenced SOP Instance UID (0008,1155).
        public let sopInstanceUID: String
        /// Referenced Frame Number (0008,1160), from 1; empty for an image of one frame, or for all of its frames.
        public let frames: [Int]

        /// An image of a pair.
        /// - Parameters:
        ///   - sopClassUID: its Referenced SOP Class UID.
        ///   - sopInstanceUID: its Referenced SOP Instance UID.
        ///   - frames: its Referenced Frame Numbers, from 1.
        public init(sopClassUID: String?, sopInstanceUID: String, frames: [Int] = []) {
            self.sopClassUID = sopClassUID
            self.sopInstanceUID = sopInstanceUID
            self.frames = frames
        }
    }

    /// An Item of the Stereo Pairs Sequence (0022,0020).
    public struct Pair: Sendable, Equatable {
        public let left: Image
        public let right: Image
        /// Stereo Baseline Angle (0022,0010): the stereo separation angle, in degrees.
        public let baselineAngle: Double?
        /// Stereo Baseline Displacement (0022,0011): the horizontal displacement of the instrument between the images, in millimeters.
        public let baselineDisplacement: Double?
        /// Stereo Horizontal Pixel Offset (0022,0012): the right image displaced to the right of the left one, in pixels.
        public let horizontalPixelOffset: Double?
        /// Stereo Vertical Pixel Offset (0022,0013): the right image displaced downwards, in pixels.
        public let verticalPixelOffset: Double?
        /// Stereo Rotation (0022,0014): the right image turned counterclockwise about its center, in degrees.
        public let rotation: Double?

        /// A pair, as an Item gives it.
        /// - Parameters:
        ///   - left: the left image.
        ///   - right: the right image.
        ///   - baselineAngle: Stereo Baseline Angle, in degrees.
        ///   - baselineDisplacement: Stereo Baseline Displacement, in millimeters.
        ///   - horizontalPixelOffset: Stereo Horizontal Pixel Offset, in pixels.
        ///   - verticalPixelOffset: Stereo Vertical Pixel Offset, in pixels.
        ///   - rotation: Stereo Rotation, in degrees.
        public init(left: Image, right: Image, baselineAngle: Double? = nil, baselineDisplacement: Double? = nil,
                    horizontalPixelOffset: Double? = nil, verticalPixelOffset: Double? = nil, rotation: Double? = nil) {
            self.left = left
            self.right = right
            self.baselineAngle = baselineAngle
            self.baselineDisplacement = baselineDisplacement
            self.horizontalPixelOffset = horizontalPixelOffset
            self.verticalPixelOffset = verticalPixelOffset
            self.rotation = rotation
        }

        /// Where a pixel of the right image lies over the left one for display: turned by
        /// ``rotation`` counterclockwise about the center of the image, then displaced by the
        /// pixel offsets (C.8.18.2). x goes right and y down, one unit a pixel; a value not
        /// given counts as 0.
        /// - Parameters:
        ///   - x: the column of the point in the right image.
        ///   - y: the row of the point in the right image.
        ///   - columns: the Columns (0028,0011) of the images.
        ///   - rows: the Rows (0028,0010) of the images.
        public func leftPoint(ofRightX x: Double, y: Double, columns: Int, rows: Int) -> (x: Double, y: Double) {
            let cx = Double(columns) / 2, cy = Double(rows) / 2
            // Counterclockwise on screen, where y goes down: the angle is negated.
            let angle = -(rotation ?? 0) * .pi / 180
            let dx = x - cx, dy = y - cy
            let turnedX = dx * cos(angle) - dy * sin(angle), turnedY = dx * sin(angle) + dy * cos(angle)
            return (cx + turnedX + (horizontalPixelOffset ?? 0), cy + turnedY + (verticalPixelOffset ?? 0))
        }
    }

    /// The pairs that name both their images, in the order of their Items.
    public let pairs: [Pair]
    /// Modality (0008,0060): SMR for a conformant object.
    public let modality: String?
    public let seriesDescription: String?
    /// What was left out or does not conform, and why.
    public let issues: [String]

    /// A relationship made of its pairs, as a caller has them.
    /// - Parameters:
    ///   - pairs: the stereo pairs.
    ///   - modality: Modality, SMR by default.
    ///   - seriesDescription: Series Description.
    ///   - issues: what does not conform.
    public init(pairs: [Pair], modality: String? = "SMR", seriesDescription: String? = nil, issues: [String] = []) {
        self.pairs = pairs
        self.modality = modality
        self.seriesDescription = seriesDescription
        self.issues = issues
    }

    /// A Stereometric Relationship; nil unless the Data Set is one, by its SOP Class.
    /// - Parameter dataSet: the Data Set of the object.
    public init?(dataSet: DataSet) {
        typealias R = DICOMSpatialReading
        guard R.trimmed(dataSet.string(forTag: "SOPClassUID")) == Self.sopClassUID else { return nil }
        modality = R.trimmed(dataSet.string(forTag: "Modality"))
        seriesDescription = R.trimmed(dataSet.string(forTag: "SeriesDescription"))
        var issues: [String] = []
        if modality != "SMR" { issues.append("Modality (0008,0060) is \(modality ?? "missing"), SMR expected (C.8.18.1)") }
        var pairs: [Pair] = []
        let items = R.items(dataSet.element(forTagName: "StereoPairsSequence"))
        if items.isEmpty { issues.append("Stereo Pairs Sequence (0022,0020) is missing or empty") }
        for (index, item) in items.enumerated() {
            let name = "Pair \(index + 1)"
            func image(_ sequence: String, _ side: String) -> Image? {
                let references = R.items(item.element(withName: sequence))
                if references.count > 1 { issues.append("\(name): \(side) Image Sequence holds \(references.count) Items, one expected; the first is read") }
                guard let reference = references.first else {
                    issues.append("\(name): no \(side) Image Sequence, the pair is left out")
                    return nil
                }
                guard let uid = R.text(reference, "ReferencedSOPInstanceUID") else {
                    issues.append("\(name): the \(side) image has no Referenced SOP Instance UID, the pair is left out")
                    return nil
                }
                let frames = (reference.element(withName: "ReferencedFrameNumber")?.decodedNumbers ?? []).map { Int($0) }
                if frames.contains(where: { $0 < 1 }) { issues.append("\(name): a Referenced Frame Number of the \(side) image is below 1") }
                return Image(sopClassUID: R.text(reference, "ReferencedSOPClassUID"), sopInstanceUID: uid, frames: frames.filter { $0 >= 1 })
            }
            func number(_ tag: String) -> Double? {
                guard let element = item.element(withName: tag) else { return nil }
                guard let value = element.decodedNumbers.first, value.isFinite else {
                    issues.append("\(name): \(tag) is not a number, read as 0")
                    return nil
                }
                return value
            }
            let left = image("LeftImageSequence", "Left"), right = image("RightImageSequence", "Right")
            guard let left, let right else { continue }
            if left.sopInstanceUID == right.sopInstanceUID {
                issues.append("\(name): the left and right images are the same instance (C.8.18.2)")
            }
            if left.frames.count != right.frames.count {
                issues.append("\(name): \(left.frames.count) frames referenced on the left, \(right.frames.count) on the right (C.8.18.2.1.1)")
            }
            pairs.append(Pair(left: left, right: right,
                              baselineAngle: number("StereoBaselineAngle"), baselineDisplacement: number("StereoBaselineDisplacement"),
                              horizontalPixelOffset: number("StereoHorizontalPixelOffset"), verticalPixelOffset: number("StereoVerticalPixelOffset"),
                              rotation: number("StereoRotation")))
        }
        self.pairs = pairs
        self.issues = issues
    }
}
