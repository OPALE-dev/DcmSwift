//
//  DcmSwiftGrayscaleStandardDisplayTests.swift
//  DcmSwiftTests
//
//  The Grayscale Standard Display Function against values read in table B-1
//  of PS3.14 (2026e) and against equation 7-2, its inverse as the standard
//  gives it; the levels of a display against the P-Values they stand for.
//

import XCTest
@testable import DcmSwift

final class DcmSwiftGrayscaleStandardDisplayTests: XCTestCase {
    private typealias GSDF = DICOMGrayscaleStandardDisplay

    func testLuminanceMatchesTableB1OfPS314() {
        let table: [(Double, Double)] = [(1, 0.0500), (2, 0.0547), (100, 1.8508), (200, 8.2179), (400, 55.3643),
                                         (500, 119.1326), (700, 480.5052), (1000, 3439.2210), (1023, 3993.4040)]
        for (index, luminance) in table {
            XCTAssertEqual(GSDF.luminance(atIndex: index), luminance, accuracy: max(0.00005, luminance * 0.00003), "JND \(index)")
        }
    }

    func testIndexAgreesWithEquation72() {
        let constants = [71.498068, 94.593053, 41.912053, 9.8247004, 0.28175407, -1.1878455, -0.18014349, 0.14710899, -0.017046845]
        for luminance in [0.06, 0.5, 1, 10, 80, 250, 500, 1000, 3900] {
            let x = log10(luminance)
            let standard = constants.enumerated().reduce(0) { $0 + $1.element * pow(x, Double($1.offset)) }
            XCTAssertEqual(GSDF.index(atLuminance: luminance), standard, accuracy: 0.12, "\(luminance) cd/m²")
        }
    }

    func testIndexAndLuminanceAgreeBothWaysAndHoldTheirRange() {
        for index in stride(from: 1.0, through: 1023, by: 7) {
            XCTAssertEqual(GSDF.index(atLuminance: GSDF.luminance(atIndex: index)), index, accuracy: 1e-6)
        }
        XCTAssertEqual(GSDF.index(atLuminance: 0), 1)
        XCTAssertEqual(GSDF.index(atLuminance: 1e6), 1023)
        XCTAssertEqual(GSDF.luminance(atIndex: -4), GSDF.luminance(atIndex: 1))
    }

    func testLevelsShowEachPValueAtItsLuminance() throws {
        let response = (0..<256).map { pow(Double($0) / 255, 2.2) }
        let levels = try XCTUnwrap(GSDF.levels(minimum: 0.5, maximum: 400, response: response))
        XCTAssertEqual(levels.count, 256)
        XCTAssertEqual(levels.first, 0)
        XCTAssertEqual(levels.last, 255)
        XCTAssertTrue(zip(levels, levels.dropFirst()).allSatisfy { $0 <= $1 })
        let low = GSDF.index(atLuminance: 0.5), high = GSDF.index(atLuminance: 400)
        let shown = response.map { 0.5 + 399.5 * $0 }
        for value in 1..<255 {
            let wanted = GSDF.luminance(atIndex: low + (high - low) * Double(value) / 255)
            // No other level is nearer.
            let nearest = try XCTUnwrap(shown.map { abs($0 - wanted) }.min())
            XCTAssertEqual(abs(shown[Int(levels[value])] - wanted), nearest, accuracy: 1e-9, "P-Value \(value)")
        }
    }

    func testADisplayThatFollowsTheFunctionIsDrivenAsIs() throws {
        let low = GSDF.index(atLuminance: 1), high = GSDF.index(atLuminance: 300)
        let response = (0..<256).map { (GSDF.luminance(atIndex: low + (high - low) * Double($0) / 255) - 1) / 299 }
        XCTAssertEqual(GSDF.levels(minimum: 1, maximum: 300, response: response), (0..<256).map { UInt8($0) })
    }

    func testLevelsRefuseWhatIsNoDisplay() {
        let response = (0..<256).map { Double($0) / 255 }
        XCTAssertNil(GSDF.levels(minimum: 0, maximum: 300, response: response))
        XCTAssertNil(GSDF.levels(minimum: 300, maximum: 1, response: response))
        XCTAssertNil(GSDF.levels(minimum: 1, maximum: .infinity, response: response))
        XCTAssertNil(GSDF.levels(minimum: 1, maximum: 300, response: Array(response.dropLast())))
        XCTAssertNil(GSDF.levels(minimum: 1, maximum: 300, response: response.reversed()))
        XCTAssertNil(GSDF.levels(minimum: 1, maximum: 300, response: [Double](repeating: 0.5, count: 256)))
    }
}
