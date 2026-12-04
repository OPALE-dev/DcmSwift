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
}
