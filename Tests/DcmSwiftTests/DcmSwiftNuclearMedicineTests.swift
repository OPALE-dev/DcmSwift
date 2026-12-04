//
//  DcmSwiftNuclearMedicineTests.swift
//  DcmSwiftTests
//
//  The frames of synthetic NM images told apart by their vectors (PS3.3
//  C.8.4.8): projections of a TOMO acquisition by detector and angle,
//  slices of a RECON GATED TOMO image by time slot and place, and the
//  issues of vectors missing or inconsistent.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftNuclearMedicineTests: XCTestCase {
    private func words(_ values: [Int]) -> Data {
        Data(values.flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF)] })
    }

    private func double(_ value: Double) -> Data { Data(withUnsafeBytes(of: value.bitPattern.littleEndian) { Array($0) }) }

    private func tag(_ code: String) -> DataTag { DataTag(withGroup: String(code.prefix(4)), element: String(code.suffix(4))) }

    /// An NM image of the vectors given, in that order in Frame Increment Pointer.
    private func image(type: String?, frames: Int, vectors: [(DICOMNuclearMedicineFrames.Vector, [Int])],
                       pointers: [String]? = nil, fill: (DICOMDataSetBuilder) -> Void = { _ in }) -> DataSet {
        let builder = DICOMDataSetBuilder()
        builder.set("Modality", "NM")
        if let type { builder.set("ImageType", ["ORIGINAL", "PRIMARY", type, "EMISSION"]) }
        builder.set("NumberOfFrames", String(frames))
        builder.set("FrameIncrementPointer", (pointers ?? vectors.map(\.0.tag)).map(tag), vr: .AT)
        for (vector, values) in vectors {
            builder.set(vector.keyword, words(values), vr: .US)
            if let count = vector.countKeyword { builder.set(count, words([values.max() ?? 0]), vr: .US) }
        }
        fill(builder)
        return builder.finish()
    }

    func testProjectionsOfATomoAcquisitionByDetectorAndAngle() throws {
        let dataSet = image(type: "TOMO", frames: 8, vectors: [(.energyWindow, Array(repeating: 1, count: 8)),
                                                                (.detector, [1, 1, 1, 1, 2, 2, 2, 2]),
                                                                (.rotation, Array(repeating: 1, count: 8)),
                                                                (.angularView, [1, 2, 3, 4, 1, 2, 3, 4])]) { builder in
            builder.sequence("DetectorInformationSequence", items: [0.0, 180].map { angle in
                { item in
                    builder.set("StartAngle", [String(Int(angle))], in: item)
                    builder.code("ViewCodeSequence", DICOMCode("G-A100", scheme: "SRT", meaning: angle == 0 ? "anterior" : "posterior"), in: item)
                }
            })
            builder.sequence("RotationInformationSequence", items: [{ item in
                builder.set("StartAngle", ["0"], in: item)
                builder.set("AngularStep", ["45"], in: item)
                builder.set("RotationDirection", "CC", in: item)
                builder.set("NumberOfFramesInRotation", self.words([4]), vr: .US, in: item)
            }])
            builder.sequence("EnergyWindowInformationSequence", items: [{ item in
                builder.set("EnergyWindowName", "Tc99m", in: item)
                builder.sequence("EnergyWindowRangeSequence", in: item, items: [{ range in
                    builder.set("EnergyWindowLowerLimit", ["126"], in: range)
                    builder.set("EnergyWindowUpperLimit", ["154"], in: range)
                }])
            }])
        }
        let nm = try XCTUnwrap(DICOMNuclearMedicineFrames(dataSet: dataSet))
        XCTAssertEqual(nm.kind, .tomo)
        XCTAssertEqual(nm.issues, [])
        XCTAssertEqual(nm.vectors, [.energyWindow, .detector, .rotation, .angularView])
        XCTAssertEqual(nm.frames[5][.detector], 2)
        XCTAssertEqual(nm.frames[5][.angularView], 2)
        XCTAssertEqual(nm.detectors.map(\.view), ["anterior", "posterior"])
        XCTAssertEqual(nm.energyWindows, [.init(name: "Tc99m", ranges: [[126, 154]])])
        XCTAssertEqual(nm.rotations.first?.frames, 4)
        // A stack by detector, the frames in the order of their views.
        let stacks = nm.stacks()
        XCTAssertEqual(stacks.map(\.frames), [[0, 1, 2, 3], [4, 5, 6, 7]])
        XCTAssertEqual(stacks.map { $0.key[.detector] }, [1, 2])
        // Counterclockwise from the start angle of each detector.
        XCTAssertEqual(nm.angle(frame: 0), 0)
        XCTAssertEqual(nm.angle(frame: 1), 315)
        XCTAssertEqual(nm.angle(frame: 6), 90)
        XCTAssertNil(nm.plane(frame: 0))
        XCTAssertEqual(nm.groups(by: [.angularView]).map(\.frames), [[0, 4], [1, 5], [2, 6], [3, 7]])
    }

    func testSlicesOfAReconGatedTomoImageByTimeSlotAndPlace() throws {
        // Two time slots of three slices, out of order in the file.
        let dataSet = image(type: "RECON GATED TOMO", frames: 6, vectors: [(.rrInterval, Array(repeating: 1, count: 6)),
                                                                           (.timeSlot, [1, 1, 1, 2, 2, 2]),
                                                                           (.slice, [3, 1, 2, 3, 1, 2])]) { builder in
            builder.set("SpacingBetweenSlices", ["4"])
            builder.set("Rows", UInt16(8))
            builder.set("Columns", UInt16(6))
            builder.set("PixelSpacing", ["2", "3"])
            builder.set("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.1561.348")
            builder.set("SliceThickness", ["2"])
            builder.sequence("DetectorInformationSequence", items: [{ item in
                builder.set("ImagePositionPatient", ["-10", "-10", "10"], in: item)
                builder.set("ImageOrientationPatient", ["1", "0", "0", "0", "1", "0"], in: item)
            }])
        }
        let nm = try XCTUnwrap(DICOMNuclearMedicineFrames(dataSet: dataSet))
        XCTAssertEqual(nm.kind, .reconGatedTomo)
        XCTAssertTrue(nm.kind.isReconstruction)
        XCTAssertEqual(nm.issues, [])
        XCTAssertEqual(nm.sliceSpacing, 4)
        let stacks = nm.stacks()
        XCTAssertEqual(stacks.map(\.frames), [[1, 2, 0], [4, 5, 3]])
        XCTAssertEqual(stacks.map { $0.key[.timeSlot] }, [1, 2])
        XCTAssertEqual(stacks.map { $0.key[.rrInterval] }, [1, 1])
        // Slice 1 at the position of the detector, each one after it 4 mm along row × column.
        XCTAssertEqual(nm.plane(frame: 1)?.position, [-10, -10, 10])
        XCTAssertEqual(nm.plane(frame: 0)?.position, [-10, -10, 18])
        XCTAssertEqual(nm.plane(frame: 5)?.position, [-10, -10, 14])
        XCTAssertNil(nm.angle(frame: 0))
        let geometry = try XCTUnwrap(nm.geometry(frame: 0))
        XCTAssertEqual(geometry.rows, 8)
        XCTAssertEqual(geometry.columns, 6)
        XCTAssertEqual(geometry.rowSpacing, 2)
        XCTAssertEqual(geometry.columnSpacing, 3)
        XCTAssertEqual(geometry.frameOfReferenceUID, "1.2.826.0.1.3680043.10.1561.348")
        XCTAssertEqual(geometry.plane.position, [-10, -10, 18])
    }

    func testEachFrameOfAWholeBodyImageIsAStackOfItsOwn() throws {
        let dataSet = image(type: "WHOLE BODY", frames: 2, vectors: [(.energyWindow, [1, 1]), (.detector, [2, 1])])
        let nm = try XCTUnwrap(DICOMNuclearMedicineFrames(dataSet: dataSet))
        XCTAssertEqual(nm.kind, .wholeBody)
        XCTAssertEqual(nm.stacks().map(\.frames), [[1], [0]])
        // A DYNAMIC image: a stack by window and detector, its frames in time.
        let dynamic = try XCTUnwrap(DICOMNuclearMedicineFrames(dataSet: image(
            type: "DYNAMIC", frames: 4, vectors: [(.energyWindow, [1, 1, 1, 1]), (.detector, [1, 1, 1, 1]),
                                                  (.phase, [2, 2, 1, 1]), (.timeSlice, [1, 2, 1, 2])])))
        XCTAssertEqual(dynamic.stacks().map(\.frames), [[2, 3, 0, 1]])
    }

    func testVectorsMissingOrInconsistentAreReported() throws {
        // No Image Type, a pointer to Frame Time, a vector too short, a detector out of range, a window twice.
        let dataSet = image(type: nil, frames: 3, vectors: [(.energyWindow, [1, 1]), (.angularView, [1, 2, 2])],
                            pointers: ["00181063", "00540010", "00540090"]) { builder in
            builder.set("DetectorVector", self.words([1, 3, 1]), vr: .US)
            builder.set("NumberOfDetectors", self.words([2]), vr: .US)
        }
        let nm = try XCTUnwrap(DICOMNuclearMedicineFrames(dataSet: dataSet))
        // Inferred from its angular views.
        XCTAssertEqual(nm.kind, .tomo)
        XCTAssertEqual(nm.vectors, [.energyWindow, .angularView, .detector])
        XCTAssertTrue(nm.issues.contains(.imageType(nil)))
        XCTAssertTrue(nm.issues.contains(.notAVector("00181063")))
        XCTAssertTrue(nm.issues.contains(.missingVector(.detector)))
        XCTAssertTrue(nm.issues.contains(.missingVector(.rotation)))
        XCTAssertTrue(nm.issues.contains(.length(.energyWindow, values: 2, frames: 3)))
        XCTAssertTrue(nm.issues.contains(.outOfRange(.detector, frame: 1, value: 3, count: 2)))
        XCTAssertFalse(nm.issues.map(\.description).contains(where: \.isEmpty))
        // The frames are read as far as their vectors go.
        XCTAssertNil(nm.frames[2][.energyWindow])
        XCTAssertEqual(nm.frames[2][.angularView], 2)
        // An image without vectors is not decomposed.
        let builder = DICOMDataSetBuilder()
        builder.set("NumberOfFrames", "3")
        XCTAssertNil(DICOMNuclearMedicineFrames(dataSet: builder.finish()))
    }

    // MARK: - Quantitation

    /// A RECON TOMO image of two rotations, its projections of 20 s and 25 s.
    private func reconstruction(fill: @escaping (DICOMDataSetBuilder) -> Void = { _ in }) -> DataSet {
        image(type: "RECON TOMO", frames: 2, vectors: [(.slice, [1, 2])]) { builder in
            builder.sequence("RotationInformationSequence", items: [(20_000.0, 60), (25_000, 30)].map { duration, frames in
                { item in
                    builder.set("ActualFrameDuration", [String(Int(duration))], in: item)
                    builder.set("NumberOfFramesInRotation", self.words([frames]), vr: .US, in: item)
                }
            })
            fill(builder)
        }
    }

    func testCountsAndTheTimeOfAReconstruction() throws {
        let quantitation = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: reconstruction()))
        XCTAssertNil(quantitation.units)
        XCTAssertTrue(quantitation.valuesAreCounts)
        XCTAssertNil(quantitation.activity)
        XCTAssertNil(quantitation.activity(ofModality: 12))
        // 60 projections of 20 s, then 30 of 25 s.
        let time = try quantitation.acquisitionTime()
        XCTAssertEqual(time.seconds, 60 * 20 + 30 * 25, accuracy: 1e-9)
        XCTAssertEqual(time.projections, 90)
        XCTAssertEqual(time.frameDuration, (60 * 20_000 + 30 * 25_000) / 90, accuracy: 1e-9)
        XCTAssertNotNil(quantitation.frames)
        // Not an NM image.
        let builder = DICOMDataSetBuilder()
        builder.set("Modality", "PT")
        XCTAssertNil(DICOMNuclearMedicineQuantitation(dataSet: builder.finish()))
    }

    func testActivityByUnitsOrByAMappingAndTheRadiopharmaceutical() throws {
        let byUnits = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: reconstruction { builder in
            builder.set("Units", "BQML")
            builder.set("DecayCorrection", "START")
            builder.set("CorrectedImage", ["ATTN", "SCAT", "DECY"])
            builder.sequence("RadiopharmaceuticalInformationSequence", items: [{ item in
                builder.set("Radiopharmaceutical", "Tc99m MDP", in: item)
                builder.set("RadionuclideTotalDose", ["740"], in: item)
                builder.set("RadionuclideHalfLife", ["21624"], in: item)
                builder.set("RadiopharmaceuticalStartDateTime", "20261204083000", in: item)
                builder.code("RadionuclideCodeSequence", DICOMCode("C-163A8", scheme: "SRT", meaning: "^99m^Technetium"), in: item)
            }])
        }))
        XCTAssertEqual(byUnits.activity, .units)
        XCTAssertFalse(byUnits.valuesAreCounts)
        XCTAssertEqual(byUnits.activity(ofModality: 1500), 1500)
        XCTAssertEqual(byUnits.decayCorrection, "START")
        XCTAssertEqual(byUnits.correctedImage, ["ATTN", "SCAT", "DECY"])
        XCTAssertEqual(byUnits.radiopharmaceuticals, [.init(name: "Tc99m MDP", radionuclide: "^99m^Technetium", totalDose: 740,
                                                            halfLife: 21624, start: "20261204083000")])

        // Counts mapped to Bq/ml, the stored values rescaled by 2: the rescale is undone before the mapping.
        let byMapping = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: reconstruction { builder in
            builder.set("Units", "CNTS")
            builder.set("RescaleSlope", ["2"])
            builder.set("RescaleIntercept", ["0"])
            builder.sequence("RealWorldValueMappingSequence", items: [{ item in
                builder.set("LUTLabel", "ratio", in: item)
                builder.set("RealWorldValueSlope", self.double(0.5), vr: .FD, in: item)
                builder.code("MeasurementUnitsCodeSequence", DICOMCode("{ratio}", scheme: "UCUM", meaning: "ratio"), in: item)
            }, { item in
                builder.set("LUTLabel", "activity", in: item)
                builder.set("RealWorldValueSlope", self.double(12.5), vr: .FD, in: item)
                builder.set("RealWorldValueIntercept", self.double(0), vr: .FD, in: item)
                builder.code("MeasurementUnitsCodeSequence", DICOMCode("Bq/mL", scheme: "UCUM", meaning: "becquerels per milliliter"), in: item)
            }])
        }))
        XCTAssertTrue(byMapping.valuesAreCounts)
        guard case .mapping(let mapping)? = byMapping.activity else { return XCTFail("no mapping to Bq/ml") }
        XCTAssertEqual(mapping.label, "activity")
        XCTAssertEqual(try XCTUnwrap(byMapping.activity(ofModality: 40)), 250, accuracy: 1e-9)
    }

    func testTheTimeOfAFrameByImageTypeAndWhatRefusesIt() throws {
        let still = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(
            type: "STATIC", frames: 1, vectors: [(.energyWindow, [1]), (.detector, [1])]) { builder in
            builder.set("ActualFrameDuration", ["300000"])
        }))
        XCTAssertEqual(try still.acquisitionTime().seconds, 300)
        XCTAssertNil(try still.acquisitionTime().projections)

        let dynamic = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(
            type: "DYNAMIC", frames: 4, vectors: [(.energyWindow, [1, 1, 1, 1]), (.detector, [1, 1, 1, 1]),
                                                  (.phase, [1, 1, 2, 2]), (.timeSlice, [1, 2, 1, 2])]) { builder in
            builder.sequence("PhaseInformationSequence", items: [10_000.0, 60_000].map { duration in
                { item in builder.set("ActualFrameDuration", [String(Int(duration))], in: item) }
            })
        }))
        XCTAssertEqual(try dynamic.acquisitionTime(frame: 1).seconds, 10)
        XCTAssertEqual(try dynamic.acquisitionTime(frame: 3).seconds, 60)

        let tomo = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(
            type: "TOMO", frames: 2, vectors: [(.energyWindow, [1, 1]), (.detector, [1, 1]), (.rotation, [1, 1]), (.angularView, [1, 2])]) { builder in
            builder.sequence("RotationInformationSequence", items: [{ item in
                builder.set("ActualFrameDuration", ["15000"], in: item)
                builder.set("NumberOfFramesInRotation", self.words([2]), vr: .US, in: item)
            }])
        }))
        XCTAssertEqual(try tomo.acquisitionTime(frame: 1).seconds, 15)

        // A reconstruction without a duration, a duration of 0, a gated reconstruction.
        let missing = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(type: "RECON TOMO", frames: 2, vectors: [(.slice, [1, 2])])))
        XCTAssertThrowsError(try missing.acquisitionTime()) { XCTAssertEqual($0 as? DICOMNuclearMedicineQuantitation.TimeRefusal, .missing("RotationInformationSequence")) }
        let zero = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(
            type: "STATIC", frames: 1, vectors: [(.energyWindow, [1]), (.detector, [1])]) { builder in builder.set("ActualFrameDuration", ["0"]) }))
        XCTAssertThrowsError(try zero.acquisitionTime()) { XCTAssertEqual($0 as? DICOMNuclearMedicineQuantitation.TimeRefusal, .invalid("ActualFrameDuration", "0.0")) }
        let gated = try XCTUnwrap(DICOMNuclearMedicineQuantitation(dataSet: image(
            type: "RECON GATED TOMO", frames: 2, vectors: [(.rrInterval, [1, 1]), (.timeSlot, [1, 2]), (.slice, [1, 1])])))
        XCTAssertThrowsError(try gated.acquisitionTime()) { XCTAssertEqual($0 as? DICOMNuclearMedicineQuantitation.TimeRefusal, .gated(.reconGatedTomo)) }
        XCTAssertFalse(DICOMNuclearMedicineQuantitation.TimeRefusal.gated(.reconGatedTomo).description.isEmpty)
    }
}
