import XCTest
@testable import DcmSwift

/// The Information Entity of the modules and attributes of an IOD: the IE
/// column of the IOD Module Tables of PS3.3 Annex A, generated into the
/// resource, and the entity of an attribute through macros and Sequences.
final class DcmSwiftInformationEntityTests: XCTestCase {
    private let specification = DICOMIODSpecification.shared

    private static let ct = "1.2.840.10008.5.1.4.1.1.2"
    private static let ultrasoundMultiframe = "1.2.840.10008.5.1.4.1.1.3.1"
    private static let comprehensiveSR = "1.2.840.10008.5.1.4.1.1.88.33"
    private static let rtStructureSet = "1.2.840.10008.5.1.4.1.1.481.3"
    private static let enhancedCT = "1.2.840.10008.5.1.4.1.1.2.1"

    private func entities(_ keyword: String, _ uid: String) throws -> [DICOMInformationEntity]? {
        let tag = try XCTUnwrap(DicomSpec.shared.dataTag(forName: keyword), keyword)
        return specification.informationEntities(ofAttribute: tag.code, sopClassUID: uid)
    }

    func testEveryModuleOfEveryIODHasItsInformationEntity() throws {
        var entities = Set<DICOMInformationEntity>()
        for uid in specification.sopClassUIDs {
            let iod = try XCTUnwrap(specification.iod(forSOPClass: uid))
            for module in iod.modules {
                let entity = try XCTUnwrap(module.informationEntity, "\(iod.name): \(module.name)")
                XCTAssertFalse(entity.rawValue.isEmpty)
                entities.insert(entity)
            }
            // A Functional Group Macro has no row of its own in the IOD Module Table.
            XCTAssertTrue(iod.functionalGroups.allSatisfy { $0.informationEntity == nil }, iod.name)
        }
        XCTAssertTrue(entities.isSuperset(of: [.patient, .study, .series, .equipment, .frameOfReference, .image]))
        // The entity of the instance, proper to the IOD.
        for name in ["SR Document", "Structure Set", "Waveform", "Presentation State", "Encapsulated Document"] {
            XCTAssertTrue(entities.contains(DICOMInformationEntity(rawValue: name)), name)
        }
    }

    func testTheModulesOfAnIODAreGroupedByEntityAsInItsTable() throws {
        let ct = try XCTUnwrap(specification.iod(forSOPClass: Self.ct))
        func entity(_ module: String) -> DICOMInformationEntity? { ct.modules.first { $0.name == module }?.informationEntity }
        XCTAssertEqual(entity("Patient"), .patient)
        XCTAssertEqual(entity("Clinical Trial Subject"), .patient)
        XCTAssertEqual(entity("General Study"), .study)
        XCTAssertEqual(entity("Patient Study"), .study)
        XCTAssertEqual(entity("General Series"), .series)
        XCTAssertEqual(entity("Frame of Reference"), .frameOfReference)
        XCTAssertEqual(entity("General Equipment"), .equipment)
        XCTAssertEqual(entity("Image Pixel"), .image)
        XCTAssertEqual(entity("CT Image"), .image)
        XCTAssertEqual(entity("SOP Common"), .image)
        // The cell of an IE spans the rows of its modules: the last of them has it too.
        XCTAssertNotNil(ct.modules.last?.informationEntity)

        let structureSet = try XCTUnwrap(specification.iod(forSOPClass: Self.rtStructureSet))
        XCTAssertEqual(structureSet.modules.first { $0.name == "ROI Contour" }?.informationEntity?.rawValue, "Structure Set")
        XCTAssertEqual(structureSet.modules.first { $0.name == "SOP Common" }?.informationEntity?.rawValue, "Structure Set")
    }

    func testTheEntityOfTheCommonAttributesInFiveIODs() throws {
        let document = DICOMInformationEntity(rawValue: "SR Document"), structureSet = DICOMInformationEntity(rawValue: "Structure Set")
        // The entity of the instance: Image, or the one proper to the IOD.
        let instance: [(String, DICOMInformationEntity)] = [
            (Self.ct, .image), (Self.ultrasoundMultiframe, .image), (Self.comprehensiveSR, document),
            (Self.rtStructureSet, structureSet), (Self.enhancedCT, .image),
        ]
        for (uid, own) in instance {
            XCTAssertEqual(try entities("PatientName", uid), [.patient], uid)
            XCTAssertEqual(try entities("StudyDescription", uid), [.study], uid)
            XCTAssertEqual(try entities("SeriesDescription", uid), [.series], uid)
            XCTAssertEqual(try entities("Modality", uid), [.series], uid)
            XCTAssertEqual(try entities("Manufacturer", uid), [.equipment], uid)
            XCTAssertEqual(try entities("InstanceNumber", uid), [own], uid)
            XCTAssertEqual(try entities("SOPInstanceUID", uid), [own], uid)
        }
        for uid in [Self.ct, Self.ultrasoundMultiframe, Self.rtStructureSet, Self.enhancedCT] {
            XCTAssertEqual(try entities("FrameOfReferenceUID", uid), [.frameOfReference], uid)
        }
        // The SR IODs have no Frame of Reference Module: the attribute is in no module.
        XCTAssertNil(try entities("FrameOfReferenceUID", Self.comprehensiveSR))
    }

    func testTheLevelAtWhichInstancesShareAnEntity() throws {
        XCTAssertEqual(DICOMInformationEntity.patient.level, .patient)
        XCTAssertEqual(DICOMInformationEntity.study.level, .study)
        XCTAssertEqual(DICOMInformationEntity.series.level, .series)
        XCTAssertEqual(DICOMInformationEntity.equipment.level, .series)
        XCTAssertEqual(DICOMInformationEntity.frameOfReference.level, .series)
        XCTAssertEqual(DICOMInformationEntity.image.level, .instance)
        XCTAssertEqual(DICOMInformationEntity(rawValue: "SR Document").level, .instance)
        XCTAssertEqual(DICOMInformationEntity(rawValue: "Acquisition").level, .instance)
        XCTAssertEqual(DICOMInformationEntityLevel.allCases.sorted(), [.instance, .series, .study, .patient])

        func level(_ keyword: String, _ uid: String) throws -> DICOMInformationEntityLevel? {
            specification.level(ofAttributeAt: [try XCTUnwrap(DicomSpec.shared.dataTag(forName: keyword)).code], sopClassUID: uid)
        }
        for uid in [Self.ct, Self.comprehensiveSR, Self.rtStructureSet, Self.enhancedCT] {
            XCTAssertEqual(try level("PatientName", uid), .patient, uid)
            XCTAssertEqual(try level("PatientID", uid), .patient, uid)
            XCTAssertEqual(try level("StudyDescription", uid), .study, uid)
            XCTAssertEqual(try level("StudyInstanceUID", uid), .study, uid)
            XCTAssertEqual(try level("SeriesDescription", uid), .series, uid)
            XCTAssertEqual(try level("Manufacturer", uid), .series, uid)
            XCTAssertEqual(try level("InstanceNumber", uid), .instance, uid)
        }
        XCTAssertEqual(try level("FrameOfReferenceUID", Self.ct), .series)
        // Of two entities, Acquisition and Image: the narrowest level.
        XCTAssertEqual(try level("AcquisitionNumber", Self.ct), .instance)
        // In no module of the IOD, or an unknown SOP Class: no level.
        XCTAssertNil(try level("FrameOfReferenceUID", Self.comprehensiveSR))
        XCTAssertNil(try level("PatientName", "1.2.3.4"))
    }

    func testAnAttributeOfSeveralEntitiesHasAllOfThem() throws {
        // Acquisition Number: General Acquisition (Acquisition) and General Image (Image).
        XCTAssertEqual(try entities("AcquisitionNumber", Self.ct), [DICOMInformationEntity(rawValue: "Acquisition"), .image])
        XCTAssertEqual(try entities("AcquisitionDateTime", Self.ultrasoundMultiframe),
                       [DICOMInformationEntity(rawValue: "Acquisition"), .image])
        // Held by two modules of the same entity: said once.
        XCTAssertEqual(try entities("SOPClassUID", Self.ct), [.image])
    }

    func testAnAttributeIsFoundThroughMacrosAndSequences() throws {
        // Referenced Series Sequence > Series Instance UID, of the Common Instance Reference Module.
        XCTAssertEqual(specification.informationEntities(ofAttributeAt: ["00081115", "0020000E"], sopClassUID: Self.ct), [.image])
        // A code macro included in a Sequence: Procedure Code Sequence > Code Value, of General Study.
        XCTAssertEqual(specification.informationEntities(ofAttributeAt: ["00081032", "00080100"], sopClassUID: Self.ct), [.study])
        // ROI Contour Sequence > Contour Sequence > Contour Data.
        XCTAssertEqual(specification.informationEntities(ofAttributeAt: ["30060039", "30060040", "30060050"], sopClassUID: Self.rtStructureSet),
                       [DICOMInformationEntity(rawValue: "Structure Set")])
        // The same tag elsewhere than where its module nests it is in no module.
        XCTAssertNil(specification.informationEntities(ofAttributeAt: ["30060039", "00100010"], sopClassUID: Self.rtStructureSet))
        // Lower case, and the padding of a UID read from a file.
        XCTAssertEqual(specification.informationEntities(ofAttributeAt: ["00081115", "0020000e"], sopClassUID: Self.ct + "\0"), [.image])
        // A repeating group: Overlay Rows of the Overlay Plane Module.
        XCTAssertEqual(specification.informationEntities(ofAttribute: "60020010", sopClassUID: Self.ct), [.image])
    }

    func testTheFunctionalGroupsOfAnEnhancedIOD() throws {
        // Pixel Spacing is not a top-level attribute of Enhanced CT…
        XCTAssertNil(try entities("PixelSpacing", Self.enhancedCT))
        // …it is in the Pixel Measures macro, shared or per frame: of the Image, as the module of the groups.
        for groups in ["52009229", "52009230"] {
            XCTAssertEqual(specification.informationEntities(ofAttributeAt: [groups], sopClassUID: Self.enhancedCT), [.image])
            XCTAssertEqual(specification.informationEntities(ofAttributeAt: [groups, "00289110"], sopClassUID: Self.enhancedCT), [.image])
            XCTAssertEqual(specification.informationEntities(ofAttributeAt: [groups, "00289110", "00280030"], sopClassUID: Self.enhancedCT), [.image])
            // Not a macro of the IOD.
            XCTAssertNil(specification.informationEntities(ofAttributeAt: [groups, "00100010"], sopClassUID: Self.enhancedCT))
        }
        // An IOD without functional groups has none.
        XCTAssertNil(specification.informationEntities(ofAttributeAt: ["52009229", "00289110"], sopClassUID: Self.ct))
    }

    func testWhatIsInNoModuleHasNoEntity() throws {
        // A private attribute, an attribute outside the IOD, an unknown SOP Class, an empty path.
        XCTAssertNil(specification.informationEntities(ofAttribute: "00091001", sopClassUID: Self.ct))
        XCTAssertNil(try entities("ContourData", Self.ct))
        XCTAssertNil(specification.informationEntities(ofAttribute: "00100010", sopClassUID: "1.2.3.4"))
        XCTAssertNil(specification.informationEntities(ofAttributeAt: [], sopClassUID: Self.ct))
    }

    func testTheEntityOfAnAttributeOfADataSet() throws {
        let dataSet = DcmSwiftIODValidationTests.secondaryCaptureImage()
        XCTAssertEqual(specification.informationEntities(ofAttributeNamed: "PatientName", in: dataSet), [.patient])
        XCTAssertEqual(specification.informationEntities(ofAttributeNamed: "ConversionType", in: dataSet), [.equipment])
        XCTAssertEqual(specification.informationEntities(ofAttributeNamed: "Rows", in: dataSet), [.image])
        XCTAssertNil(specification.informationEntities(ofAttributeNamed: "NotAKeyword", in: dataSet))
        XCTAssertNil(specification.informationEntities(ofAttributeNamed: "PatientName", in: DataSet()))
        XCTAssertEqual(DICOMInformationEntity.frameOfReference.description, "Frame of Reference")
    }
}
