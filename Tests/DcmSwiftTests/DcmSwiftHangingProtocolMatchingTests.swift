import Foundation
import XCTest
@testable import DcmSwift

/// Hanging Protocols applied (PS3.4 U, PS3.3 C.23): definitions met, image
/// sets selected, display sets filtered and sorted, protocols ranked.
final class DcmSwiftHangingProtocolMatchingTests: XCTestCase {
    private typealias HP = DICOMHangingProtocol

    /// A synthetic image: top-level texts, and what a closure adds.
    private func image(_ texts: [String: String], _ more: (DICOMDataSetBuilder) -> Void = { _ in }) -> DataSet {
        let builder = DICOMDataSetBuilder()
        for (name, value) in texts { builder.set(name, value) }
        more(builder)
        return builder.finish()
    }

    private func mammogram(_ side: String, _ view: String, time: String = "101500") -> DataSet {
        image(["Modality": "MG", "ImageLaterality": side, "ViewPosition": view, "BodyPartExamined": "BREAST",
               "PatientOrientation": side == "R" ? "A\\R" : "P\\L", "AcquisitionDate": "20261204", "AcquisitionTime": time])
    }

    func testSelectorsMatchTopLevelSequencesAndFunctionalGroups() {
        let chest = image(["Modality": "CT", "BodyPartExamined": "CHEST", "Rows": "512"]) { builder in
            builder.code("AnatomicRegionSequence", DICOMCode("51185008", scheme: "SCT", meaning: "Chest"))
            builder.sequence("SharedFunctionalGroupsSequence", items: [{ group in
                builder.sequence("CTXRayDetailsSequence", in: group, items: [{ details in
                    builder.set("FilterType", "BODY", in: details)
                }])
            }])
        }
        XCTAssertEqual(HP.Selector.text(0x0008_0060, ["MR", "CT"]).matches(chest), true)
        XCTAssertEqual(HP.Selector.text(0x0008_0060, ["MR"]).matches(chest), false)
        XCTAssertNil(HP.Selector.text(0x0018_5101, ["CC"]).matches(chest))
        // A decimal string compared as a number, an integer string as well.
        XCTAssertEqual(HP.Selector(attribute: 0x0028_0010, vr: "US", valueNumber: 1, values: .integers([512])).matches(chest), true)
        // A code in a sequence, by its value and scheme.
        XCTAssertEqual(HP.Selector(attribute: 0x0008_2218, vr: "SQ", values: .codes([DICOMCode("51185008", scheme: "sct", meaning: "Thorax")]))
            .matches(chest), true)
        // An attribute of an Item, by its Sequence Pointer.
        XCTAssertEqual(HP.Selector(attribute: 0x0008_0100, vr: "SH", valueNumber: 1, values: .texts(["51185008"]),
                                   sequencePointers: [0x0008_2218]).matches(chest), true)
        // An attribute of a functional group, shared.
        XCTAssertEqual(HP.Selector(attribute: 0x0018_1160, vr: "SH", valueNumber: 1, values: .texts(["BODY"]),
                                   functionalGroupPointer: 0x0018_9325).matches(chest), true)
    }

    func testPrivateAttributeIsFoundByItsCreator() {
        let tagged = image([:]) { builder in
            let creator = DataElement(withTag: DataTag(withGroup: "0009", element: "0012"), dataset: builder.dataSet)
            creator.vr = .LO
            _ = creator.setTextValues(["DICOMIX TEST"])
            builder.dataSet.add(element: creator)
            let value = DataElement(withTag: DataTag(withGroup: "0009", element: "1201"), dataset: builder.dataSet)
            value.vr = .CS
            _ = value.setTextValues(["SCREENING"])
            builder.dataSet.add(element: value)
        }
        let selector = HP.Selector(attribute: 0x0009_1001, vr: "CS", valueNumber: 1, values: .texts(["SCREENING"]), privateCreator: "DICOMIX TEST")
        XCTAssertEqual(selector.matches(tagged), true)
        XCTAssertNil(HP.Selector(attribute: 0x0009_1001, vr: "CS", values: .texts(["SCREENING"]), privateCreator: "OTHER").matches(tagged))
    }

    func testImageSetUsageFlagDecidesForAnAbsentAttribute() {
        let mg = mammogram("R", "CC")
        let absent = HP.Selector.text(0x0018_0015, ["CHEST"])
        XCTAssertTrue(HP.ImageSet(selectors: [HP.ImageSetSelector(usage: .match, selector: .text(0x0008_0060, ["MG"])),
                                              HP.ImageSetSelector(usage: .match, selector: .text(0x0008_103E, ["X"]))],
                                  timeBasedSets: [.current(1)]).contains(mg))
        XCTAssertFalse(HP.ImageSet(selectors: [HP.ImageSetSelector(usage: .noMatch, selector: .text(0x0008_103E, ["X"]))],
                                   timeBasedSets: [.current(1)]).contains(mg))
        // Present but different: never kept.
        XCTAssertFalse(HP.ImageSet(selectors: [HP.ImageSetSelector(usage: .match, selector: absent)], timeBasedSets: []).contains(mg))
    }

    func testFiltersAndSorts() {
        let images = [mammogram("L", "MLO", time: "101000"), mammogram("R", "CC", time: "100500"), mammogram("R", "CC", time: "102000"),
                      mammogram("R", "MLO")]
        let rightCC = [HP.FilterOperation(selector: .text(0x0020_0062, ["R"]), filterOperator: .memberOf),
                       HP.FilterOperation(selector: .text(0x0018_5101, ["CC"]), filterOperator: .memberOf)]
        let kept = images.filter { image in rightCC.allSatisfy { $0.keeps(image) } }
        XCTAssertEqual(kept.count, 2)
        let latest = HP.SortingOperation.sorted(kept, by: [HP.SortingOperation(category: "BY_ACQ_TIME", direction: .decreasing)]) { ($0, 0) }
        XCTAssertEqual(latest.first?.textValues(forTag: "AcquisitionTime")?.first, "102000")
        XCTAssertFalse(HP.FilterOperation(selector: .text(0x0018_5101, ["CC"]), filterOperator: .notMemberOf).keeps(kept[0]))
        // Numeric operators, ranges, presence, and the usage flag for an absent attribute.
        let slice = image(["Modality": "CT", "SliceThickness": "2.5", "ImageOrientationPatient": "1\\0\\0\\0\\1\\0",
                           "ImagePositionPatient": "0\\0\\-40"])
        let thickness = HP.Selector(attribute: 0x0018_0050, vr: "DS", valueNumber: 1, values: .texts(["1", "3"]))
        XCTAssertTrue(HP.FilterOperation(selector: thickness, filterOperator: .rangeIncluded).keeps(slice))
        XCTAssertFalse(HP.FilterOperation(selector: thickness, filterOperator: .rangeExcluded).keeps(slice))
        XCTAssertTrue(HP.FilterOperation(selector: HP.Selector(attribute: 0x0018_0050, vr: "DS", values: .reals([2])),
                                         filterOperator: .greaterThan).keeps(slice))
        XCTAssertTrue(HP.FilterOperation(selector: HP.Selector(attribute: 0x0018_0050), presence: .present).keeps(slice))
        XCTAssertFalse(HP.FilterOperation(selector: .text(0x0018_5101, ["AP"]), filterOperator: .memberOf).keeps(slice))
        XCTAssertTrue(HP.FilterOperation(selector: .text(0x0018_5101, ["AP"]), filterOperator: .memberOf, usage: .match).keeps(slice))
        // The plane of the image, by its orientation.
        let axial = HP.FilterOperation(selector: HP.Selector(vr: "CS", values: .texts(["AXIAL"])), category: "IMAGE_PLANE", filterOperator: .memberOf)
        XCTAssertTrue(axial.keeps(slice))
        XCTAssertFalse(axial.keeps(images[0]))
        // Along the axis: by the position on the normal.
        let lower = image(["ImageOrientationPatient": "1\\0\\0\\0\\1\\0", "ImagePositionPatient": "0\\0\\-80"])
        let ordered = HP.SortingOperation.sorted([slice, lower], by: [HP.SortingOperation(category: "ALONG_AXIS")]) { ($0, 0) }
        XCTAssertTrue(ordered[0] === lower)
    }

    func testDefinitionsAndRanking() {
        let study = [mammogram("R", "CC"), mammogram("L", "CC")]
        var screening = HP(name: "MG site", description: "", level: .site, creator: "tests")
        screening.definitions = [HP.Definition(modality: "MG", anatomicRegion: DICOMCode("76752008", scheme: "SCT", meaning: "Breast"),
                                               laterality: "B")]
        XCTAssertEqual(screening.match(study)?.criteria.count, 3)
        XCTAssertNil(screening.match([mammogram("R", "CC")]), "both sides are asked for")
        var mine = HP(name: "MG mine", description: "", level: .singleUser, creator: "tests")
        mine.definitions = [HP.Definition(modality: "CT"), HP.Definition(modality: "MG")]
        XCTAssertEqual(mine.match(study), HP.Match(definition: 1, criteria: [.modality("MG")]))
        var prior = HP(name: "MG prior", description: "", level: .manufacturer, creator: "tests")
        prior.definitions = [HP.Definition(modality: "MG")]
        prior.numberOfPriorsReferenced = 1
        var chest = HP(name: "CT", description: "", creator: "tests")
        chest.definitions = [HP.Definition(modality: "CT")]
        let protocols = [screening, mine, prior, chest]
        XCTAssertEqual(HP.ranked(protocols, for: study, priors: 0).map(\.hangingProtocol.name), ["MG mine", "MG site", "MG prior"])
        XCTAssertEqual(HP.ranked(protocols, for: study, priors: 2).map(\.hangingProtocol.name), ["MG prior", "MG mine", "MG site"])
        // Procedure and reason codes, also in the request.
        let request = image(["Modality": "CT"]) { builder in
            builder.code("ProcedureCodeSequence", DICOMCode("CTCHEST", scheme: "99X", meaning: "CT chest"))
            builder.sequence("RequestAttributesSequence", items: [{ item in
                builder.code("ReasonForRequestedProcedureCodeSequence", DICOMCode("NODULE", scheme: "99X", meaning: "Nodule"), in: item)
            }])
        }
        let coded = HP.Definition(modality: "CT", procedures: [DICOMCode("CTCHEST", scheme: "99X", meaning: "")],
                                  reasons: [DICOMCode("NODULE", scheme: "99X", meaning: "")])
        XCTAssertEqual(coded.criteria(metBy: [request])?.count, 3)
    }

    func testACodeOfSNOMEDRTUnderAnOlderDesignator() {
        // A view code written under SNM3 is the code a protocol asks for under SRT.
        let selector = HP.Selector(attribute: 0x0054_0220, vr: "SQ", values: .codes([DICOMCode("R-10242", scheme: "SRT", meaning: "cranio-caudal")]))
        for scheme in ["SRT", "SNM3", "99SDM"] {
            let view = image(["Modality": "MG"]) { $0.code("ViewCodeSequence", DICOMCode("R-10242", scheme: scheme, meaning: "cranio-caudal")) }
            XCTAssertEqual(selector.matches(view), true, scheme)
        }
        let other = image(["Modality": "MG"]) { $0.code("ViewCodeSequence", DICOMCode("R-10242", scheme: "99X", meaning: "cranio-caudal")) }
        XCTAssertEqual(selector.matches(other), false)
    }

    func testBodyPartExaminedStandsForTheRegionOfItsCode() {
        // PS3.16 Annex L: the defined terms of the spine, the knee, the abdomen and pelvis, and both codes of the chest.
        let cases: [(String, DICOMCode)] = [
            ("LSPINE", DICOMCode("122496007", scheme: "SCT", meaning: "Lumbar spine")),
            ("CSPINE", DICOMCode("122494005", scheme: "SCT", meaning: "Cervical spine")),
            ("TSPINE", DICOMCode("122495006", scheme: "SCT", meaning: "Thoracic spine")),
            ("KNEE", DICOMCode("72696002", scheme: "SCT", meaning: "Knee")),
            ("ABDOMENPELVIS", DICOMCode("818982008", scheme: "SCT", meaning: "Abdomen and Pelvis")),
            ("CHEST", DICOMCode("816094009", scheme: "SCT", meaning: "Thorax")),
            ("TMJ", DICOMCode("53620006", scheme: "SCT", meaning: "Temporomandibular joint")),
            ("MANDIBLE", DICOMCode("91609006", scheme: "SCT", meaning: "Bone of mandible")),
        ]
        for (part, region) in cases {
            let definition = HP.Definition(modality: "MR", anatomicRegion: region)
            XCTAssertEqual(definition.criteria(metBy: [image(["Modality": "MR", "BodyPartExamined": part])])?.count, 2, part)
        }
        XCTAssertNil(HP.Definition(modality: "MR", anatomicRegion: cases[0].1).criteria(metBy: [image(["Modality": "MR", "BodyPartExamined": "CSPINE"])]))
    }

    func testTimeBasedSelection() {
        typealias Selection = HP.TimeBasedImageSet.Selection
        let current = Selection.relativeTime(start: 0, end: 0, units: .days)
        XCTAssertTrue(current.selects(prior: nil, of: 2))
        XCTAssertFalse(current.selects(prior: 1, of: 2, age: 0))
        let lastYear = Selection.relativeTime(start: 6, end: 18, units: .months)
        XCTAssertTrue(lastYear.selects(prior: 1, of: 2, age: 365 * 86_400))
        XCTAssertFalse(lastYear.selects(prior: 2, of: 2, age: 3 * 365 * 86_400))
        XCTAssertFalse(lastYear.selects(prior: 1, of: 2, age: nil))
        XCTAssertTrue(Selection.abstractPrior(start: 1, end: 1).selects(prior: 1, of: 3))
        XCTAssertFalse(Selection.abstractPrior(start: 1, end: 1).selects(prior: 2, of: 3))
        XCTAssertTrue(Selection.abstractPrior(start: -1, end: -1).selects(prior: 3, of: 3))
        XCTAssertFalse(Selection.abstractPrior(start: 1, end: 1).selects(prior: nil, of: 3))
        XCTAssertTrue(Selection.abstractPriorCode(DICOMCode("X", scheme: "DCM", meaning: "Oldest prior")).selects(prior: 2, of: 2))
    }

    func testDisplaySetPaletteAndTiledBoxes() {
        // The palette by the reference to a standard one, else by the Content Label of the type.
        var set = HP.DisplaySet(number: 1, imageSetNumber: 1, imageBoxes: [], pseudoColorType: "hot_iron")
        XCTAssertEqual(set.wellKnownPalette, .hotIron)
        set.pseudoColorPalette = HP.InstanceReference(sopClassUID: "1.2.840.10008.5.1.4.1.1.39.1", sopInstanceUID: "1.2.840.10008.1.5.2")
        XCTAssertEqual(set.wellKnownPalette, .pet)
        set.pseudoColorPalette = HP.InstanceReference(sopClassUID: "1.2.840.10008.5.1.4.1.1.39.1", sopInstanceUID: "2.25.1")
        set.pseudoColorType = "SOMETHING_ELSE"
        XCTAssertNil(set.wellKnownPalette)
        XCTAssertNil(HP.DisplaySet(number: 1, imageSetNumber: 1, imageBoxes: []).wellKnownPalette)

        // A box of 3 columns and 2 rows, scrolled by row: the images fill the rows.
        var box = HP.ImageBox(number: 1, layoutType: "TILED", tileColumns: 3, tileRows: 2, scrollDirection: .vertical,
                              smallScrollType: .rowColumn, smallScrollAmount: 1, largeScrollType: .page, largeScrollAmount: 1)
        XCTAssertTrue(box.isTiled)
        XCTAssertTrue(box.tileGrid == (3, 2))
        XCTAssertTrue(box.tile(ofRank: 4)! == (1, 1))
        XCTAssertNil(box.tile(ofRank: 6))
        XCTAssertEqual(box.scrollStep(), 3)
        XCTAssertEqual(box.scrollStep(large: true), 6)
        XCTAssertEqual(box.scrollStep(mixedTiles: true), 1)
        // Scrolled by column: the images fill the columns.
        box.scrollDirection = .horizontal
        XCTAssertTrue(box.tile(ofRank: 4)! == (2, 0))
        XCTAssertEqual(box.scrollStep(), 2)
        box.smallScrollType = nil
        XCTAssertNil(box.scrollStep())
        // Another layout: one tile, one image a step.
        let stack = HP.ImageBox(number: 1)
        XCTAssertTrue(stack.tileGrid == (1, 1))
        XCTAssertEqual(stack.scrollStep(), 1)
    }
}
