//
//  DcmSwiftPresentationStateTests.swift
//  DcmSwiftTests
//
//  Grayscale Softcopy Presentation States (PS3.3 A.33.1): a synthetic state
//  with every part, a deviant one, and one made by DCMTK (dcmpsmk 3.7.0)
//  from the synthetic CT of the corpus.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftPresentationStateTests: XCTestCase {
    private let image = "2.25.655178111145169422700362812127741999"

    private func state(_ name: String) throws -> DICOMPresentationState {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "dcm"))
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        return try XCTUnwrap(DICOMPresentationState(dataSet: XCTUnwrap(file.dataset)))
    }

    func testEveryPartOfAStateIsRead() throws {
        let state = try state("presentation-state")
        XCTAssertEqual(state.issues, [])
        XCTAssertEqual(state.label, "SYNTHETIC")
        XCTAssertEqual(state.created, "20260101 120000")
        XCTAssertEqual(state.creator, "SYNTHETIC^AUTHOR")
        XCTAssertTrue(state.applies(to: image))
        XCTAssertFalse(state.applies(to: "2.25.1"))
        XCTAssertEqual(state.layers.map(\.name), ["MARKS", "FRAME"])
        XCTAssertEqual(state.layers.first?.grayscale, 65535)

        // In the order of the layers: FRAME (1) under MARKS (2).
        let annotations = state.annotations(for: image)
        XCTAssertEqual(annotations.map(\.layer), ["FRAME", "MARKS"])
        let circle = try XCTUnwrap(annotations[0].graphics.first)
        XCTAssertEqual(circle.kind, .circle)
        XCTAssertEqual(circle.units, .display)
        XCTAssertEqual(circle.points, [.init(x: 0.5, y: 0.5), .init(x: 0.5, y: 0.75)])
        XCTAssertEqual(annotations[1].graphics.map(\.kind), [.polyline, .ellipse])
        XCTAssertEqual(annotations[1].graphics[0].points.count, 4)
        let text = try XCTUnwrap(annotations[1].texts.first)
        XCTAssertEqual(text.text, "Lesion")
        XCTAssertEqual(text.topLeft, .init(x: 34, y: 12))
        XCTAssertEqual(text.bottomRight, .init(x: 58, y: 20))
        XCTAssertEqual(text.anchor, .init(x: 30, y: 30))
        XCTAssertTrue(text.anchorIsVisible)

        let shutter = try XCTUnwrap(state.shutter)
        XCTAssertEqual(shutter.circle, .init(centerRow: 32, centerColumn: 32, radius: 28))
        XCTAssertEqual(shutter.presentationValue, 0)
        // The center is shown, the corners are masked, the edge of the circle is shown.
        XCTAssertFalse(shutter.masks(row: 31, column: 31))
        XCTAssertTrue(shutter.masks(row: 0, column: 0))
        XCTAssertTrue(shutter.masks(row: 63, column: 63))
        XCTAssertFalse(shutter.masks(row: 31, column: 59))
        XCTAssertTrue(shutter.masks(row: 31, column: 60))

        let area = try XCTUnwrap(state.area(for: image))
        XCTAssertEqual([area.left, area.top, area.right, area.bottom], [9, 9, 56, 56])
        XCTAssertEqual(area.sizeMode, "SCALE TO FIT")
        XCTAssertEqual(state.rotation, 90)
        XCTAssertFalse(state.isFlipped)
        let window = try XCTUnwrap(state.window(for: image))
        XCTAssertEqual(window.center, 50)
        XCTAssertEqual(window.width, 350)
        XCTAssertEqual(window.explanation, "Soft tissue")
        XCTAssertEqual(state.rescale?.intercept, -1024)
        XCTAssertEqual(state.presentationShape, "IDENTITY")
    }

    func testADeviantStateIsReadAsFarAsItGoes() throws {
        let state = try state("presentation-state-deviant")
        XCTAssertEqual(state.issues, [
            .imageNotReferenced(part: "GraphicAnnotationSequence", sopInstanceUID: "2.25.999"),
            .layerNotDefined("NOWHERE"),
            .graphicUnreadable(type: "POLYLINE", points: 1),
            .textWithoutPlace("Lost"),
            .shutterIncomplete("RECTANGULAR"),
            .rotation(45),
            .noPresentationLUT,
        ])
        // The annotation of the other image is not drawn on this one; the one for every image is.
        let annotations = state.annotations(for: image)
        XCTAssertEqual(annotations.count, 1)
        XCTAssertEqual(annotations[0].graphics.first?.points.last, .init(x: 90, y: 90))
        XCTAssertEqual(state.rotation, 0)
        XCTAssertTrue(state.isFlipped)
        XCTAssertNil(state.shutter?.rectangle)
    }

    func testAStateOfDCMTKIsRead() throws {
        let state = try state("presentation-state-dcmtk")
        XCTAssertEqual(state.issues, [])
        XCTAssertTrue(state.applies(to: image))
        let area = try XCTUnwrap(state.area(for: image))
        XCTAssertEqual([area.left, area.top, area.right, area.bottom], [1, 1, 64, 64])
        XCTAssertEqual(state.window(for: image)?.center, 40)
        XCTAssertEqual(state.window(for: image)?.width, 400)
        XCTAssertEqual(state.presentationShape, "IDENTITY")
        XCTAssertNil(state.rotation)
        XCTAssertNil(state.shutter)
    }

    func testAnImageIsNotAState() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "grayscale-rescale-window", withExtension: "dcm"))
        let file = try XCTUnwrap(DicomFile(forPath: url.path))
        XCTAssertNil(DICOMPresentationState(dataSet: try XCTUnwrap(file.dataset)))
    }

    func testAPolygonalAndARectangularShutter() {
        let rectangle = DICOMPresentationState.Shutter(rectangle: .init(left: 3, right: 6, upper: 2, lower: 4), circle: nil,
                                                       polygon: [], bitmapGroup: nil, presentationValue: nil)
        XCTAssertFalse(rectangle.masks(row: 1, column: 2))
        XCTAssertFalse(rectangle.masks(row: 3, column: 5))
        XCTAssertTrue(rectangle.masks(row: 0, column: 2))
        XCTAssertTrue(rectangle.masks(row: 1, column: 6))
        let triangle = DICOMPresentationState.Shutter(rectangle: nil, circle: nil,
                                                      polygon: [(1, 1), (1, 9), (9, 1)], bitmapGroup: nil, presentationValue: nil)
        XCTAssertFalse(triangle.masks(row: 1, column: 1))
        XCTAssertTrue(triangle.masks(row: 7, column: 7))
    }
}
