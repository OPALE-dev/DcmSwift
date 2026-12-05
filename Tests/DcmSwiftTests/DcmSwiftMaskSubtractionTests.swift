import XCTest
@testable import DcmSwift

/// The Mask module (PS3.3 C.7.6.10) and the times of a cine (C.7.6.5).
final class DcmSwiftMaskSubtractionTests: XCTestCase {
    private static func words(_ values: [UInt16]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    func testTheMaskModuleAndTheFramesSubtracted() throws {
        let builder = DICOMDataSetBuilder()
        builder.set("RecommendedViewingMode", "SUB")
        builder.set("FrameTimeVector", ["0", "33.3", "66.7", "100"])
        builder.sequence("MaskSubtractionSequence", items: [{ item in
            builder.set("MaskOperation", "AVG_SUB", in: item)
            builder.set("ApplicableFrameRange", Self.words([2, 4]), vr: .US, in: item)
            builder.set("MaskFrameNumbers", Self.words([1, 9]), vr: .US, in: item)
            builder.set("ContrastFrameAveraging", UInt16(2), vr: .US, in: item)
        }, { item in
            builder.set("MaskOperation", "TID", in: item)
            builder.set("TIDOffset", Self.words([1]), vr: .SS, in: item)
        }, { item in
            builder.set("MaskOperation", "PAINT", in: item)
        }])
        let dataSet = builder.finish()
        let mask = try XCTUnwrap(DICOMMaskSubtraction(dataSet: dataSet, frameCount: 4))
        XCTAssertTrue(mask.isRecommended)
        XCTAssertEqual(mask.items.count, 2)
        XCTAssertEqual(mask.items[0].frameRanges, [2...4])
        XCTAssertEqual(mask.items[0].maskFrames, [1])
        XCTAssertEqual(mask.issues, [.maskFrameOutOfRange(9), .unknownOperation("PAINT")])
        // Frame 3 (index 2): the first mask, two contrast frames averaged. Frame 1 (index 0) falls to TID, without a frame before.
        XCTAssertEqual(mask.frames(for: 2, frameCount: 4)?.masks, [0])
        XCTAssertEqual(mask.frames(for: 2, frameCount: 4)?.contrast, [2, 3])
        XCTAssertNil(mask.frames(for: 0, frameCount: 4))
        XCTAssertNil(DICOMMaskSubtraction(dataSet: DICOMDataSetBuilder().finish(), frameCount: 4))
        let intervals = try XCTUnwrap(DICOMFrameTimes.intervals(of: dataSet, frameCount: 4))
        XCTAssertEqual(intervals[0], 33.3, accuracy: 1e-9)
        XCTAssertEqual(intervals.count, 3)
        XCTAssertNil(DICOMFrameTimes.intervals(of: dataSet, frameCount: 5))
    }

    func testTheSubtractionShiftedByAFractionOfAPixel() {
        // A mask that rises by 10 a column; the contrast is the mask plus 5 at one pixel.
        let mask: [Float] = (0..<12).map { Float($0 % 4) * 10 }
        var contrast = mask
        contrast[5] += 5
        let plain = DICOMMaskSubtraction.subtract(contrast: contrast, mask: mask, columns: 4, rows: 3, shift: (0, 0))
        XCTAssertEqual(plain[5], 5)
        XCTAssertEqual(plain[6], 0)
        // Shifted by half a column, the mask at a pixel is the mean of it and the one to its left.
        let shifted = DICOMMaskSubtraction.subtract(contrast: contrast, mask: mask, columns: 4, rows: 3, shift: (0.5, 0))
        XCTAssertEqual(shifted[6], 5, accuracy: 1e-5)
        XCTAssertEqual(DICOMMaskSubtraction.mean([[1, 3], [3, 5]]), [2, 4])
    }

    private static func floats(_ values: [Float]) -> Data {
        var data = Data()
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    func testMaskSubPixelShiftHoldsTheRowThenTheColumnTowardTheLeft() throws {
        // PS3.3 C.7.6.10.1.2: the row offset first, positive down; the column offset, positive toward the left.
        let builder = DICOMDataSetBuilder()
        builder.sequence("MaskSubtractionSequence", items: [{ item in
            builder.set("MaskOperation", "TID", in: item)
            builder.set("MaskSubPixelShift", Self.floats([1.5, 0.5]), vr: .FL, in: item)
        }])
        let mask = try XCTUnwrap(DICOMMaskSubtraction(dataSet: builder.finish(), frameCount: 3))
        XCTAssertEqual(mask.items[0].shift.column, -0.5)
        XCTAssertEqual(mask.items[0].shift.row, 1.5)
        XCTAssertEqual(DICOMMaskSubtraction.Shift(column: -0.5, row: 1.5).maskSubPixelShift, [1.5, 0.5])
    }

    func testAnEnhancedXAShiftsEachFrameAndShowsPartOfItsMask() throws {
        // Two items named by Subtraction Item ID; frames 2 and 3 shifted by their Frame Pixel Shift.
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.12.1.1")
        builder.set("RecommendedViewingMode", "SUB")
        builder.sequence("MaskSubtractionSequence", items: [{ item in
            builder.set("MaskOperation", "AVG_SUB", in: item)
            builder.set("SubtractionItemID", Self.words([7]), vr: .US, in: item)
            builder.set("ApplicableFrameRange", Self.words([2, 3]), vr: .US, in: item)
            builder.set("MaskFrameNumbers", Self.words([1]), vr: .US, in: item)
        }, { item in
            builder.set("MaskOperation", "TID", in: item)
            builder.set("SubtractionItemID", Self.words([8]), vr: .US, in: item)
            builder.set("ApplicableFrameRange", Self.words([4, 4]), vr: .US, in: item)
        }])
        builder.sequence("FrameDisplaySequence", items: [{ display in
            builder.set("StartTrim", "1", in: display)
            builder.set("StopTrim", "4", in: display)
            builder.set("SkipFrameRangeFlag", "DISPLAY", in: display)
            builder.set("RecommendedDisplayFrameRateInFloat", Self.floats([15]), vr: .FL, in: display)
            builder.set("RecommendedViewingMode", "SUB", in: display)
            builder.set("MaskVisibilityPercentage", Self.floats([25]), vr: .FL, in: display)
        }])
        builder.sequence("PerFrameFunctionalGroupsSequence", items: (0..<4).map { frame in
            { group in
                guard frame == 1 || frame == 2 else { return }
                builder.sequence("FramePixelShiftSequence", in: group, items: [{ shift in
                    builder.set("SubtractionItemID", Self.words([frame == 1 ? 7 : 9]), vr: .US, in: shift)
                    builder.set("MaskSubPixelShift", Self.floats([0.25, -2]), vr: .FL, in: shift)
                }])
            }
        })
        let mask = try XCTUnwrap(DICOMMaskSubtraction(dataSet: builder.finish(), frameCount: 4))
        XCTAssertEqual(mask.items.map(\.subtractionItemID), [7, 8])
        XCTAssertEqual(mask.shift(for: 1)?.column, 2)
        XCTAssertEqual(mask.shift(for: 1)?.row, 0.25)
        // Frame 3 names an item that is not there: its item's own shift.
        XCTAssertEqual(mask.shift(for: 2)?.column, 0)
        XCTAssertEqual(mask.issues, [.unknownSubtractionItem(frame: 3, id: 9)])
        XCTAssertNil(mask.shift(for: 0))
        XCTAssertEqual(mask.visibility(for: 1), 0.25)
        XCTAssertEqual(mask.displays.first?.frameRate, 15)
        XCTAssertTrue(mask.isRecommended)
        // A quarter of the mask stays.
        XCTAssertEqual(DICOMMaskSubtraction.subtract(contrast: [10], mask: [8], columns: 1, rows: 1, shift: (0, 0), visibility: 0.25), [4])
    }

    /// A multi-frame XA of four frames of 4 × 3 with a mask on its first frame.
    private static func image() -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("SOPClassUID", "1.2.840.10008.5.1.4.1.1.12.1")
        builder.set("SOPInstanceUID", "1.2.826.0.1.3680043.10.1561.363.1")
        builder.set("StudyInstanceUID", "1.2.826.0.1.3680043.10.1561.363.2")
        builder.set("SeriesInstanceUID", "1.2.826.0.1.3680043.10.1561.363.3")
        builder.set("PatientName", "Synthetic^Angio")
        builder.set("PatientID", "XA363")
        builder.set("Modality", "XA")
        builder.set("NumberOfFrames", "4")
        builder.set("Rows", UInt16(3), vr: .US)
        builder.set("Columns", UInt16(4), vr: .US)
        builder.set("RecommendedViewingMode", "SUB")
        builder.sequence("MaskSubtractionSequence", items: [{ item in
            builder.set("MaskOperation", "AVG_SUB", in: item)
            builder.set("ApplicableFrameRange", Self.words([2, 4]), vr: .US, in: item)
            builder.set("MaskFrameNumbers", Self.words([1]), vr: .US, in: item)
            builder.set("MaskSubPixelShift", Self.floats([0, 1]), vr: .FL, in: item)
        }])
        return builder.finish()
    }

    func testAnXAPresentationStateKeepsTheSubtractionAndItsShift() throws {
        let image = Self.image()
        let mask = try XCTUnwrap(DICOMMaskSubtraction(dataSet: image, frameCount: 4))
        let state = try XCTUnwrap(mask.presentationState(of: image, subtracted: true, shift: (0.3, -1.2), visibility: 10,
                                                         frameRate: 12.5, label: "dsa shift", contentDescription: "Mask shifted"))
        let findings = DICOMIODValidator().validate(state).findings
        XCTAssertTrue(findings.isEmpty, findings.map(\.description).joined(separator: "\n"))
        XCTAssertEqual(state.string(forTag: "ContentLabel"), "DSA SHIFT")
        XCTAssertEqual(state.string(forTag: "StudyInstanceUID"), "1.2.826.0.1.3680043.10.1561.363.2")

        // Through a Part 10 file, read back as a presentation state.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dcmswift-\(UUID().uuidString).dcm")
        defer { try? FileManager.default.removeItem(at: url) }
        try state.writePart10(to: url)
        let read = try XCTUnwrap(DICOMPresentationState(dataSet: try XCTUnwrap(DicomFile(forPath: url.path)?.dataset)))
        XCTAssertEqual(read.kind, .xaxrfGrayscale)
        XCTAssertTrue(read.applies(to: "1.2.826.0.1.3680043.10.1561.363.1", frame: 2))
        XCTAssertFalse(read.issues.contains { if case .otherSOPClass = $0 { true } else { false } })
        let kept = try XCTUnwrap(read.mask)
        XCTAssertTrue(kept.isRecommended)
        XCTAssertEqual(kept.items.first?.operation, .averageSubtraction)
        XCTAssertEqual(kept.items.first?.maskFrames, [1])
        XCTAssertEqual(kept.items.first?.frameRanges, [2...4])
        XCTAssertEqual(kept.shift(for: 2)?.column ?? 0, 0.3, accuracy: 1e-6)
        XCTAssertEqual(kept.shift(for: 2)?.row ?? 0, -1.2, accuracy: 1e-6)
        XCTAssertEqual(kept.visibility(for: 2), 0.1, accuracy: 1e-6)
        XCTAssertEqual(kept.displays.first?.frames, 1...4)

        // Without a shift given, that of the image (its column offset toward the left) is kept; NAT shows the frames native.
        let native = try XCTUnwrap(mask.presentationState(of: image, subtracted: false, frameRate: 10))
        let again = try XCTUnwrap(DICOMMaskSubtraction(dataSet: native, frameCount: 4))
        XCTAssertFalse(again.isRecommended)
        XCTAssertEqual(again.shift(for: 1)?.column, -1)
        XCTAssertNil(native.element(forTagName: "MaskVisibilityPercentage"))
        XCTAssertEqual(native.string(forTag: "PresentationLUTShape"), "IDENTITY")
        // An image whose items apply to none of its frames gives no state.
        XCTAssertNil(DICOMMaskSubtraction(items: [.init(operation: .none)], isRecommended: true)
            .presentationState(of: image, subtracted: true, frameRate: 10))
    }
}
