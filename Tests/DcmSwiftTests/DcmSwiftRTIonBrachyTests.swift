import Foundation
import XCTest
@testable import DcmSwift

/// RT Ion Plan, brachytherapy RT Plan, and beams treatment records
/// (PS3.3 A.20, A.29, A.49, A.50; C.8.8.15, C.8.8.21, C.8.8.25 to C.8.8.27).
final class DcmSwiftRTIonBrachyTests: XCTestCase {
    /// Builds Data Elements and Sequences in a data set.
    private struct Builder {
        let dataSet = DataSet()

        func element(_ name: String, _ value: Any, in item: DataItem? = nil) {
            guard let element = DataElement(withTagName: name, dataset: dataSet, parent: item) else {
                XCTFail("unknown attribute \(name)")
                return
            }
            XCTAssertTrue(element.setValue(value), name)
            if let item { item.elements.append(element) } else { dataSet.add(element: element) }
        }

        /// A Sequence with one Item per closure.
        func sequence(_ name: String, in parent: DataItem? = nil, items: [(DataItem) -> Void]) {
            let sequence = DataSequence(withTag: DicomSpec.shared.dataTag(forName: name)!, parent: parent)
            sequence.vr = .SQ
            sequence.length = -1
            for fill in items {
                let item = DataItem(withTag: DataTag(withGroup: "fffe", element: "e000"), parent: sequence)
                item.length = -1
                sequence.items.append(item)
                fill(item)
            }
            if let parent { parent.elements.append(sequence) } else { dataSet.add(element: sequence) }
        }

        /// The modules every RT object of the tests has: Patient, General
        /// Study, RT Series, Frame of Reference, General Equipment, SOP Common.
        func common(sopClass: String, modality: String) {
            for (name, value) in [("SOPClassUID", sopClass), ("SOPInstanceUID", "1.2.826.0.1.3680043.10.392.\(sopClass.split(separator: ".").last ?? "0").1"),
                                  ("PatientName", "Synthetic^Phantom"), ("PatientID", "RT392"), ("PatientBirthDate", ""),
                                  ("PatientSex", "O"), ("StudyInstanceUID", "1.2.826.0.1.3680043.10.392.1"),
                                  ("StudyDate", "20261201"), ("StudyTime", "090000"), ("ReferringPhysicianName", ""),
                                  ("StudyID", "1"), ("AccessionNumber", ""), ("Modality", modality),
                                  ("SeriesInstanceUID", "1.2.826.0.1.3680043.10.392.\(sopClass.split(separator: ".").last ?? "0").2"), ("SeriesNumber", "1"),
                                  ("OperatorsName", ""), ("FrameOfReferenceUID", "1.2.826.0.1.3680043.10.392.9"),
                                  ("PositionReferenceIndicator", ""), ("Manufacturer", "DcmSwift tests"), ("InstanceNumber", "1")] {
                element(name, value)
            }
        }
    }

    // MARK: RT Ion Plan

    /// A spot-scanned proton plan: beam 1 of three energy layers, each two
    /// control points, the spots on the first; beam 2 of one layer, with a range shifter.
    private func ionPlan() -> DataSet {
        let b = Builder()
        b.common(sopClass: DICOMRTIonPlan.sopClassUID, modality: "RTPLAN")
        b.element("RTPlanLabel", "Synthetic PBS")
        b.element("RTPlanDate", "20261201")
        b.element("RTPlanTime", "100000")
        b.element("RTPlanGeometry", "PATIENT")
        b.sequence("ReferencedStructureSetSequence", items: [{ item in
            b.element("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.481.3", in: item)
            b.element("ReferencedSOPInstanceUID", "1.2.826.0.1.3680043.10.392.3", in: item)
        }])
        b.sequence("DoseReferenceSequence", items: [{ item in
            b.element("DoseReferenceNumber", "1", in: item)
            b.element("DoseReferenceStructureType", "SITE", in: item)
            b.element("DoseReferenceType", "TARGET", in: item)
            b.element("TargetPrescriptionDose", "60", in: item)
        }])
        b.sequence("PatientSetupSequence", items: [{ item in
            b.element("PatientSetupNumber", "1", in: item)
            b.element("PatientPosition", "HFS", in: item)
        }])
        b.sequence("FractionGroupSequence", items: [{ group in
            b.element("FractionGroupNumber", "1", in: group)
            b.element("NumberOfFractionsPlanned", "30", in: group)
            b.element("NumberOfBeams", "2", in: group)
            b.element("NumberOfBrachyApplicationSetups", "0", in: group)
            b.sequence("ReferencedBeamSequence", in: group, items: [1, 2].map { number in { beam in
                b.element("ReferencedBeamNumber", "\(number)", in: beam)
                b.element("BeamMeterset", number == 1 ? "1.25" : "0.5", in: beam)
            } })
        }])
        // Beam 1: 3 layers (4, 3, 2 spots); beam 2: 1 layer of 2 spots.
        let layers: [[(energy: String, spots: [(Float, Float, Float)])]] = [
            [("150", [(-10, -10, 0.1), (10, -10, 0.2), (-10, 10, 0.1), (10, 10, 0.1)]),
             ("140", [(-5, 0, 0.2), (5, 0, 0.2), (0, 5, 0.1)]),
             ("130", [(0, 0, 0.15), (0, -5, 0.10)])],
            [("120", [(0, 0, 0.3), (5, 5, 0.2)])],
        ]
        b.sequence("IonBeamSequence", items: [1, 2].map { number in { beam in
            let beamLayers = layers[number - 1]
            b.element("BeamNumber", "\(number)", in: beam)
            b.element("BeamName", number == 1 ? "G0" : "G90", in: beam)
            b.element("BeamType", "STATIC", in: beam)
            b.element("RadiationType", "PROTON", in: beam)
            b.element("ScanMode", "MODULATED", in: beam)
            b.element("TreatmentMachineName", "Synthetic Gantry", in: beam)
            b.element("PrimaryDosimeterUnit", "MU", in: beam)
            b.element("TreatmentDeliveryType", "TREATMENT", in: beam)
            b.element("NumberOfWedges", "0", in: beam)
            b.element("NumberOfCompensators", "0", in: beam)
            b.element("NumberOfBoli", "0", in: beam)
            b.element("NumberOfBlocks", "0", in: beam)
            b.element("NumberOfRangeShifters", number == 2 ? "1" : "0", in: beam)
            b.element("NumberOfLateralSpreadingDevices", "0", in: beam)
            b.element("NumberOfRangeModulators", "0", in: beam)
            b.element("PatientSupportType", "TABLE", in: beam)
            b.element("VirtualSourceAxisDistances", "2000\\1800", in: beam)
            b.element("ReferencedPatientSetupNumber", "1", in: beam)
            b.sequence("SnoutSequence", in: beam, items: [{ b.element("SnoutID", "S1", in: $0) }])
            if number == 2 {
                b.sequence("RangeShifterSequence", in: beam, items: [{ item in
                    b.element("RangeShifterNumber", "1", in: item)
                    b.element("RangeShifterID", "RS 7.5", in: item)
                    b.element("RangeShifterType", "BINARY", in: item)
                }])
            }
            b.element("FinalCumulativeMetersetWeight", number == 1 ? "1.25" : "0.5", in: beam)
            b.element("NumberOfControlPoints", "\(beamLayers.count * 2)", in: beam)
            var cumulative: Float = 0, index = 0
            var points: [(DataItem) -> Void] = []
            for (layer, (energy, spots)) in beamLayers.enumerated() {
                for end in [false, true] {
                    let here = cumulative, at = index, first = layer == 0 && !end
                    points.append { point in
                        b.element("ControlPointIndex", "\(at)", in: point)
                        b.element("CumulativeMetersetWeight", String(format: "%g", here), in: point)
                        b.element("NominalBeamEnergy", energy, in: point)
                        b.element("ScanSpotTuneID", "3.0", in: point)
                        b.element("NumberOfScanSpotPositions", "\(spots.count)", in: point)
                        b.element("ScanSpotPositionMap", spots.map { "\($0.0)\\\($0.1)" }.joined(separator: "\\"), in: point)
                        b.element("ScanSpotMetersetWeights", spots.map { end ? "0" : "\($0.2)" }.joined(separator: "\\"), in: point)
                        b.element("ScanningSpotSize", "8\\8", in: point)
                        b.element("NumberOfPaintings", "1", in: point)
                        if first {
                            b.element("GantryAngle", number == 1 ? "0" : "90", in: point)
                            b.element("GantryRotationDirection", "NONE", in: point)
                            b.element("BeamLimitingDeviceAngle", "0", in: point)
                            b.element("BeamLimitingDeviceRotationDirection", "NONE", in: point)
                            b.element("PatientSupportAngle", "0", in: point)
                            b.element("PatientSupportRotationDirection", "NONE", in: point)
                            b.element("TableTopVerticalPosition", "", in: point)
                            b.element("TableTopLongitudinalPosition", "", in: point)
                            b.element("TableTopLateralPosition", "", in: point)
                            b.element("TableTopPitchAngle", "0", in: point)
                            b.element("TableTopPitchRotationDirection", "NONE", in: point)
                            b.element("TableTopRollAngle", "0", in: point)
                            b.element("TableTopRollRotationDirection", "NONE", in: point)
                            b.element("GantryPitchAngle", "0", in: point)
                            b.element("GantryPitchRotationDirection", "NONE", in: point)
                            b.element("IsocenterPosition", "0\\-20\\10", in: point)
                            b.element("SnoutPosition", "300", in: point)
                        }
                    }
                    if !end { cumulative += spots.reduce(0) { $0 + $1.2 } }
                    index += 1
                }
            }
            b.sequence("IonControlPointSequence", in: beam, items: points)
        } })
        b.element("ApprovalStatus", "UNAPPROVED")
        return b.dataSet
    }

    func testIonPlanBeamsLayersAndSpots() throws {
        let plan = try XCTUnwrap(DICOMRTIonPlan(dataSet: ionPlan()))
        XCTAssertNil(DICOMRTPlan(dataSet: ionPlan()))
        XCTAssertEqual(plan.label, "Synthetic PBS")
        XCTAssertEqual(plan.prescriptionDose, 60)
        XCTAssertEqual(plan.frameOfReferenceUID, "1.2.826.0.1.3680043.10.392.9")
        XCTAssertEqual(plan.referencedStructureSetUID, "1.2.826.0.1.3680043.10.392.3")
        XCTAssertEqual(plan.fractionGroups.first?.fractionsPlanned, 30)
        XCTAssertEqual(plan.beams.map(\.number), [1, 2])
        XCTAssertTrue(plan.issues.isEmpty, plan.issues.joined(separator: "\n"))

        let first = try XCTUnwrap(plan.beam(1))
        XCTAssertEqual(first.radiationType, "PROTON")
        XCTAssertEqual(first.scanMode, "MODULATED")
        XCTAssertEqual(first.meterset, 1.25)
        XCTAssertEqual(first.virtualSourceAxisDistances, [2000, 1800])
        XCTAssertEqual(first.snouts, ["S1"])
        XCTAssertEqual(first.patientPosition, "HFS")
        XCTAssertEqual(first.controlPoints.count, 6)
        // Carried over from the first control point.
        XCTAssertEqual(first.controlPoints.map(\.gantryAngle), Array(repeating: 0, count: 6))
        XCTAssertEqual(first.controlPoints.last?.isocenter, [0, -20, 10])
        XCTAssertEqual(first.energyRange, 130...150)
        XCTAssertEqual(first.spotCount, 9)
        let layers = first.energyLayers
        XCTAssertEqual(layers.map(\.energy), [150, 140, 130])
        XCTAssertEqual(layers.map(\.spots.count), [4, 3, 2])
        XCTAssertEqual(layers.map(\.controlPoints), [[0, 1], [2, 3], [4, 5]])
        XCTAssertEqual(layers[0].metersetWeight, 0.5, accuracy: 1e-6)
        XCTAssertEqual(layers[0].spots[1], .init(x: 10, y: -10, weight: Double(Float(0.2))))
        XCTAssertEqual(first.controlPoints[0].spotSize, [8, 8])
        XCTAssertEqual(first.controlPoints[0].numberOfPaintings, 1)
        XCTAssertEqual(first.controlPoints[0].scanSpotTuneID, "3.0")

        let second = try XCTUnwrap(plan.beam(2))
        XCTAssertEqual(second.rangeShifters, [.init(id: "RS 7.5", type: "BINARY")])
        XCTAssertEqual(second.energyLayers.count, 1)
        XCTAssertEqual(second.controlPoints.first?.gantryAngle, 90)
    }

    func testIonPlanDeviationsAreReported() throws {
        let dataSet = ionPlan()
        let beam = try XCTUnwrap((dataSet.element(forTagName: "IonBeamSequence") as? DataSequence)?.items.first)
        let points = try XCTUnwrap(beam.element(withName: "IonControlPointSequence") as? DataSequence)
        // A map of an odd count, and one Item removed from the sequence.
        let map = try XCTUnwrap(points.items[0].element(withName: "ScanSpotPositionMap"))
        XCTAssertTrue(map.setValue("1\\2\\3"))
        points.items.removeLast()
        let plan = try XCTUnwrap(DICOMRTIonPlan(dataSet: dataSet))
        XCTAssertTrue(plan.issues.contains { $0.contains("not pairs") }, plan.issues.joined(separator: "\n"))
        XCTAssertTrue(plan.issues.contains { $0.contains("6 control points declared, 5 Items") }, plan.issues.joined(separator: "\n"))
        XCTAssertTrue(plan.issues.contains { $0.contains("Final Cumulative Meterset Weight") }, plan.issues.joined(separator: "\n"))
        // Read as far as it goes: the beams are still there.
        XCTAssertEqual(plan.beams.count, 2)
        XCTAssertEqual(plan.beam(1)?.controlPoints.first?.spots.count, 1)
    }

    func testIonPlanPassesTheIODValidator() {
        let report = DICOMIODValidator().validate(ionPlan())
        XCTAssertEqual(report.iod.map { $0.hasPrefix("RT Ion Plan") }, true, report.iod ?? "")
        XCTAssertTrue(report.isValid, report.findings.map(\.description).joined(separator: "\n"))
    }

    // MARK: Beam axis

    func testTheBeamAxisInThePatient() throws {
        func direction(_ gantry: Double, _ couch: Double = 0, _ position: String = "HFS") throws -> [Double] {
            try XCTUnwrap(DICOMRTBeamGeometry.direction(gantryAngle: gantry, patientSupportAngle: couch, patientPosition: position))
                .map { ($0 * 1e9).rounded() / 1e9 }
        }
        // Head first supine: gantry 0 enters anterior, 90 from the patient's left, 180 posterior.
        XCTAssertEqual(try direction(0), [0, 1, 0])
        XCTAssertEqual(try direction(90), [-1, 0, 0])
        XCTAssertEqual(try direction(180), [0, -1, 0])
        XCTAssertEqual(try direction(270), [1, 0, 0])
        // Prone and feet first: the same gantry, another side of the patient.
        XCTAssertEqual(try direction(0, 0, "HFP"), [0, -1, 0])
        XCTAssertEqual(try direction(90, 0, "HFP"), [1, 0, 0])
        XCTAssertEqual(try direction(90, 0, "FFS"), [1, 0, 0])
        XCTAssertEqual(try direction(90, 0, "FFP"), [-1, 0, 0])
        // A couch at 90°: gantry 90 now enters along the length of the patient.
        XCTAssertEqual(abs(try direction(90, 90)[2]), 1, accuracy: 1e-9)
        XCTAssertNil(DICOMRTBeamGeometry.direction(gantryAngle: 0, patientPosition: "HFDR"))
        XCTAssertEqual(DICOMRTBeamGeometry.point(before: [0, -20, 10], along: [0, 1, 0], distance: 1000), [0, -1020, 10])
    }

    // MARK: Brachytherapy

    /// An HDR plan: one Ir-192 source, two channels of five dwell positions each.
    private func brachyPlan() -> DataSet {
        let b = Builder()
        b.common(sopClass: DICOMRTPlan.sopClassUID, modality: "RTPLAN")
        b.element("RTPlanLabel", "Synthetic HDR")
        b.element("RTPlanDate", "20261201")
        b.element("RTPlanTime", "100000")
        b.element("RTPlanGeometry", "PATIENT")
        b.element("BrachyTreatmentTechnique", "INTERSTITIAL")
        b.element("BrachyTreatmentType", "HDR")
        b.sequence("ReferencedStructureSetSequence", items: [{ item in
            b.element("ReferencedSOPClassUID", "1.2.840.10008.5.1.4.1.1.481.3", in: item)
            b.element("ReferencedSOPInstanceUID", "1.2.826.0.1.3680043.10.392.3", in: item)
        }])
        b.sequence("FractionGroupSequence", items: [{ group in
            b.element("FractionGroupNumber", "1", in: group)
            b.element("NumberOfFractionsPlanned", "4", in: group)
            b.element("NumberOfBeams", "0", in: group)
            b.element("NumberOfBrachyApplicationSetups", "1", in: group)
            b.sequence("ReferencedBrachyApplicationSetupSequence", in: group, items: [{ item in
                b.element("ReferencedBrachyApplicationSetupNumber", "1", in: item)
            }])
        }])
        b.sequence("TreatmentMachineSequence", items: [{ item in
            b.element("TreatmentMachineName", "Synthetic Afterloader", in: item)
        }])
        b.sequence("SourceSequence", items: [{ source in
            b.element("SourceNumber", "1", in: source)
            b.element("SourceType", "LINE", in: source)
            b.element("SourceIsotopeName", "Ir-192", in: source)
            b.element("SourceIsotopeHalfLife", "73.83", in: source)
            b.element("ReferenceAirKermaRate", "40000", in: source)
            // One half life before the plan.
            b.element("SourceStrengthReferenceDate", "20260918", in: source)
            b.element("SourceStrengthReferenceTime", "000000", in: source)
        }])
        b.sequence("ApplicationSetupSequence", items: [{ setup in
            b.element("ApplicationSetupType", "FLETCHER_SUIT", in: setup)
            b.element("ApplicationSetupNumber", "1", in: setup)
            b.element("TotalReferenceAirKerma", "0", in: setup)
            b.sequence("ChannelSequence", in: setup, items: [1, 2].map { channel in { item in
                b.element("ChannelNumber", "\(channel)", in: item)
                b.element("ChannelLength", "1000", in: item)
                b.element("ChannelTotalTime", channel == 1 ? "100" : "50", in: item)
                b.element("SourceMovementType", "STEPWISE", in: item)
                b.element("SourceApplicatorStepSize", "5", in: item)
                b.element("TransferTubeNumber", "", in: item)
                b.element("NumberOfControlPoints", "10", in: item)
                b.element("SourceApplicatorID", "Needle \(channel)", in: item)
                b.element("ReferencedSourceNumber", "1", in: item)
                b.element("FinalCumulativeTimeWeight", "15", in: item)
                // Five positions 5 mm apart, weights 1 to 5, each a pair of control points.
                var cumulative = 0, points: [(DataItem) -> Void] = []
                for position in 0..<5 {
                    for end in [false, true] {
                        let here = cumulative, index = position * 2 + (end ? 1 : 0)
                        points.append { point in
                            b.element("ControlPointIndex", "\(index)", in: point)
                            b.element("ControlPointRelativePosition", "\(position * 5)", in: point)
                            b.element("ControlPoint3DPosition", "\(channel == 1 ? -10 : 10)\\0\\\(position * 5)", in: point)
                            b.element("CumulativeTimeWeight", "\(here)", in: point)
                        }
                        if !end { cumulative += position + 1 }
                    }
                }
                b.sequence("BrachyControlPointSequence", in: item, items: points)
            } })
        }])
        b.element("ApprovalStatus", "UNAPPROVED")
        return b.dataSet
    }

    func testBrachyPlanSourcesChannelsAndDwells() throws {
        let plan = try XCTUnwrap(DICOMRTBrachyPlan(dataSet: brachyPlan()))
        XCTAssertNil(DICOMRTBrachyPlan(dataSet: ionPlan()))
        XCTAssertEqual(DICOMRTPlan(dataSet: brachyPlan())?.brachyTreatmentType, "HDR")
        XCTAssertTrue(plan.issues.isEmpty, plan.issues.joined(separator: "\n"))
        XCTAssertEqual(plan.treatmentType, "HDR")
        XCTAssertEqual(plan.technique, "INTERSTITIAL")
        XCTAssertEqual(plan.fractionsPlanned, [4])
        let source = try XCTUnwrap(plan.sources.first)
        XCTAssertEqual(source.isotope, "Ir-192")
        // 74 days (a half life and a few hours) from the reference to the plan.
        let planDate = try XCTUnwrap(plan.planDate)
        let decayed = try XCTUnwrap(source.airKermaRate(at: planDate))
        let days = planDate.timeIntervalSince(try XCTUnwrap(source.referenceDate)) / 86_400
        XCTAssertEqual(days, 74 + 10.0 / 24, accuracy: 1e-9)
        XCTAssertEqual(decayed, 40000 * pow(2, -days / 73.83), accuracy: 1e-6)
        XCTAssertEqual(decayed, 19_890, accuracy: 1)

        XCTAssertEqual(plan.channels.count, 2)
        XCTAssertEqual(plan.channels.flatMap(\.dwellPositions).count, 10)
        let first = plan.channels[0]
        XCTAssertEqual(first.sourceApplicatorID, "Needle 1")
        XCTAssertEqual(first.dwellPositions.map(\.relativePosition), [0, 5, 10, 15, 20])
        // Weights 1 to 5 of 15: a fifteenth of the 100 s each.
        XCTAssertEqual(first.dwellPositions.compactMap(\.time).map { ($0 * 1000).rounded() / 1000 }, [6.667, 13.333, 20, 26.667, 33.333])
        XCTAssertEqual(try XCTUnwrap(first.dwellTime), 100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(plan.channels[1].dwellTime), 50, accuracy: 1e-9)
        XCTAssertEqual(first.path.count, 10)
        XCTAssertEqual(first.dwellPositions.last?.position, [-10, 0, 20])
    }

    func testBrachyPlanDeviationsAreReported() throws {
        let dataSet = brachyPlan()
        let setup = try XCTUnwrap((dataSet.element(forTagName: "ApplicationSetupSequence") as? DataSequence)?.items.first)
        let channel = try XCTUnwrap((setup.element(withName: "ChannelSequence") as? DataSequence)?.items.last)
        channel.elements.removeAll { ["ChannelTotalTime", "ReferencedSourceNumber"].contains($0.name) }
        let source = try XCTUnwrap(DataElement(withTagName: "ReferencedSourceNumber", dataset: dataSet, parent: channel))
        XCTAssertTrue(source.setValue("7"))
        channel.elements.append(source)
        let plan = try XCTUnwrap(DICOMRTBrachyPlan(dataSet: dataSet))
        XCTAssertTrue(plan.issues.contains { $0.contains("dwell times unknown") }, plan.issues.joined(separator: "\n"))
        XCTAssertTrue(plan.issues.contains { $0.contains("source 7 not in the Source Sequence") }, plan.issues.joined(separator: "\n"))
        XCTAssertEqual(plan.channels[1].dwellPositions.count, 5)
        XCTAssertNil(plan.channels[1].dwellTime)
    }

    func testBrachyPlanPassesTheIODValidator() {
        let report = DICOMIODValidator().validate(brachyPlan())
        XCTAssertTrue(report.isValid, report.findings.map(\.description).joined(separator: "\n"))
    }

    // MARK: Treatment record

    private func ionRecord() -> DataSet {
        let b = Builder()
        b.common(sopClass: DICOMRTBeamsTreatmentRecord.ionSOPClassUID, modality: "RTRECORD")
        b.element("InstanceCreationDate", "20261202")
        b.element("InstanceCreationTime", "080000")
        b.element("TreatmentDate", "20261202")
        b.element("TreatmentTime", "081500")
        b.element("NumberOfFractionsPlanned", "30")
        b.element("PrimaryDosimeterUnit", "MU")
        b.sequence("TreatmentMachineSequence", items: [{ item in
            b.element("TreatmentMachineName", "Synthetic Gantry", in: item)
            for name in ["Manufacturer", "InstitutionName", "ManufacturerModelName", "DeviceSerialNumber"] { b.element(name, "", in: item) }
        }])
        b.sequence("ReferencedRTPlanSequence", items: [{ item in
            b.element("ReferencedSOPClassUID", DICOMRTIonPlan.sopClassUID, in: item)
            b.element("ReferencedSOPInstanceUID", "1.2.826.0.1.3680043.10.392.8.1", in: item)
        }])
        b.sequence("TreatmentSessionIonBeamSequence", items: [1, 2].map { number in { beam in
            b.element("ReferencedBeamNumber", "\(number)", in: beam)
            b.element("BeamName", number == 1 ? "G0" : "G90", in: beam)
            b.element("RadiationType", "PROTON", in: beam)
            b.element("CurrentFractionNumber", "3", in: beam)
            b.element("TreatmentDeliveryType", "TREATMENT", in: beam)
            b.element("TreatmentTerminationStatus", number == 1 ? "NORMAL" : "OPERATOR", in: beam)
            b.element("SpecifiedPrimaryMeterset", number == 1 ? "1.25" : "0.5", in: beam)
            b.element("DeliveredPrimaryMeterset", number == 1 ? "1.25" : "0.3", in: beam)
            b.element("BeamType", "STATIC", in: beam)
            b.element("ScanMode", "MODULATED", in: beam)
            b.element("TreatmentVerificationStatus", "VERIFIED", in: beam)
            for count in ["NumberOfWedges", "NumberOfCompensators", "NumberOfBoli", "NumberOfBlocks", "NumberOfRangeShifters",
                          "NumberOfLateralSpreadingDevices", "NumberOfRangeModulators"] {
                b.element(count, "0", in: beam)
            }
            b.element("PatientSupportType", "TABLE", in: beam)
            b.element("NumberOfControlPoints", "1", in: beam)
            b.sequence("IonControlPointDeliverySequence", in: beam, items: [{ point in
                b.element("ReferencedControlPointIndex", "0", in: point)
                b.element("TreatmentControlPointDate", "20261202", in: point)
                b.element("TreatmentControlPointTime", "081500", in: point)
                b.element("SpecifiedMeterset", number == 1 ? "1.25" : "0.5", in: point)
                b.element("DeliveredMeterset", number == 1 ? "1.25" : "0.3", in: point)
            }])
        } })
        return b.dataSet
    }

    func testIonTreatmentRecordDeliveredAgainstPlanned() throws {
        let record = try XCTUnwrap(DICOMRTBeamsTreatmentRecord(dataSet: ionRecord()))
        XCTAssertTrue(record.isIon)
        XCTAssertTrue(record.issues.isEmpty, record.issues.joined(separator: "\n"))
        XCTAssertEqual(record.referencedPlanUID, "1.2.826.0.1.3680043.10.392.8.1")
        XCTAssertEqual(record.beams.map(\.deliveredMeterset), [1.25, 0.3])
        XCTAssertEqual(record.beams.map(\.terminationStatus), ["NORMAL", "OPERATOR"])
        XCTAssertEqual(record.beams[1].deliveredFraction ?? 0, 0.6, accuracy: 1e-9)
        XCTAssertEqual(record.beams[0].treatmentDate, "20261202")
        XCTAssertEqual(record.beams[0].controlPointsDelivered, 1)
        let plan = try XCTUnwrap(DICOMRTIonPlan(dataSet: ionPlan()))
        let metersets = Dictionary(uniqueKeysWithValues: plan.beams.compactMap { beam in beam.meterset.map { (beam.number, $0) } })
        XCTAssertEqual(record.planned(metersets).map(\.planned), [1.25, 0.5])
        XCTAssertNil(DICOMRTBeamsTreatmentRecord(dataSet: ionPlan()))
    }

    func testIonTreatmentRecordPassesTheIODValidator() {
        let report = DICOMIODValidator().validate(ionRecord())
        XCTAssertTrue(report.isValid, report.findings.map(\.description).joined(separator: "\n"))
    }
}
