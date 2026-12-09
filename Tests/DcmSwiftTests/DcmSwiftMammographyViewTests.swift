import XCTest
@testable import DcmSwift

/// The view of a mammogram (PS3.3 C.8.11.7; PS3.16 CID 4014, CID 4015) and the intent of a projection image (C.8.11.1.1.1).
final class DcmSwiftMammographyViewTests: XCTestCase {
    private func mammogram(sopClass: String = "1.2.840.10008.5.1.4.1.1.1.2", _ fill: (DICOMDataSetBuilder) -> Void) -> DataSet {
        let image = DICOMDataSetBuilder()
        image.set("SOPClassUID", sopClass)
        image.set("Modality", "MG")
        fill(image)
        return image.finish()
    }

    func testTheViewAndItsModifiersFromTheViewCodeSequence() throws {
        let dataSet = mammogram { image in
            image.set("ImageLaterality", "L")
            image.sequence("ViewCodeSequence", items: [{ item in
                image.set("CodeValue", "399162004", in: item)
                image.set("CodingSchemeDesignator", "SCT", in: item)
                image.set("CodeMeaning", "cranio-caudal", in: item)
                image.sequence("ViewModifierCodeSequence", in: item, items: [
                    { modifier in
                        image.set("CodeValue", "399055006", in: modifier)
                        image.set("CodingSchemeDesignator", "SCT", in: modifier)
                        image.set("CodeMeaning", "Spot Compression", in: modifier)
                    },
                    { modifier in
                        image.set("CodeValue", "399163009", in: modifier)
                        image.set("CodingSchemeDesignator", "SCT", in: modifier)
                        image.set("CodeMeaning", "Magnification", in: modifier)
                    },
                ])
            }])
        }
        let view = try XCTUnwrap(DICOMMammographyView.of(dataSet))
        XCTAssertEqual(view.view, .craniocaudal)
        XCTAssertEqual(view.modifiers, [.spotCompression, .magnification])
        XCTAssertEqual(view.laterality, "L")
        XCTAssertEqual(view.source, .viewCode)
        XCTAssertEqual(view.deviations, [])
        XCTAssertEqual(view.label, "LCC SPOT MAG")
    }

    func testTheCodesOfTheContextGroupsAreThoseOfTheStandard() throws {
        // Every code is one of CID 4014 or CID 4015 of the bundled PS3.16.
        let views = try XCTUnwrap(DICOMTerminology.shared.contextGroup(4014)).codes
        let modifiers = try XCTUnwrap(DICOMTerminology.shared.contextGroup(4015)).codes
        for view in DICOMMammographyView.View.allCases {
            XCTAssertTrue(views.contains { $0.sameConcept(as: view.code) }, view.rawValue)
        }
        for modifier in DICOMMammographyView.Modifier.allCases {
            XCTAssertTrue(modifiers.contains { $0.sameConcept(as: modifier.code) }, modifier.rawValue)
        }
        XCTAssertEqual(views.count, DICOMMammographyView.View.allCases.count)
        XCTAssertEqual(modifiers.count, DICOMMammographyView.Modifier.allCases.count)
        // Older files: SNOMED RT, or a code read by its meaning, outside the group.
        XCTAssertEqual(DICOMMammographyView.view(of: DICOMCode("R-10226", scheme: "SRT", meaning: "medio-lateral oblique"))?.view, .mediolateralOblique)
        let byMeaning = try XCTUnwrap(DICOMMammographyView.view(of: DICOMCode("X1", scheme: "99LOCAL", meaning: "Cranio-Caudal Exaggerated Laterally")))
        XCTAssertEqual(byMeaning.view, .craniocaudalExaggeratedLaterally)
        XCTAssertFalse(byMeaning.isOfContextGroup)
        XCTAssertNil(DICOMMammographyView.view(of: DICOMCode("X2", scheme: "99LOCAL", meaning: "lateral")))
    }

    func testViewPositionStandsInForAMissingCodeAndDisagreementsAreReported() throws {
        // No View Code Sequence: the view from View Position, said so.
        let positionOnly = mammogram { image in
            image.set("ImageLaterality", "R")
            image.set("ViewPosition", "XCCL")
        }
        let fallback = try XCTUnwrap(DICOMMammographyView.of(positionOnly))
        XCTAssertEqual(fallback.view, .craniocaudalExaggeratedLaterally)
        XCTAssertEqual(fallback.source, .viewPosition)
        XCTAssertEqual(fallback.deviations, [.noViewCode])
        XCTAssertEqual(fallback.label, "RXCCL")

        // View Position says MLO, the code CC: the code wins, the disagreement is reported.
        let disagreeing = mammogram { image in
            image.set("ImageLaterality", "R")
            image.set("Laterality", "L")
            image.set("ViewPosition", "MLO")
            image.code("ViewCodeSequence", DICOMCode("399162004", scheme: "SCT", meaning: "cranio-caudal"))
        }
        let read = try XCTUnwrap(DICOMMammographyView.of(disagreeing))
        XCTAssertEqual(read.view, .craniocaudal)
        XCTAssertEqual(read.label, "RCC")
        XCTAssertEqual(read.deviations, [.viewPositionDisagrees(viewPosition: "MLO", viewCode: .craniocaudal),
                                         .lateralityDisagrees(image: "R", series: "L")])

        // No laterality at all.
        let sideless = mammogram { image in image.code("ViewCodeSequence", DICOMMammographyView.View.mediolateralOblique.code) }
        XCTAssertEqual(DICOMMammographyView.of(sideless)?.deviations, [.noLaterality])
        XCTAssertEqual(DICOMMammographyView.of(sideless)?.label, "MLO")

        // A chest radiograph is not a mammogram.
        let chest = DICOMDataSetBuilder()
        chest.set("Modality", "DX")
        chest.set("ViewPosition", "PA")
        XCTAssertNil(DICOMMammographyView.of(chest.finish()))
    }

    func testACodeValueItsMeaningAndViewPositionContradict() throws {
        // One SNOMED RT code for every view (R-1024A, XCCL), its meaning and View Position saying the view: the
        // view they agree on is read, the value reported.
        let xccl = "cranio-caudal exaggerated laterally"
        func singleCode(meaning: String, position: String) -> DataSet {
            mammogram { image in
                image.set("ImageLaterality", "R")
                image.set("ViewPosition", position)
                image.code("ViewCodeSequence", DICOMCode("R-1024A", scheme: "SRT", meaning: meaning))
            }
        }
        let byMeaning = try XCTUnwrap(DICOMMammographyView.of(singleCode(meaning: "cranio-caudal", position: "CC")))
        XCTAssertEqual(byMeaning.view, .craniocaudal)
        XCTAssertEqual(byMeaning.source, .viewCodeMeaning)
        XCTAssertEqual(byMeaning.label, "RCC")
        XCTAssertEqual(byMeaning.deviations, [.viewCodeValueDisagreesWithMeaning(
            code: DICOMCode("R-1024A", scheme: "SRT", meaning: "cranio-caudal"), byValue: .craniocaudalExaggeratedLaterally, byMeaning: .craniocaudal)])
        XCTAssertEqual(DICOMMammographyView.of(singleCode(meaning: "medio-lateral oblique", position: "MLO"))?.view, .mediolateralOblique)
        // The code that names its view: read by its value, nothing reported.
        let agreeing = try XCTUnwrap(DICOMMammographyView.of(singleCode(meaning: xccl, position: "XCCL")))
        XCTAssertEqual(agreeing.view, .craniocaudalExaggeratedLaterally)
        XCTAssertEqual(agreeing.source, .viewCode)
        XCTAssertEqual(agreeing.deviations, [])
        // The meaning alone, or View Position alone, against the value: the value wins.
        let meaningOnly = try XCTUnwrap(DICOMMammographyView.of(singleCode(meaning: "cranio-caudal", position: "MLO")))
        XCTAssertEqual(meaningOnly.view, .craniocaudalExaggeratedLaterally)
        XCTAssertEqual(meaningOnly.source, .viewCode)
        XCTAssertEqual(meaningOnly.deviations, [.viewPositionDisagrees(viewPosition: "MLO", viewCode: .craniocaudalExaggeratedLaterally)])
        let positionAlone = try XCTUnwrap(DICOMMammographyView.of(singleCode(meaning: xccl, position: "CC")))
        XCTAssertEqual(positionAlone.view, .craniocaudalExaggeratedLaterally)
        XCTAssertEqual(positionAlone.deviations, [.viewPositionDisagrees(viewPosition: "CC", viewCode: .craniocaudalExaggeratedLaterally)])
    }

    func testThePresentationIntentOfAProjectionImage() {
        let processing = mammogram(sopClass: "1.2.840.10008.5.1.4.1.1.1.2.1") { image in
            image.set("PresentationIntentType", "FOR PROCESSING")
        }
        XCTAssertEqual(DICOMPresentationIntent.of(processing), .forProcessing)
        XCTAssertNil(DICOMPresentationIntent.disagreement(in: processing))
        // Without the attribute, the SOP class says it.
        XCTAssertEqual(DICOMPresentationIntent.of(mammogram { _ in }), .forPresentation)
        // Written against the SOP class: the attribute wins, the disagreement is reported.
        let mixed = mammogram { image in image.set("PresentationIntentType", "FOR PROCESSING") }
        XCTAssertEqual(DICOMPresentationIntent.of(mixed), .forProcessing)
        XCTAssertEqual(DICOMPresentationIntent.disagreement(in: mixed)?.sopClass, .forPresentation)
        XCTAssertEqual(DICOMPresentationIntent.ofSOPClass("1.2.840.10008.5.1.4.1.1.1.1.1"), .forProcessing)
        XCTAssertNil(DICOMPresentationIntent.ofSOPClass("1.2.840.10008.5.1.4.1.1.2"))
    }

    // MARK: - Multi-frame breast images (#344)

    /// A Breast Tomosynthesis Image of two frames: the view of each in a Functional Group of its own, a third
    /// frame without one taking the shared view, and Frame Laterality per frame.
    private func tomosynthesis(sharedView: Bool = true) -> DataSet {
        mammogram(sopClass: "1.2.840.10008.5.1.4.1.1.13.1.3") { image in
            image.set("ImageLaterality", "R")
            image.code("ViewCodeSequence", DICOMMammographyView.View.mediolateral.code)
            if sharedView {
                image.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
                    image.sequence("FrameAnatomySequence", in: shared, items: [{ anatomy in
                        image.set("FrameLaterality", "L", in: anatomy)
                        image.code("ViewCodeSequence", DICOMMammographyView.View.craniocaudal.code, in: anatomy)
                    }])
                }])
            }
            image.sequence("PerFrameFunctionalGroupsSequence", items: [
                { frame in
                    image.sequence("FrameAnatomySequence", in: frame, items: [{ anatomy in
                        image.set("FrameLaterality", "R", in: anatomy)
                        image.code("ViewCodeSequence", DICOMMammographyView.View.mediolateralOblique.code, in: anatomy)
                    }])
                },
                { frame in
                    image.sequence("FrameAnatomySequence", in: frame, items: [{ anatomy in
                        image.set("FrameLaterality", "L", in: anatomy)
                        image.code("ViewCodeSequence", DICOMMammographyView.View.craniocaudal.code, in: anatomy)
                    }])
                },
                { frame in image.sequence("FrameContentSequence", in: frame, items: [{ content in image.set("StackID", "1", in: content) }]) },
            ])
        }
    }

    func testTheViewOfAFrameFromItsFunctionalGroups() throws {
        let dataSet = tomosynthesis()
        let first = try XCTUnwrap(DICOMMammographyView.of(dataSet, frame: 0))
        XCTAssertEqual(first.label, "RMLO")
        XCTAssertEqual(first.viewCodeSource, .perFrame)
        XCTAssertEqual(first.deviations, [])
        XCTAssertEqual(DICOMMammographyView.of(dataSet, frame: 1)?.label, "LCC")
        // A frame without its own view: the shared Functional Groups.
        let third = try XCTUnwrap(DICOMMammographyView.of(dataSet, frame: 2))
        XCTAssertEqual(third.label, "LCC")
        XCTAssertEqual(third.viewCodeSource, .shared)
        // Without Functional Groups holding a view: the top level.
        let root = try XCTUnwrap(DICOMMammographyView.of(tomosynthesis(sharedView: false), frame: 2))
        XCTAssertEqual(root.view, .mediolateral)
        XCTAssertEqual(root.viewCodeSource, .dataSet)
        XCTAssertEqual(DICOMFunctionalGroups(dataSet: dataSet).macro(holding: "ViewCodeSequence", frame: 1)?.sequence, "FrameAnatomySequence")
        XCTAssertNil(DICOMFunctionalGroups(dataSet: dataSet).macro(holding: "PositionerPrimaryAngle", frame: 0))
    }

    func testViewPositionOfAFrameAndTheSNOMEDRTCodesOfOlderFiles() throws {
        // View Position in a Functional Group of the frame, else the shared ones, else the top level.
        let dataSet = mammogram(sopClass: "1.2.840.10008.5.1.4.1.1.13.1.3") { image in
            image.set("ImageLaterality", "R")
            image.set("ViewPosition", "ML")
            image.sequence("SharedFunctionalGroupsSequence", items: [{ shared in
                image.sequence("FrameAnatomySequence", in: shared, items: [{ anatomy in image.set("ViewPosition", "CC", in: anatomy) }])
            }])
            image.sequence("PerFrameFunctionalGroupsSequence", items: [
                { frame in image.sequence("FrameAnatomySequence", in: frame, items: [{ anatomy in image.set("ViewPosition", "MLO", in: anatomy) }]) },
                { frame in image.sequence("FrameContentSequence", in: frame, items: [{ content in image.set("StackID", "1", in: content) }]) },
            ])
        }
        XCTAssertEqual(DICOMViewPosition.of(dataSet, frame: 0)?.value, "MLO")
        XCTAssertEqual(DICOMViewPosition.of(dataSet, frame: 0)?.source, .perFrame)
        XCTAssertEqual(DICOMViewPosition.of(dataSet, frame: 1)?.source, .shared)
        let first = try XCTUnwrap(DICOMMammographyView.of(dataSet, frame: 0))
        XCTAssertEqual(first.label, "RMLO")
        XCTAssertEqual(first.source, .viewPosition)
        XCTAssertEqual(first.viewPositionSource, .perFrame)
        XCTAssertEqual(DICOMMammographyView.of(dataSet, frame: 1)?.label, "RCC")
        let root = mammogram { image in image.set("ViewPosition", "ml") }
        XCTAssertEqual(DICOMViewPosition.of(root)?.value, "ML")
        XCTAssertEqual(DICOMViewPosition.of(root)?.source, .dataSet)
        XCTAssertNil(DICOMViewPosition.of(mammogram { _ in }))

        // Every view and modifier has the SNOMED RT code of PS3.16 2017e, recognized by value, whatever its meaning.
        for view in DICOMMammographyView.View.allCases {
            let legacy = try XCTUnwrap(view.legacyCode, view.rawValue)
            let read = try XCTUnwrap(DICOMMammographyView.view(of: DICOMCode(legacy.value, scheme: "SRT", meaning: "")))
            XCTAssertEqual(read.view, view)
            XCTAssertTrue(read.isOfContextGroup)
        }
        for modifier in DICOMMammographyView.Modifier.allCases {
            let legacy = try XCTUnwrap(modifier.legacyCode, modifier.rawValue)
            let read = try XCTUnwrap(DICOMMammographyView.modifier(of: DICOMCode(legacy.value, scheme: "SRT", meaning: "?")))
            XCTAssertEqual(read.modifier, modifier)
            XCTAssertTrue(read.isOfContextGroup)
        }
        XCTAssertEqual(DICOMMammographyView.Modifier.anteriorCompression.legacyCode?.value, "P2-00161")
        XCTAssertEqual(DICOMMammographyView.View.specimen.legacyCode?.value, "G-8310")
        // A modifier of an older file by value: no deviation.
        let older = mammogram { image in
            image.set("ImageLaterality", "L")
            image.sequence("ViewCodeSequence", items: [{ item in
                image.set("CodeValue", "R-10242", in: item)
                image.set("CodingSchemeDesignator", "SRT", in: item)
                image.set("CodeMeaning", "cranio-caudal", in: item)
                image.sequence("ViewModifierCodeSequence", in: item, items: [{ modifier in
                    image.set("CodeValue", "R-102D7", in: modifier)
                    image.set("CodingSchemeDesignator", "SRT", in: modifier)
                    image.set("CodeMeaning", "Spot", in: modifier)
                }])
            }])
        }
        let read = try XCTUnwrap(DICOMMammographyView.of(older))
        XCTAssertEqual(read.label, "LCC SPOT")
        XCTAssertEqual(read.deviations, [])
        // The table and the context groups of the bundled PS3.16 agree on the SNOMED CT concepts.
        let terminology = DICOMTerminology.shared
        let known = Set((terminology.codes(in: 4014) + terminology.codes(in: 4015) + terminology.codes(in: 6014) + terminology.codes(in: 6016)
                         + terminology.codes(in: 244)).map(\.value))
        for (value, entry) in DICOMLegacySNOMED.table {
            XCTAssertTrue(known.contains(entry.sct), "\(value) → \(entry.sct)")
            XCTAssertEqual(DICOMLegacySNOMED.snomedRT(of: DICOMCode(entry.sct, scheme: "SCT", meaning: ""))?.value, value)
        }
        XCTAssertEqual(DICOMCode("F-01775", scheme: "SRT", meaning: "Calcification Cluster").replacingLegacySNOMED.value, "129769006")
        XCTAssertEqual(DICOMCode("F-01775", scheme: "99LOCAL", meaning: "").replacingLegacySNOMED.scheme, "99LOCAL")
    }

    func testTheAngleOfEachProjection() throws {
        // Breast Projection X-Ray: the angle of each frame in its Functional Groups.
        let projections = mammogram(sopClass: "1.2.840.10008.5.1.4.1.1.13.1.4") { image in
            image.set("PositionerPrimaryAngle", "0")
            image.sequence("PerFrameFunctionalGroupsSequence", items: [-7.5, 0, 7.5].map { angle in { frame in
                image.sequence("PositionerPositionSequence", in: frame, items: [{ positioner in
                    image.set("PositionerPrimaryAngle", "\(angle)", in: positioner)
                    image.set("PositionerSecondaryAngle", "2", in: positioner)
                }])
            } })
        }
        let angles = DICOMPositionerAngles.all(in: projections, frames: 3)
        XCTAssertEqual(angles.map { $0?.primary }, [-7.5, 0, 7.5])
        XCTAssertEqual(angles[0]?.secondary, 2)
        XCTAssertEqual(angles[2]?.source, .functionalGroup("PositionerPositionSequence", .perFrame))
        // A frame past the Functional Groups: the top level.
        XCTAssertEqual(DICOMPositionerAngles.of(projections, frame: 5), DICOMPositionerAngles(primary: 0, secondary: nil, source: .dataSet))

        // A cine at the top level: the increments added up to the frame.
        let cine = DICOMDataSetBuilder()
        cine.set("PositionerPrimaryAngle", "-10")
        cine.set("PositionerPrimaryAngleIncrement", ["0", "5", "5"])
        let read = DICOMPositionerAngles.all(in: cine.finish(), frames: 3)
        XCTAssertEqual(read.map { $0?.primary }, [-10, -5, 0])
        XCTAssertEqual(read[1]?.source, .increments)
        XCTAssertNil(DICOMPositionerAngles.of(DICOMDataSetBuilder().finish()))
    }

    /// SNOMED RT under the designators it had before SRT (PS3.16 8.1.1): the same view of CID 4014.
    func testTheViewOfASNOMEDRTCodeUnderItsOlderDesignators() {
        for scheme in ["SRT", "SNM3", "99SDM"] {
            let found = DICOMMammographyView.view(of: DICOMCode("R-10242", scheme: scheme, meaning: "cranio-caudal"))
            XCTAssertEqual(found?.view, .craniocaudal, scheme)
            XCTAssertEqual(found?.isOfContextGroup, true, scheme)
            XCTAssertEqual(DICOMLegacySNOMED.snomedCT(of: DICOMCode("R-10242", scheme: scheme, meaning: ""))?.value, "399162004", scheme)
        }
        XCTAssertFalse(DICOMCode("R-10242", scheme: "SCT", meaning: "").sameConcept(as: DICOMCode("R-10242", scheme: "SRT", meaning: "")))
    }
}
