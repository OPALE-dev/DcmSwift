//
//  DicomFile.swift
//  DICOM Test
//
//  Created by Rafael Warnault, OPALE on 17/10/2017.
//  Copyright © 2017 OPALE, Rafaël Warnault. All rights reserved.
//

import Foundation

/**
 Class representing a DICOM file and all associated methods.
 With this class you can load a DICOM file from a given path to access its dataset of attributes.
 You can also write the dataset back to a file, process some validation, and get access to image or PDF data.
 
 Example:
 
        let dicomFile = DicomFile(forPath: filepath)
 
        print(dicomFile.dataset)
 
 */
public class DicomFile {
    // MARK: - Attributes
    /// The path of the loaded DICOM file
    public var filepath:String!
    /// The parsed dataset containing all the DICOM attributes
    public var dataset:DataSet!
    /// Define if the file has a standard DICOM prefix header. If yes, parsing witll start at 132 bytes offset, else at 0.
    public var hasPreamble:Bool = true
    /// A flag that informs if the file is a DICOM encapsulated PDF
    public var isEncapsulatedPDF = false
    
    
    // MARK: - Public methods
    /**
    Load a DICOM file
     
    - Parameter filepath: the path of the DICOM file to load
    */
    public init?(forPath filepath: String) {
        if !FileManager.default.fileExists(atPath: filepath) {
            Logger.error("No such file at \(filepath)")
            return nil
        }
        
        self.filepath = filepath
        
        if !self.read() { return nil }
    }
    
    
    /// Why reading stopped before the end of the file, for a file read with
    /// ``init(tolerantlyReadingPath:transferSyntax:bulkDataLoadingPolicy:resynchronizing:)``; nil when the whole file was read.
    public private(set) var readFailure: DicomReadFailure?

    /// The runs of bytes stepped over to resume reading after a Data Element
    /// that could not be read, for a file read with `resynchronizing` set;
    /// see ``DicomInputStream/resynchronizes``.
    public var skippedRanges: [DicomSkippedRange] { dataset?.skippedRanges ?? [] }

    /// Whether every byte of the file was read into its data set: reading
    /// neither stopped early nor stepped over any byte.
    public var isReadCompletely: Bool { readFailure == nil && skippedRanges.isEmpty }

    /**
     Loads a DICOM file as far as it can be read.

     A file that ``init(forPath:)`` rejects is kept with the elements read
     before the failure, which ``readFailure`` describes; its data set is
     marked corrupted. See
     ``DicomInputStream/readPartialDataset(headerOnly:withoutPixelData:enforceVR:)``.

     - Parameters:
        - filepath: the path of the DICOM file to load
        - transferSyntax: the Transfer Syntax to read the data set with, in
          place of the declared one, for a file whose declaration is wrong;
          the File Meta Information is kept as written. See
          ``DicomInputStream/imposedTransferSyntax``.
        - bulkDataLoadingPolicy: whether large binary Values (Pixel Data,
          its Fragments, OB or OW Values) are read now, or kept as their
          offset and length and read from the file when first used.
        - resynchronizing: whether reading resumes at the next plausible
          Data Element after one that cannot be read; the bytes stepped
          over are in ``skippedRanges``, and ``readFailure`` is nil unless
          reading stopped for good. See ``DicomInputStream/resynchronizes``.
     - Throws: ``DicomReadFailure`` when the file does not exist or when no
       data element could be read from it.
     */
    public init(
        tolerantlyReadingPath filepath: String,
        transferSyntax: TransferSyntax? = nil,
        bulkDataLoadingPolicy: DICOMBulkDataLoadingPolicy = .eager,
        resynchronizing: Bool = false
    ) throws {
        guard FileManager.default.fileExists(atPath: filepath) else {
            throw DicomReadFailure(offset: 0, tag: nil, diagnostic: DICOMDiagnostic(.noSuchFile))
        }
        self.filepath = filepath

        let inputStream = DicomInputStream(filePath: filepath)
        inputStream.imposedTransferSyntax = transferSyntax
        inputStream.bulkDataLoadingPolicy = bulkDataLoadingPolicy
        inputStream.resynchronizes = resynchronizing
        let (dataSet, failure) = inputStream.readPartialDataset()
        if let failure, dataSet.allElements.isEmpty {
            throw failure
        }
        self.hasPreamble = inputStream.hasPreamble
        self.dataset = dataSet
        self.readFailure = failure
        if let failure {
            Logger.warning("Partially read \(filepath): \(failure)")
        }
        if dataSet.string(forTag: "MIMETypeOfEncapsulatedDocument")?.trimmingCharacters(in: .whitespaces) == "application/pdf" {
            isEncapsulatedPDF = true
        }
    }


    public init?(withDataset dataset: DataSet, hasPreamble:Bool) {
        self.dataset = dataset
        self.hasPreamble = hasPreamble
        dataset.hasPreamble = hasPreamble
    }
    
    /**
        Create a void dicomFile
     */
    internal init() { }
    
    /**
    Get the formatted size of the current file path
     
    - Returns: a formatted string of the size in bytes of the current file path
    */
    public func fileSizeWithUnit() -> String {
        return ByteCountFormatter.string(fromByteCount: Int64(self.fileSize()), countStyle: .file)
    }
    
    
    /**
    Get the size of the current file path
     
    - Returns: the size in bytes of the current file path
    */
    public func fileSize() -> UInt64 {
        return DicomFile.fileSize(path: self.filepath)
    }
    
    public class func fileSize(path:String) -> UInt64 {
        do {
            // attributesOfItem does not follow a symbolic link: the size would be
            // that of the link (its path), and the reading would stop there.
            let resolved = (path as NSString).resolvingSymlinksInPath
            let attr = try FileManager.default.attributesOfItem(atPath: resolved)
            return attr[FileAttributeKey.size] as! UInt64
        } catch {
            Logger.error("Error: \(error)")
            return 0
        }
    }
    
    /**
    Get the filename of the current file path
     
    - Returns: the filename (with extension) of the current file path
    */
    public func fileName() -> String {
        return (self.filepath as NSString).lastPathComponent
    }
    
    /**
     Write the DICOM file at given path.
     
     - Parameter path: Path where to write the file
     - Parameter inVrMethod: the VR method used to write the file (explicit vs. implicit)
     - Parameter inByteOrder: the endianess used to write the file (big vs. little endian)
     
     - Returns: true if the file was successfully written
     */
    public func write(
        atPath path:String,
        vrMethod inVrMethod:VRMethod? = nil,
        byteOrder inByteOrder:ByteOrder? = nil
    ) -> Bool {
        let outputStream = DicomOutputStream(filePath: path)
                
        do {
            return try outputStream.write(
                dataset: dataset,
                vrMethod: inVrMethod ?? nil,
                byteOrder: inByteOrder ?? nil)
            
        } catch StreamError.cannotOpenStream(let message) {
            Logger.error("\(message): \(String(describing: path))")
        } catch StreamError.cannotWriteStream(let message) {
            Logger.error("\(message): \(String(describing: path))")
        } catch StreamError.datasetIsCorrupted(let message) {
            Logger.error("\(message): \(String(describing: path))")
        } catch {
            Logger.error("Unknow error while writing: \(String(describing: path))")
        }

        return false
        
    }
    
    /**
     Write the DICOM file at given path.
     
     - Parameter path: Path where to write the file
     - Parameter transferSyntax: The transfer syntax used to write the file (EXPERIMENTAL)
     
     - Returns: true if the file was successfully written
     */
    public func write(atPath path:String, transferSyntax:String) -> Bool {        
        if transferSyntax == TransferSyntax.explicitVRLittleEndian {
            return write(atPath: path, vrMethod: .Explicit, byteOrder: .LittleEndian)
        }
        else if transferSyntax == TransferSyntax.implicitVRLittleEndian {
            return write(atPath: path, vrMethod: .Implicit, byteOrder: .LittleEndian)
        }
        else if transferSyntax == TransferSyntax.explicitVRBigEndian {
            return write(atPath: path, vrMethod: .Explicit, byteOrder: .BigEndian)
        }

        return false
    }
    
    
    /**
    - Returns: true if the file was found corrupted while parsing.
    */
    public func isCorrupted() -> Bool {
        return self.dataset.isCorrupted
    }
    
    
    /**
    Validate the file against DICM embedded specification (DcmSpec)
     
     - Returns: A ValidationResult array containing errors and warning issued from the validation process
    */
    public func validate() -> [ValidationResult] {
        return DicomSpec.shared.validate(file: self)
    }
    
    
    /**
     Instance of DicomImage if available.
     */
    public var dicomImage: DicomImage? {
        get {
            return DicomImage(self.dataset)
        }
    }
    
    
    /**
     Instance of SRDocument if available.
     */
    public var structuredReportDocument: SRDocument? {
        get {
            return SRDocument(withDataset: dataset)
        }
    }
    
    
    /**
     Tries to take out a PDF encapsulated in a DICOM file
     
     Takes out the PDF data from the `DataElement`, which tag is (0042,0011) EncapsulatedDocument.
     
     - Returns: the data of the PDF, or nil if not found
     */
    public func pdfData() -> Data? {
        if self.isEncapsulatedPDF {
            if let e = self.dataset.element(forTagName: "EncapsulatedDocument") {
                if e.length > 0 && e.data != nil {
                    return e.data
                }
            }
        }
        return nil
    }

    
    // MARK: - Static methods
    
    /**
     A static helper to check if the given file is a DICOM file
     
     Obsolete: It first looks at `DICM` magic world, and if not found (for old ACR-NEMA type of files) it
     checks the first group,element pair (0008,0004) before accepting the file as DICOM or not
     
     - Returns: A boolean value that indicates if the file is readable by DcmSwift
     */
    public static func isDicomFile(_ filepath: String) -> Bool {
        let inputStream = DicomInputStream(filePath: filepath)
        
        do {
            _ = try inputStream.readDataset(withoutPixelData: true)
            
            return true
        } catch _ {
            return false
        }
    }

    // MARK: - Private methods
    internal func read() -> Bool {
        let inputStream = DicomInputStream(filePath: filepath)
        
        do {
            if let dataset = try inputStream.readDataset() {
                hasPreamble     = inputStream.hasPreamble
                self.dataset    = dataset
                
                if let s = self.dataset.string(forTag: "MIMETypeOfEncapsulatedDocument") {
                    if s.trimmingCharacters(in: .whitespaces) == "application/pdf " {
                        Logger.debug("  -> MIMETypeOfEncapsulatedDocument : application/pdf")
                        isEncapsulatedPDF = true
                    }
                }
                
                return true
            }
        } catch StreamError.cannotOpenStream(let message) {
            Logger.error("\(message): \(String(describing: filepath))")
        } catch StreamError.cannotReadStream(let message) {
            Logger.error("\(message): \(String(describing: filepath))")
        } catch StreamError.notDicomFile(let message) {
            Logger.error("\(message): \(String(describing: filepath))")
        } catch StreamError.datasetIsCorrupted(let message) {
            Logger.error("\(message): \(String(describing: filepath))")
        } catch {
            Logger.error("Unknow error while reading: \(String(describing: filepath))")
        }
                
        return false
    }
}
