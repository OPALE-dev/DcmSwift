//
//  Dataset.swift
//  DICOM Test
//
//  Created by Rafael Warnault, OPALE on 17/10/2017.
//  Copyright © 2017 OPALE, Rafaël Warnault. All rights reserved.
//

import Foundation

#if canImport(FoundationXML)
import FoundationXML
#endif

/**
 `DataSet` are a collection of ordered `DataElement` as defined by the part. 05, chap. 7 of the DICOM standard.
 
 `DataSet` can be read from files or data stream using the `DicomFile` and `DicomInputStream` classes.
 
 http://dicom.nema.org/medical/dicom/current/output/chtml/part05/chapter_7.html
 */
public class DataSet: DicomObject {
    public var transferSyntax:TransferSyntax!
    public var fileMetaInformationGroupLength       = 0
    /// Whether the File Meta Information was read in Implicit VR: PS3.10 7.1
    /// requires Explicit VR Little Endian, some old writers (GE) did not.
    public internal(set) var fileMetaInformationIsImplicitVR = false
    public var vrMethod:VRMethod                    = .Explicit
    public var byteOrder:ByteOrder                  = .LittleEndian
    public var forceExplicit:Bool                   = false
    public var hasPreamble:Bool                     = false
    /// The 128-byte preamble as read, kept when the file is written (e.g. a
    /// TIFF header in a dual-format file, PS3.10 7.1).
    public var preamble:Data?
    public var isCorrupted:Bool                     = false
    /// The runs of bytes the reader stepped over to resume reading after a
    /// Data Element it could not read, in the order of the file; empty
    /// unless ``DicomInputStream/resynchronizes`` was set and used.
    public internal(set) var skippedRanges:[DicomSkippedRange] = []
    public private(set) var characterSet:DICOMCharacterSet = .defaultRepertoire
    
    public var metaInformationHeaderElements:[DataElement]  = []
    public var datasetElements:[DataElement]                = []
    public var allElements:[DataElement]                    = []
    
    public var internalValidations:[ValidationResult]       = []
    
    
    public override init() {
        transferSyntax = TransferSyntax(TransferSyntax.explicitVRLittleEndian)
    }
            
    /**
     Dumps a description of the `DataSet` in a String
     */
    public override var description: String {
        var string = ""
        
        sortElements()
        
        
        if metaInformationHeaderElements.count > 0 {
            string += "# Dicom-Meta-Information-Header\n"
            string += "# Used TransferSyntax: \(VRMethod.Explicit)\n"
        }
        
        for e in metaInformationHeaderElements {
            string += e.description + "\n"
        }
        
        string += "\n"
        string += "# Dicom-Dataset\n"
        string += "# Used TransferSyntax: \(self.transferSyntax?.tsName ?? "Unknow")\n"
        for e in datasetElements {
            string += e.description + "\n"
        }
        
        return string
    }
    
    
    
    // MARK: - Public methods
    public override func toData(vrMethod inVrMethod:VRMethod? = .Explicit, byteOrder inByteOrder:ByteOrder? = .LittleEndian) -> Data {
        var newData     = Data()

        _ = recalculateFileMetaInformationGroupLength()
        
        // be sure element are sorted properly before write
        sortElements()

        // The File Meta Information first, whatever the tags of the data set
        // (a file may hold elements of the illegal groups 0000 or 0001).
        for element in metaInformationHeaderElements + datasetElements {
            var finalVR     = element.vrMethod
            var finalOrder  = element.byteOrder

            if inVrMethod != nil && finalVR != inVrMethod {
                finalVR = inVrMethod!
            }
            if inByteOrder != nil && finalOrder != inByteOrder {
                finalOrder = inByteOrder!
            }
            
            if element.group == "0002" {
                finalVR = .Explicit
                finalOrder = .LittleEndian
            }
            
            newData.append(write(dataElement: element, vrMethod:finalVR, byteOrder:finalOrder))
        }

        return newData
    }
    
    
    public override func toData(transferSyntax: TransferSyntax) -> Data {
        var newData     = Data()

        _ = recalculateFileMetaInformationGroupLength()
        
        // be sure element are sorted properly before write
        sortElements()

        // The File Meta Information first, whatever the tags of the data set
        // (a file may hold elements of the illegal groups 0000 or 0001).
        for element in metaInformationHeaderElements + datasetElements {
            var finalVR     = transferSyntax.vrMethod
            var finalOrder  = transferSyntax.byteOrder
            
            if element.group == "0002" {
                finalVR = .Explicit
                finalOrder = .LittleEndian
            }
            
            newData.append(write(dataElement: element, vrMethod:finalVR, byteOrder:finalOrder))
        }
        
        return newData
    }
    
    
    
    
    public func DIMSEData(transferSyntax: TransferSyntax) -> Data {
        var data = Data()
        
        let finalVR     = transferSyntax.vrMethod
        let finalOrder  = transferSyntax.byteOrder
        
        sortElements()
        
        for element in datasetElements {
            data.append(element.toData(vrMethod: finalVR, byteOrder: finalOrder))
        }
        
        return data
    }

    /// Loads every deferred file-backed Value Field. Streaming output can use
    /// the references directly in the future; the current serializer requires
    /// materialization and surfaces source-file failures before writing.
    public func materializeBulkData() throws {
        func materialize(_ element:DataElement) throws {
            if let sequence = element as? DataSequence {
                for item in sequence.items {
                    if item.bulkDataReference != nil { _ = try item.loadData() }
                    for child in item.elements { try materialize(child) }
                }
            } else if element.bulkDataReference != nil {
                _ = try element.loadData()
            }
        }
        for element in allElements { try materialize(element) }
    }

    
    /**
     Converts the `DataSet` into `XML`
     
     - Returns: an `XML` string of the dataset
     */
    public override func toXML(_ pretty: Bool? = true) -> String {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        
        xml += "<NativeDicomModel xml:space=\"preserve\">"
        
        for element in allElements {
            xml += element.toXML(pretty)
        }
        
        xml += "</NativeDicomModel>"
        
        if pretty == true {
            return Self.prettyPrintedXML(xml) ?? xml
        }
        
        return xml
    }
    
    /**
     Converts the `DataSet` to a hash representing a `JSON` array
     
     - Note: why return Any ? why not Hash ?
     
     - Returns: a hash containing the dataset
     */
    override public func toJSONArray() -> Any {
        var json:[String:[String:Any]] = [:]
        
        sortElements()
        
        for element in allElements {
            
            var val:Any = ""
            
            if element.isMultiple {
                val = element.values.map { $0.value == "" ? "null" : $0.value }
            }
            else {
                if  element.vr == .OB ||
                    element.vr == .OD ||
                    element.vr == .OF ||
                    element.vr == .OW ||
                    element.vr == .UN {
                    if (element.data != nil) {
                        val = element.data.base64EncodedString()
                        
                    } else {
                        val = ""
                    }
                }
                else {
                    val = "\(element.value)"
                }
            }
            
            json[element.tagCode().uppercased()] = [
                "vr": "\(element.vr)",
                "value": val
            ]
        }
        
        return json
    }
    
    
    /**
     Gets a value of DataElement identified by its tag `tag`
     
     - Parameter tag: the tag name of the data element to find
     - Returns: the value of the data element found
     */
    public func value(forTag tag:String ) -> Any? {
        for el in allElements {
            if el.name == tag {
                return el.value
            }
        }
        return nil
    }
    
    /**
     Gets a string value of a DataElement identified by its tag `tag`
     
     - Parameters:
        - tag: the name of the `DataElement` to find
        - trim: is the string value removed of blank characters (newlines and whitespaces) ?
     - Returns: the string value of the data element found, `nil` if not found
     */
    public func string(forTag tag:String, trim: Bool = true) -> String? {
        for el in allElements {
            if el.name == tag {
                if trim {
                    return (el.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    return el.value as? String
                }
            }
        }
        return nil
    }

    /// Decoded Values of a character-string Data Element.
    public func textValues(forTag tag:String) -> [String]? {
        element(forTagName: tag)?.textValues
    }

    /// Structured Values of a Person Name Data Element.
    public func personNames(forTag tag:String) -> [DICOMPersonName]? {
        element(forTagName: tag)?.personNames
    }
    
    
    public func integer32(forTag tag:String ) -> Int32? {
        for el in allElements {
            if el.name == tag {
                if let v = el.value as? Int32 {
                    return v
                }
                if let v = el.value as? UInt32 {
                    return Int32(exactly: v)
                }
            }
        }
        return nil
    }
    
    
    public func integer16(forTag tag:String ) -> Int16? {
        for el in allElements {
            if el.name == tag {
                if let v = el.value as? Int16 {
                    return v
                }
                if let v = el.value as? UInt16 {
                    return Int16(exactly: v)
                }
            }
        }
        return nil
    }

    public func unsignedInteger32(forTag tag: String) -> UInt32? {
        for element in allElements where element.name == tag {
            if let value = element.value as? UInt32 { return value }
            if let value = element.value as? Int32 { return UInt32(exactly: value) }
        }
        return nil
    }

    public func unsignedInteger16(forTag tag: String) -> UInt16? {
        for element in allElements where element.name == tag {
            if let value = element.value as? UInt16 { return value }
            if let value = element.value as? Int16 { return UInt16(exactly: value) }
        }
        return nil
    }
    
    
    public func date(forTag tag:String ) -> Date? {
        for el in allElements {
            if el.name == tag {
                if let date = el.value as? Date {
                    return date
                } else if let str = el.value as? String {
                    return Date(dicomDate: str)
                }
            }
        }
        return nil
    }
    
    
    public func datetime(forTag tag:String ) -> Date? {
        for el in allElements {
            if el.name == tag {
                if let str = el.value as? String {
                    return Date(dicomDateTime: str)
                }
            }
        }
        return nil
    }
    
    
    public func time(forTag tag:String ) -> Date? {
        for el in allElements {
            if el.name == tag {
                if let str = el.value as? String {
                    return Date(dicomTime: str)
                }
            }
        }
        return nil
    }
    
    
    
    
    public func set(value:Any, toElement element:DataElement) -> Bool {
        if isCorrupted {
            return false
        }
        
        let ret = element.setValue(value)
        if ret && element.name == "SpecificCharacterSet" {
            characterSet = DICOMCharacterSet(specificCharacterSet: value as? String)
        }
        
        recalculateOffsets()
        
        return ret
    }
    
    
    public func set(value:Any, forTagName name:String) -> DataElement? {
        if isCorrupted {
            return nil
        }
        
        // element already exists in dataset
        if let element = element(forTagName: name) {
            return set(value: value, toElement: element) ? element : nil
        }
                
        // element does not already exist in dataset
        if let element = DataElement(withTagName: name, dataset: self) {
            if element.setValue(value) {
                allElements.append(element)
                
                if (element.group == "0002") {
                    metaInformationHeaderElements.append(element)
                }
                else {
                    datasetElements.append(element)
                }
                
                sortElements()
                recalculateOffsets()
                if element.name == "SpecificCharacterSet" {
                    characterSet = DICOMCharacterSet(specificCharacterSet: value as? String)
                }
                
                return element
            }
        }
        
        return nil
    }

    /// Creates or updates a character-string Data Element from separate
    /// Values, applying its DICOM value delimiter and Specific Character Set.
    @discardableResult
    public func set(textValues values:[String], forTagName name:String) -> DataElement? {
        let element = element(forTagName: name) ?? DataElement(withTagName: name, dataset: self)
        guard let element, element.setTextValues(values) else { return nil }
        if !allElements.contains(where: { $0 === element }) { add(element: element) }
        if element.name == "SpecificCharacterSet" {
            characterSet = DICOMCharacterSet(specificCharacterSet: values.joined(separator: "\\"))
        }
        sortElements()
        recalculateOffsets()
        return element
    }

    /// Creates or updates a PN Data Element from structured names.
    @discardableResult
    public func set(personNames names:[DICOMPersonName], forTagName name:String) -> DataElement? {
        let element = element(forTagName: name) ?? DataElement(withTagName: name, dataset: self)
        guard let element, element.setPersonNames(names) else { return nil }
        if !allElements.contains(where: { $0 === element }) { add(element: element) }
        sortElements()
        recalculateOffsets()
        return element
    }
    
    
    /**
     Check if the `DataSet` has a `DataElement`
     
     - Parameter name: name of the data element to find
     - Returns: a `Bool` indicating if the date element was found
     */
    public func hasElement(forTagName name:String) -> Bool {
        return element(forTagName: name) != nil
    }
    
    
    /**
     Gets a `DataElement` by its tag name, from the `DataSet`
     
     - Parameter name: name of the tag of the data element to be removed
     - Returns: the `DataElement` found, `nil` if not found
     */
    public func element(forTagName name:String) -> DataElement? {
        for el in allElements {
            if el.name == name {
                return el
            }
        }
        return nil
    }
    
    /**
     Get a sequence by its tag name
     
     - Parameter name: the tag name of the sequence to get
     - Returns: the sequence found, `nil` if not found
     */
    public func sequence(forTagName name:String) -> DataSequence? {
        for el in allElements {
            if el.name == name && el.vr == .SQ {
                return el as? DataSequence
            }
        }
        return nil
    }
    
    /**
     Removes a `DataElement` by its tag name, from the `DataSet`
     
     - Parameter name: name of the tag of the data element to be removed
     - Returns: the `DataElement` removed, nil if not found
     */
    public func remove(elementForTagName name:String) -> DataElement? {
        guard let el = self.element(forTagName: name) else {
            return nil
        }
        
        return remove(dataElement: el)
    }
    
    /**
     Remove a `DataElement` from the `DataSet`
     
     - Remark: why return the element we pass in the params ?
     
     - Parameter element: the data element to remove
     - Returns: the `DataElement` removed from the `DataSet`
     */
    public func remove(dataElement element:DataElement) -> DataElement {
        if let index = allElements.firstIndex(where: {$0 === element}) {
            allElements.remove(at: index)
        }
        if let index = metaInformationHeaderElements.firstIndex(where: {$0 === element}) {
            metaInformationHeaderElements.remove(at: index)
        }
        if let index = datasetElements.firstIndex(where: {$0 === element}) {
            datasetElements.remove(at: index)
        }
        return element
    }
    

    /**
     Append a `DataElement` to the `DataSet`
     
     - Parameter element: the data element to add
     */
    public func add(element:DataElement) {
        element.dataset = self
        if element.group != DicomConstants.metaInformationGroup {
            datasetElements.append(element)
        }
        else {
            metaInformationHeaderElements.append(element)
        }
        
        allElements.append(element)
        if element.name == "SpecificCharacterSet" {
            characterSet = DICOMCharacterSet(specificCharacterSet: element.data?.toString() ?? "")
        }
    }

    /// Reads the Specific Character Set again, after it was added or removed.
    func updateCharacterSet() {
        characterSet = DICOMCharacterSet(specificCharacterSet: element(forTagName: "SpecificCharacterSet")?.textValues?.joined(separator: "\\"))
    }

    /// Updates (0002,0000) from the encoded size of the remaining File Meta
    /// Information elements. Group 0002 is always Explicit VR Little Endian.
    @discardableResult
    public func recalculateFileMetaInformationGroupLength() -> UInt32? {
        guard !metaInformationHeaderElements.isEmpty else { return nil }

        let byteCount = metaInformationHeaderElements
            .filter { $0.name != "FileMetaInformationGroupLength" }
            .reduce(0) {
                $0 + $1.toData(vrMethod: .Explicit, byteOrder: .LittleEndian).count
            }
        guard let length = UInt32(exactly: byteCount) else { return nil }

        if let element = element(forTagName: "FileMetaInformationGroupLength") {
            element.vr = .UL
            element.vrMethod = .Explicit
            element.byteOrder = .LittleEndian
            _ = element.setValue(length)
        } else {
            _ = set(value: length, forTagName: "FileMetaInformationGroupLength")
        }
        fileMetaInformationGroupLength = Int(length)
        return length
    }

    /// Validates the PS3.10 File Meta Information layer independently from
    /// IOD/module validation. A parsed Data Set is not necessarily an IOD-valid
    /// SOP Instance.
    public func validateFileMetaInformation() -> [ValidationResult] {
        guard hasPreamble || !metaInformationHeaderElements.isEmpty else { return [] }

        var results: [ValidationResult] = []
        let required = [
            "FileMetaInformationGroupLength",
            "FileMetaInformationVersion",
            "MediaStorageSOPClassUID",
            "MediaStorageSOPInstanceUID",
            "TransferSyntaxUID",
            "ImplementationClassUID"
        ]
        for keyword in required where element(forTagName: keyword) == nil {
            results.append(ValidationResult(
                self,
                diagnostic: DICOMDiagnostic(.missingMetaElement, keyword),
                severity: .Error
            ))
        }

        let pairs = [
            (meta: "MediaStorageSOPClassUID", dataset: "SOPClassUID"),
            (meta: "MediaStorageSOPInstanceUID", dataset: "SOPInstanceUID")
        ]
        for pair in pairs {
            guard let metaValue = string(forTag: pair.meta),
                  let datasetValue = string(forTag: pair.dataset) else { continue }
            if metaValue != datasetValue {
                results.append(ValidationResult(
                    self,
                    diagnostic: DICOMDiagnostic(.metaMismatch, pair.meta, pair.dataset),
                    severity: .Error
                ))
            }
        }

        if let declared = string(forTag: "TransferSyntaxUID"),
           let actual = transferSyntax?.tsUID,
           declared != actual {
            results.append(ValidationResult(
                self,
                diagnostic: DICOMDiagnostic(.transferSyntaxMismatch),
                severity: .Error
            ))
        }

        return results
    }
    
    
    public func write(
        atPath path:String,
        vrMethod inVrMethod:VRMethod? = nil,
        byteOrder inByteOrder:ByteOrder? = nil
    ) -> Bool {
        var finalVR     = vrMethod
        var finalOrder  = byteOrder
        
        if let inVR = inVrMethod {
            finalVR = inVR
        }
        if let inOrder = inByteOrder {
            finalOrder = inOrder
        }
        
        let data = toData(vrMethod: finalVR, byteOrder: finalOrder)
        
        // overwrite file
        if FileManager.default.fileExists(atPath: path) {
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                Swift.print("Error : Cannot overwrite file at path : \(path)")
                return false
            }
        }
        
        // write file to FS
        return FileManager.default.createFile(atPath: path, contents: data, attributes: nil)
    }

    // MARK: - XML formatting

    /// Pretty-prints XML while keeping DataSet portable across Swift platforms.
    /// FoundationXML is available on Linux Swift toolchains; the lightweight
    /// fallback keeps XML generation working even if XMLDocument is unavailable.
    private static func prettyPrintedXML(_ xml: String) -> String? {
#if canImport(FoundationXML)
        if let document = try? XMLDocument(xmlString: xml) {
            let data = document.xmlData(options: .nodePrettyPrint)
            if let prettified = String(data: data, encoding: .utf8) {
                return prettified
            }
        }
#endif

        return prettyPrintedXMLFallback(xml)
    }

    /// Minimal formatter for XML generated by DcmSwift itself.
    /// This is intentionally not a general-purpose XML parser.
    private static func prettyPrintedXMLFallback(_ xml: String) -> String? {
        let normalized = xml.replacingOccurrences(of: "><", with: ">\n<")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: true)

        guard !lines.isEmpty else {
            return nil
        }

        var result: [String] = []
        var indentation = 0

        for rawLine in lines {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)

            if line.hasPrefix("</") {
                indentation = max(0, indentation - 1)
            }

            result.append(String(repeating: "    ", count: indentation) + line)

            let isOpeningTag = line.hasPrefix("<")
                && !line.hasPrefix("</")
                && !line.hasPrefix("<?")
                && !line.hasPrefix("<!")
                && !line.hasSuffix("/>")
                && !line.contains("</")

            if isOpeningTag {
                indentation += 1
            }
        }

        return result.joined(separator: "\n")
    }
    
}

// MARK: - Private DataSet methods
extension DataSet {
    private func recalculateOffsets() {
//        if let f = allElements.first {
//            var offset = f.startOffset
//
//            for e in allElements {
//                e.startOffset = offset
//                e.dataOffset = offset + 4
//
//                if e.vr == .OB {
//                    e.endOffset = offset + 10 + e.length
//                } else {
//                    e.endOffset = offset + 8 + e.length
//                }
//
//                offset = e.endOffset
//            }
//        }
    }
    
    
    
    /**
     Sort all DataElements inside the `DataSet` by tag
     */
    public func sortElements() {
        allElements = allElements.sorted(by: { (a, b) -> Bool in
            if a.group != b.group {
                return a.group < b.group
            }
            return a.element < b.element
        })
        
        metaInformationHeaderElements = metaInformationHeaderElements.sorted(by: { (a, b) -> Bool in
            if a.group != b.group {
                return a.group < b.group
            }
            return a.element < b.element
        })
        
        datasetElements = datasetElements.sorted(by: { (a, b) -> Bool in
            if a.group != b.group {
                return a.group < b.group
            }
            return a.element < b.element
        })
    }
    
    
    
    
    
    
    
    // MARK : -
    private func write(dataElement element:DataElement, vrMethod:VRMethod = .Explicit, byteOrder:ByteOrder = .LittleEndian) -> Data {
        var data = Data()
        
        // write tag code
        data.append(element.toData(vrMethod: vrMethod, byteOrder: byteOrder))
        
        return data
    }
}
