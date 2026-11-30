//
//  main.swift
//  DcmIzer
//
//  Created by Rafael Warnault on 31/01/2022.
//
//  Converts an image to DICOM: a Secondary Capture Image, single-frame or
//  multi-frame, or a VL Photographic Image. A JPEG file DICOM holds as it is
//  is kept so; any other image ImageIO reads is decoded.
//

import ArgumentParser
import DcmSwift
import Foundation

struct DcmIzer: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "dcmizer",
        abstract: "Convert an image (JPEG, PNG, TIFF, …) to DICOM.")

    @Argument(help: "The image to convert")
    var input: String

    @Argument(help: "The DICOM file to write; a folder when the image makes several instances")
    var output: String

    @Flag(help: "Make a VL Photographic Image rather than a Secondary Capture Image")
    var photograph = false

    @Flag(help: "One instance per page of a multi-page file, rather than one multi-frame instance")
    var pagesApart = false

    @Option(help: "A DICOM file of the same patient and study, whose attributes are copied")
    var context: String?

    mutating func run() throws {
        #if canImport(ImageIO) && canImport(CoreGraphics)
        var contextDataSet: DataSet?
        if let context {
            guard let file = DicomFile(forPath: context), let dataSet = file.dataset else {
                throw ValidationError("cannot read \(context) as DICOM")
            }
            contextDataSet = dataSet
        }
        let images = try DICOMDicomizedImage.images(
            contentsOf: URL(fileURLWithPath: input), kind: photograph ? .photograph : .secondaryCapture,
            pagesAsFrames: !pagesApart)
        let target = URL(fileURLWithPath: output)
        if images.count > 1 {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        }
        // The instances of one image share a series.
        var seriesUID: String?
        for (index, image) in images.enumerated() {
            let dataSet = try image.dataSet(context: contextDataSet, seriesInstanceUID: seriesUID,
                                            instanceNumber: index + 1)
            seriesUID = dataSet.string(forTag: "SeriesInstanceUID")
            let syntax = dataSet.transferSyntax?.tsUID ?? TransferSyntax.explicitVRLittleEndian
            let file = images.count > 1 ? target.appendingPathComponent(String(format: "%04d.dcm", index + 1)) : target
            try dataSet.writePart10(to: file, transferSyntaxUID: syntax)
            print("\(file.path): \(dataSet.string(forTag: "SOPClassUID") ?? "?"), \(syntax)")
        }
        #else
        throw ValidationError("image decoding needs ImageIO, on Apple platforms")
        #endif
    }
}

DcmIzer.main()
