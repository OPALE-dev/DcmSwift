import XCTest
@testable import DcmSwift

/// The teeth an intra-oral image shows (PS3.3 C.8.11.7, 10.5; PS3.16 CID 4016 to 4019, 4025; ISO 3950).
final class DcmSwiftDentitionTests: XCTestCase {
    func testTheNotationsOfATooth() throws {
        let molar = try XCTUnwrap(DICOMTooth(iso3950: "18"))
        XCTAssertEqual(molar.quadrant, 1)
        XCTAssertEqual(molar.position, 8)
        XCTAssertEqual(molar.universal, "1")
        XCTAssertEqual(molar.kind, .thirdMolar)
        XCTAssertTrue(molar.isMaxillary && molar.isRight)
        // The Universal numbers go around the mouth from the upper right third molar.
        for (universal, iso) in [("8", "11"), ("9", "21"), ("16", "28"), ("17", "38"), ("24", "31"), ("25", "41"), ("32", "48"),
                                 ("A", "55"), ("E", "51"), ("F", "61"), ("J", "65"), ("K", "75"), ("O", "71"), ("P", "81"), ("T", "85")] {
            let tooth = try XCTUnwrap(DICOMTooth(universal: universal), universal)
            XCTAssertEqual(tooth.iso3950, iso, universal)
            XCTAssertEqual(tooth.universal, universal, iso)
        }
        // Every tooth of both dentitions goes back and forth.
        for tooth in DICOMTooth.all(.permanent) + DICOMTooth.all(.deciduous) {
            XCTAssertEqual(DICOMTooth(iso3950: tooth.iso3950), tooth)
            XCTAssertEqual(DICOMTooth(universal: tooth.universal), tooth)
        }
        XCTAssertEqual(DICOMTooth.all(.permanent).count, 32)
        XCTAssertEqual(DICOMTooth.all(.deciduous).count, 20)
        XCTAssertEqual(DICOMTooth(universal: "51")?.isSupernumerary, true)
        XCTAssertEqual(DICOMTooth(universal: "AS")?.iso3950, "55")
        XCTAssertEqual(DICOMTooth(iso3950: "55")?.kind, .secondMolar)
        XCTAssertEqual(DICOMTooth(iso3950: "54")?.place.iso3950, "14")
        XCTAssertNil(DICOMTooth(iso3950: "19"))
        XCTAssertNil(DICOMTooth(iso3950: "56"))
        XCTAssertNil(DICOMTooth(iso3950: "91"))
        XCTAssertNil(DICOMTooth(universal: "33"))
        XCTAssertNil(DICOMTooth(universal: "U"))
    }

    func testEveryToothOfTheContextGroupsIsReadFromItsCode() throws {
        let terminology = DICOMTerminology.shared
        let permanent = try XCTUnwrap(terminology.contextGroup(4018)).codes
        let deciduous = try XCTUnwrap(terminology.contextGroup(4019)).codes
        let supernumerary = try XCTUnwrap(terminology.contextGroup(4025)).codes
        XCTAssertEqual(Set(permanent.compactMap { DICOMTooth(code: $0) }), Set(DICOMTooth.all(.permanent)))
        XCTAssertEqual(Set(deciduous.compactMap { DICOMTooth(code: $0) }), Set(DICOMTooth.all(.deciduous)))
        XCTAssertTrue(supernumerary.allSatisfy { DICOMTooth(code: $0)?.isSupernumerary == true })
        // By value: the meaning written by a device does not matter.
        let firstMolar = DICOMTooth(code: DICOMCode("865995000", scheme: "SCT", meaning: "Première molaire"))
        XCTAssertEqual(firstMolar?.iso3950, "16")
        XCTAssertEqual(DICOMTooth(iso3950: "16")?.code?.value, "865995000")
        // The lateral incisor PS3.16 names without its kind.
        XCTAssertEqual(DICOMTooth(code: DICOMCode("423331005", scheme: "SCT", meaning: ""))?.iso3950, "32")
        // ISO 3950 and Universal codes, whatever the designator.
        XCTAssertEqual(DICOMTooth(code: DICOMCode("36", scheme: "ISO3950-1984", meaning: "Tooth 36"))?.kind, .firstMolar)
        XCTAssertEqual(DICOMTooth(code: DICOMCode("36", scheme: "99FDI", meaning: ""))?.iso3950, "36")
        XCTAssertEqual(DICOMTooth(code: DICOMCode("3", scheme: "UNIVERSAL", meaning: ""))?.iso3950, "16")
        // An unknown scheme, by its meaning.
        XCTAssertEqual(DICOMTooth(code: DICOMCode("T-54260", scheme: "SRT", meaning: "Upper left cuspid"))?.iso3950, "23")
        XCTAssertNil(DICOMTooth(code: DICOMCode("70925003", scheme: "SCT", meaning: "Maxilla")))
    }

    func testTheTeethOfAnIntraOralImage() throws {
        let image = DICOMDataSetBuilder()
        image.set("Modality", "IO")
        image.sequence("AnatomicRegionSequence", items: [{ region in
            image.set("CodeValue", "70925003", in: region)
            image.set("CodingSchemeDesignator", "SCT", in: region)
            image.set("CodeMeaning", "Maxilla", in: region)
            image.sequence("AnatomicRegionModifierSequence", in: region, items: [{ modifier in
                image.set("CodeValue", "699507006", in: modifier)
                image.set("CodingSchemeDesignator", "SCT", in: modifier)
                image.set("CodeMeaning", "First molar region", in: modifier)
            }])
        }])
        image.sequence("PrimaryAnatomicStructureSequence", items: [
            { item in
                image.set("CodeValue", "865995000", in: item)
                image.set("CodingSchemeDesignator", "SCT", in: item)
                image.set("CodeMeaning", "Permanent maxillary right first molar tooth", in: item)
            },
            { item in
                image.set("CodeValue", "17", in: item)
                image.set("CodingSchemeDesignator", "ISO3950", in: item)
                image.set("CodeMeaning", "Tooth 17", in: item)
            },
            { item in
                image.set("CodeValue", "39352004", in: item)
                image.set("CodingSchemeDesignator", "SCT", in: item)
                image.set("CodeMeaning", "Joint", in: item)
            },
        ])
        let anatomy = DICOMDentalAnatomy.of(image.finish())
        XCTAssertEqual(anatomy.regions.map(\.value), ["70925003"])
        XCTAssertEqual(anatomy.regionModifiers.map(\.value), ["699507006"])
        XCTAssertEqual(anatomy.teeth.map(\.iso3950), ["16", "17"])
        XCTAssertEqual(anatomy.otherStructures.map(\.meaning), ["Joint"])
        XCTAssertEqual(anatomy.jaws?.upper, true)
        XCTAssertEqual(anatomy.jaws?.lower, false)
        XCTAssertEqual(anatomy.modifierPositions, [6])
        // Teeth named: none implied.
        XCTAssertTrue(anatomy.impliedTeeth(laterality: "R").isEmpty)
    }

    func testTheTeethARegionAndItsModifiersImply() throws {
        var anatomy = DICOMDentalAnatomy()
        anatomy.regions = [DICOMCode("91609006", scheme: "SCT", meaning: "Mandible")]
        anatomy.regionModifiers = [DICOMCode("699510004", scheme: "SCT", meaning: "Canine region"),
                                   DICOMCode("x", scheme: "99LOCAL", meaning: "Lateral incisor region")]
        XCTAssertEqual(anatomy.impliedTeeth(laterality: "L").map(\.iso3950), ["32", "33"])
        XCTAssertEqual(anatomy.impliedTeeth(laterality: nil).map(\.iso3950), ["32", "33", "42", "43"])
        anatomy.regionModifiers = []
        XCTAssertTrue(anatomy.impliedTeeth(laterality: "L").isEmpty)
    }

    func testTheCodesOfAJaw() throws {
        let terminology = DICOMTerminology.shared
        let regions = try XCTUnwrap(terminology.contextGroup(4016)).codes
        let arches = try XCTUnwrap(terminology.contextGroup(4061)).codes
        for jaw in DICOMDentalAnatomy.Jaw.allCases {
            XCTAssertTrue(regions.contains { $0.sameConcept(as: jaw.region) && $0.meaning == jaw.region.meaning }, "\(jaw)")
            XCTAssertTrue(arches.contains { $0.sameConcept(as: jaw.arch) && $0.meaning == jaw.arch.meaning }, "\(jaw)")
            XCTAssertEqual(DICOMDentalAnatomy.Jaw(code: jaw.region), jaw)
            XCTAssertEqual(DICOMDentalAnatomy.Jaw(code: jaw.arch), jaw)
        }
        XCTAssertEqual(DICOMDentalAnatomy.Jaw(code: DICOMCode("T-11170", scheme: "SRT", meaning: "Mandibular dental arch")), .mandible)
        XCTAssertEqual(DICOMDentalAnatomy.Jaw(code: DICOMCode("x", scheme: "99LOCAL", meaning: "Upper jaw, maxilla")), .maxilla)
        XCTAssertNil(DICOMDentalAnatomy.Jaw(code: DICOMCode("123851003", scheme: "SCT", meaning: "Mouth")))
        var anatomy = DICOMDentalAnatomy()
        anatomy.regions = [DICOMDentalAnatomy.Jaw.maxilla.region]
        XCTAssertEqual(anatomy.jaws?.upper, true)
        XCTAssertEqual(anatomy.jaws?.lower, false)
    }

    func testTheTeethOfAFrame() throws {
        let frames = DICOMDataSetBuilder()
        frames.set("NumberOfFrames", "2")
        frames.sequence("PrimaryAnatomicStructureSequence", items: [{ item in
            frames.set("CodeValue", "11", in: item)
            frames.set("CodingSchemeDesignator", "ISO3950", in: item)
        }])
        frames.sequence("PerFrameFunctionalGroupsSequence", items: [{ _ in }, { group in
            frames.sequence("FrameAnatomySequence", in: group, items: [{ anatomy in
                frames.set("FrameLaterality", "L", in: anatomy)
                frames.sequence("PrimaryAnatomicStructureSequence", in: anatomy, items: [{ item in
                    frames.set("CodeValue", "21", in: item)
                    frames.set("CodingSchemeDesignator", "ISO3950", in: item)
                }])
            }])
        }])
        let dataSet = frames.finish()
        XCTAssertEqual(DICOMDentalAnatomy.of(dataSet, frame: 0).teeth.map(\.iso3950), ["11"])
        XCTAssertEqual(DICOMDentalAnatomy.of(dataSet, frame: 1).teeth.map(\.iso3950), ["21"])
    }
}
