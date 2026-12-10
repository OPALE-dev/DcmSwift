//
//  DcmValidate.swift
//
//  Validates DICOM files against the IODs of PS3.3.
//

import Foundation
import DcmSwift
import ArgumentParser

@main
struct DcmValidate: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Validate DICOM files against the IODs of PS3.3 \(DICOMIODSpecification.shared.edition).",
        discussion: """
            Reports, for each file, the attributes its IOD requires that are missing or \
            empty and the values outside the Enumerated Values (errors), the values \
            outside the Defined Terms and the codes outside their Context Group \
            (warnings, or errors for a non-extensible Defined group), and the standard \
            attributes no module of the IOD holds (information), with the part of the \
            Standard that states the rule. Then checks the Pixel Data against the \
            attributes that describe it: its length, bits set outside Bits Stored, \
            Smallest and Largest Image Pixel Value, Pixel Padding Value, and the Overlay \
            Planes. Exits with 1 when a file has errors or cannot be read.
            """)

    @Argument(help: "DICOM files, or directories of DICOM files")
    var paths: [String]

    @Flag(name: .shortAndLong, help: "Also validate the files of subdirectories")
    var recursive: Bool = false

    @Flag(name: .shortAndLong, help: "Print only the files with findings")
    var quiet: Bool = false

    @Flag(name: .shortAndLong, help: "Print the number of findings of each kind and severity at the end")
    var summary: Bool = false

    @Flag(name: .long, help: "Verify lossless compression: decode each frame, encode it again, decode and compare")
    var lossless: Bool = false

    mutating func run() throws {
        let validator = DICOMIODValidator()
        var failed = false
        var counts: [String: Int] = [:], files = 0, unevaluated = 0
        for path in self.files() {
            guard let file = DicomFile(forPath: path), let dataSet = file.dataset else {
                print("\(path): cannot be read as DICOM")
                failed = true
                continue
            }
            let report = validator.validate(dataSet)
            files += 1
            unevaluated += report.unevaluatedConditions
            for finding in report.findings { counts["\(Self.name(finding.severity)) \(finding.kind.rawValue)", default: 0] += 1 }
            if !report.isValid { failed = true }
            // The Pixel Data against its own attributes (PS3.5 8.1.1, PS3.3 C.7.6.3, C.9.2).
            var pixels = DICOMPixelDataCheck.checks(of: dataSet) ?? []
            if lossless { pixels += DICOMPixelDataCheck.losslessRoundTrip(of: dataSet) ?? [] }
            for check in pixels { counts["\(check.severity.rawValue) pixel data", default: 0] += 1 }
            if pixels.contains(where: { $0.severity == .error }) { failed = true }
            defer { for check in pixels { print("  \(check.severity.rawValue): pixel data \(check.tag): \(check.message) [\(check.reference)]") } }
            if report.findings.isEmpty {
                if !quiet || !pixels.isEmpty { print("\(path): valid \(report.iod ?? "")\(pixels.isEmpty ? "" : ", \(pixels.count) on the Pixel Data")") }
                continue
            }
            if report.isValid {
                let tally = [DICOMIODFinding.Severity.warning, .information]
                    .map { "\(report.findings(of: $0).count) \(Self.name($0))" }.joined(separator: ", ")
                print("\(path): valid \(report.iod ?? ""), \(tally)")
            } else {
                let tally = [DICOMIODFinding.Severity.error, .warning, .information]
                    .map { "\(report.findings(of: $0).count) \(Self.name($0))" }.joined(separator: ", ")
                print("\(path): \(tally) against \(report.iod ?? "an unknown IOD")")
            }
            for finding in report.findings { print("  \(Self.name(finding.severity)): \(finding)") }
        }
        if summary {
            print("\(files) file(s); conditions in prose not evaluated for \(unevaluated) absent attribute(s)")
            for (key, count) in counts.sorted(by: { $0.key < $1.key }) { print("  \(key): \(count)") }
        }
        if failed { throw ExitCode.failure }
    }

    private static func name(_ severity: DICOMIODFinding.Severity) -> String {
        switch severity {
        case .error: "error"
        case .warning: "warning"
        case .information: "information"
        }
    }

    private func files() -> [String] {
        var result: [String] = []
        let manager = FileManager.default
        for path in paths {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                result.append(path)
                continue
            }
            let base = URL(fileURLWithPath: path)
            if recursive {
                let enumerator = manager.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: [.skipsHiddenFiles])
                while let url = enumerator?.nextObject() as? URL {
                    if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                        result.append(url.path)
                    }
                }
            } else {
                for name in (try? manager.contentsOfDirectory(atPath: path)) ?? [] where !name.hasPrefix(".") {
                    var isSubdirectory: ObjCBool = false
                    let child = base.appendingPathComponent(name).path
                    if manager.fileExists(atPath: child, isDirectory: &isSubdirectory), !isSubdirectory.boolValue {
                        result.append(child)
                    }
                }
            }
        }
        return result.sorted()
    }
}
