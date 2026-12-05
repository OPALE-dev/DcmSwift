//
//  DcmSwiftPETSUVTests.swift
//  DcmSwiftTests
//
//  SUVbw of a PET image (PS3.3 C.8.9.1, C.8.9.2, C.8.9.4) on a case worked
//  by hand, and each entry that refuses the calculation.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftPETSUVTests: XCTestCase {
    /// A PET image: 70 kg, 370 MBq of ¹⁸F (half life 6586.2 s) started at
    /// 10:00:00, the series at 11:00:00 the same day.
    private func image(_ change: [String: String?] = [:], radiopharmaceutical: [String: String?] = [:]) throws -> DataSet {
        let dataSet = DataSet()
        var values: [String: String?] = ["Units": "BQML", "CorrectedImage": "DECY\\ATTN\\SCAT", "DecayCorrection": "START",
                                         "PatientWeight": "70", "SeriesDate": "20260102", "SeriesTime": "110000.000"]
        values.merge(change) { $1 }
        for (keyword, value) in values {
            if let value { XCTAssertNotNil(dataSet.set(value: value, forTagName: keyword), keyword) }
        }
        var inItem: [String: String?] = ["RadionuclideTotalDose": "370000000", "RadionuclideHalfLife": "6586.2",
                                         "RadiopharmaceuticalStartTime": "100000.00"]
        inItem.merge(radiopharmaceutical) { $1 }
        let sequence = DataSequence(withTag: try XCTUnwrap(DicomSpec.shared.dataTag(forName: "RadiopharmaceuticalInformationSequence")))
        sequence.vr = .SQ
        sequence.length = -1
        let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
        item.length = -1
        for (keyword, value) in inItem {
            guard let value else { continue }
            let element = try XCTUnwrap(DataElement(withTagName: keyword, dataset: dataSet, parent: item), keyword)
            XCTAssertTrue(element.setValue(value), keyword)
            item.elements.append(element)
        }
        sequence.items.append(item)
        dataSet.add(element: sequence)
        return dataSet
    }

    private func refusal(_ dataSet: DataSet) -> DICOMPETSUV.Refusal? {
        do { _ = try DICOMPETSUV(dataSet: dataSet); return nil } catch { return error }
    }

    func testSUVByBodyWeightOnACaseWorkedByHand() throws {
        let suv = try DICOMPETSUV(dataSet: try image())
        XCTAssertEqual(suv.weight, 70)
        XCTAssertEqual(suv.totalDose, 370e6)
        XCTAssertEqual(suv.elapsed, 3600)
        // 370 MBq × 2^(−3600 / 6586.2) = 253.31 MBq; 70 000 g / 253.31 MBq = 2.7634e−4 g/Bq.
        XCTAssertEqual(suv.decayedDose, 370e6 * pow(2, -3600 / 6586.2), accuracy: 1)
        XCTAssertEqual(suv.decayedDose / 1e6, 253.31, accuracy: 0.01)
        XCTAssertEqual(suv.suv(10000), 2.7634, accuracy: 0.0005)
        // A date and time of start takes over the time alone, across midnight.
        let night = try DICOMPETSUV(dataSet: try image(["SeriesTime": "003000"],
                                                       radiopharmaceutical: ["RadiopharmaceuticalStartDateTime": "20260101233000.0+0100"]))
        XCTAssertEqual(night.elapsed, 3600)
        // Corrected to the administration: the dose is not decayed.
        let admin = try DICOMPETSUV(dataSet: try image(["DecayCorrection": "ADMIN", "SeriesTime": nil]))
        XCTAssertNil(admin.elapsed)
        XCTAssertEqual(admin.suv(10000), 10000 * 70000 / 370e6, accuracy: 1e-9)
    }

    func testEachEntryMissingOrInconsistentRefusesTheSUV() throws {
        XCTAssertEqual(refusal(try image(["Units": "CNTS"])), .units("CNTS"))
        XCTAssertEqual(refusal(try image(["Units": nil])), .units(nil))
        XCTAssertEqual(refusal(try image(["CorrectedImage": "DECY\\SCAT"])), .notCorrected(missing: ["ATTN"]))
        XCTAssertEqual(refusal(try image(["CorrectedImage": nil])), .notCorrected(missing: ["ATTN", "DECY"]))
        XCTAssertEqual(refusal(try image(["DecayCorrection": "NONE"])), .decayCorrection("NONE"))
        XCTAssertEqual(refusal(try image(["PatientWeight": nil])), .missing("PatientWeight"))
        XCTAssertEqual(refusal(try image(["PatientWeight": "0"])), .invalid("PatientWeight", "0"))
        XCTAssertEqual(refusal(try image(radiopharmaceutical: ["RadionuclideTotalDose": nil])), .missing("RadionuclideTotalDose"))
        XCTAssertEqual(refusal(try image(radiopharmaceutical: ["RadionuclideHalfLife": nil])), .missing("RadionuclideHalfLife"))
        XCTAssertEqual(refusal(try image(radiopharmaceutical: ["RadiopharmaceuticalStartTime": nil])),
                       .missing("RadiopharmaceuticalStartDateTime"))
        XCTAssertEqual(refusal(try image(["SeriesTime": nil])), .missing("SeriesTime"))
        XCTAssertEqual(refusal(try image(radiopharmaceutical: ["RadiopharmaceuticalStartTime": "113000"])), .startsAfterSeries)
        XCTAssertEqual(refusal(try image(radiopharmaceutical: ["RadiopharmaceuticalStartTime": "2560"])),
                       .invalid("RadiopharmaceuticalStartTime", "2560"))
        let empty = DataSet()
        _ = empty.set(value: "BQML", forTagName: "Units")
        _ = empty.set(value: "ATTN\\DECY", forTagName: "CorrectedImage")
        _ = empty.set(value: "START", forTagName: "DecayCorrection")
        _ = empty.set(value: "70", forTagName: "PatientWeight")
        XCTAssertEqual(refusal(empty), .missing("RadiopharmaceuticalInformationSequence"))
        XCTAssertEqual(DICOMPETSUV.Refusal.units("CNTS").description, "Units (0054,1001) is CNTS, not BQML")
    }

    // MARK: - Quantitative SPECT

    /// A SPECT in Bq/ml: 70 kg, 740 MBq of ⁹⁹ᵐTc (half life 21624 s) started at 08:30:00, acquired at 11:30:00.
    private func spect(_ change: [String: String?] = [:], radiopharmaceutical: [String: String?] = [:]) throws -> DataSet {
        var values: [String: String?] = ["Units": nil, "CorrectedImage": nil, "DecayCorrection": nil, "SeriesTime": nil, "SeriesDate": nil,
                                         "Modality": "NM", "AcquisitionDate": "20261204", "AcquisitionTime": "113000"]
        values.merge(change) { $1 }
        var inItem: [String: String?] = ["RadionuclideTotalDose": "740", "RadionuclideHalfLife": "21624",
                                         "RadiopharmaceuticalStartTime": "083000"]
        inItem.merge(radiopharmaceutical) { $1 }
        return try image(values, radiopharmaceutical: inItem)
    }

    private func nmRefusal(_ dataSet: DataSet) -> DICOMPETSUV.Refusal? {
        do { _ = try DICOMPETSUV(nuclearMedicine: dataSet); return nil } catch { return error }
    }

    func testSUVOfAQuantitativeSPECTWorkedByHand() throws {
        // Not corrected for decay: the dose decayed over 3 h to the start of the acquisition.
        let suv = try DICOMPETSUV(nuclearMedicine: try spect())
        XCTAssertEqual(suv.totalDose, 740e6)
        XCTAssertEqual(suv.elapsed, 10800)
        XCTAssertEqual(suv.reference, "AcquisitionTime")
        XCTAssertEqual(suv.decayCorrection, "")
        // 740 MBq × 2^(−10800 / 21624) = 523.46 MBq; 10 000 Bq/ml × 70 000 g ÷ 523.46 MBq = 1.3373.
        XCTAssertEqual(suv.decayedDose / 1e6, 523.46, accuracy: 0.01)
        XCTAssertEqual(suv.suv(10000), 1.3373, accuracy: 0.0001)
        // Decay Correction DateTime comes first, then Acquisition DateTime; Series Date and Time last.
        let corrected = try DICOMPETSUV(nuclearMedicine: try spect(["DecayCorrection": "START", "DecayCorrectionDateTime": "20261204120000",
                                                                    "AcquisitionDateTime": "20261204113000"]))
        XCTAssertEqual(corrected.elapsed, 12600)
        XCTAssertEqual(corrected.reference, "DecayCorrectionDateTime")
        XCTAssertEqual(corrected.suv(10000), 1.4167, accuracy: 0.0001)
        let series = try DICOMPETSUV(nuclearMedicine: try spect(["AcquisitionTime": nil, "AcquisitionDate": nil,
                                                                 "SeriesDate": "20261204", "SeriesTime": "113000"]))
        XCTAssertEqual(series.reference, "SeriesTime")
        XCTAssertEqual(series.elapsed, 10800)
        // To the administration: not decayed.
        let admin = try DICOMPETSUV(nuclearMedicine: try spect(["DecayCorrection": "ADMIN"]))
        XCTAssertNil(admin.elapsed)
        XCTAssertNil(admin.reference)
        XCTAssertEqual(admin.suv(10000), 10000 * 70000 / 740e6, accuracy: 1e-9)
    }

    func testEachEntryMissingOrInconsistentRefusesTheSUVOfASPECT() throws {
        XCTAssertEqual(nmRefusal(try spect(["DecayCorrection": "LATER"])), .decayCorrection("LATER"))
        XCTAssertEqual(nmRefusal(try spect(["PatientWeight": nil])), .missing("PatientWeight"))
        XCTAssertEqual(nmRefusal(try spect(radiopharmaceutical: ["RadionuclideTotalDose": "0"])), .invalid("RadionuclideTotalDose", "0"))
        XCTAssertEqual(nmRefusal(try spect(["AcquisitionTime": nil])), .missing("AcquisitionDateTime"))
        XCTAssertEqual(nmRefusal(try spect(["DecayCorrectionDateTime": "2026"])), .invalid("DecayCorrectionDateTime", "2026"))
        XCTAssertEqual(nmRefusal(try spect(radiopharmaceutical: ["RadiopharmaceuticalStartTime": "120000"])), .startsAfter("AcquisitionTime"))
        XCTAssertFalse(DICOMPETSUV.Refusal.noActivity(nil).description.isEmpty)
    }
}
