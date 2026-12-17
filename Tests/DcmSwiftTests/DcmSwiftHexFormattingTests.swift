import Foundation
import XCTest
@testable import DcmSwift

/// The hexadecimal forms of `Data` (rw/dicomix#99): the same strings as the
/// former per-byte `String(format:)` concatenation, in linear time.
final class DcmSwiftHexFormattingTests: XCTestCase {
    /// The former implementation, kept here as the reference of the outputs.
    private func referenceHex(_ data: some Sequence<UInt8>) -> String {
        data.reduce("") { $0 + String(format: "%02x", $1) }
    }

    func testOutputsMatchTheFormerImplementation() {
        var samples: [Data] = [Data(), Data([0x00]), Data([0xff]), Data(0...255), Data([0x0a, 0xb0, 0x7f, 0x80])]
        var generator = SystemRandomNumberGenerator()
        for length in [1, 2, 3, 17, 255, 1_000] {
            samples.append(Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }))
        }
        // A slice whose indices do not start at zero.
        samples.append(Data(0...255).dropFirst(10))

        for data in samples {
            XCTAssertEqual(data.toHex(), referenceHex(data))
            XCTAssertEqual(data.toHexString(), "0x" + referenceHex(data))
            for limit in [-1, 0, 1, 2, 5, data.count, data.count + 3] {
                let expected = "0x" + referenceHex(limit >= 0 ? data.prefix(limit) : data[...])
                XCTAssertEqual(data.toHexString(withLimit: limit), expected, "limit \(limit), \(data.count) bytes")
            }
        }
    }

    func testOneMegabyteFormatsInUnderASecond() {
        let data = Data((0..<1_048_576).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let start = Date()
        let hex = data.toHex()
        let prefixed = data.toHexString()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(hex.utf8.count, 2_097_152)
        XCTAssertEqual(prefixed.utf8.count, 2_097_154)
        XCTAssertTrue(prefixed.hasPrefix("0x001f3e5d"))
        XCTAssertLessThan(elapsed, 1, "1 MiB formatted twice in \(elapsed) s")
    }
}
