# Files and Data Sets

Read, inspect, modify, and write DICOM Part 10 files and their data sets.

## Read and write a file

`DicomFile` reads a Part 10 file into a `DataSet`:

```swift
import DcmSwift

guard let file = DicomFile(forPath: "/path/to/image.dcm") else { return }

let patientName = file.dataset.string(forTag: "PatientName")
_ = file.dataset.set(value: "John^Doe", forTagName: "PatientName")

_ = file.write(atPath: "/path/to/copy.dcm")
```

`write(atPath:vrMethod:byteOrder:)` keeps the data set encoding unless a VR
method or byte order is given; `write(atPath:transferSyntax:)` writes another
Transfer Syntax. File Meta Information is always written as Explicit VR Little
Endian, and its group length is recalculated during serialization.

## Read a data set from a stream

`DicomInputStream` reads a data set from a path, a `URL`, or `Data`:

```swift
let stream = DicomInputStream(filePath: path)

do {
    if let dataset = try stream.readDataset() {
        print(dataset)
    }
} catch {
    print(error)
}
```

`readDataset(headerOnly:withoutPixelData:enforceVR:)` can stop after the File
Meta Information or skip Pixel Data.

## Create a data set

```swift
let dataset = DataSet()

_ = dataset.set(value: "John^Doe", forTagName: "PatientName")
_ = dataset.set(value: "12345678", forTagName: "PatientID")

print(dataset.toData().toHex())
```

## Change the structure of a data set

Elements are added in ascending tag order (PS3.5 7.1), at the top level or in
a Sequence Item; Items are added, removed, and moved in their Sequence, whose
order is significant (PS3.5 7.5.1). Each change returns what puts it back, for
an undo.

```swift
let comments = try dataset.makeElement(tag: DataTag(withGroup: "0010", element: "4000"))
try dataset.insert(comments)
_ = dataset.set(value: "Synthetic", toElement: comments)

if let sequence = dataset.sequence(forTagName: "ReferencedSeriesSequence") {
    let item = try dataset.insertItem(into: sequence, at: 0)
    try dataset.insert(try dataset.makeElement(tag: DataTag(withGroup: "0020", element: "000E"), in: item), into: item)
    try dataset.moveItem(in: sequence, from: 0, to: sequence.items.count - 1)
}

let container = try dataset.removeElement(comments)   // the Item that held it, nil at the top level
try dataset.insert(comments, into: container)          // put back
```

A new UID for an instance derived from another is made with
`UID.derived()`: `2.25.` and a random UUID as a decimal integer (PS3.5 B.2).

`DataSetStructureError` refuses File Meta Information (group 0002), Group
Lengths, Items and delimiters as elements, a tag already present where it is
added, and a data set not fully read.

## Ownership and retained elements

A `DataSet` owns its elements; sequences own their items and items own their
children. The `DataElement.dataset` and `DataElement.parent` navigation links
are weak: keeping a leaf does not retain its entire tree or sibling Pixel Data.
Keep the root data set alive while navigating or editing a complete tree.
After its owners are released, a retained element's navigation links become
`nil`. Its own loaded bytes or deferred file reference remain usable, and its
decoded character repertoire or last text-encoding context remains available.
This ownership rule applies equally to constructed and decoded data sets,
including nested sequences. It changes no DICOM encoding or transfer syntax.

Structured Report trees follow the same ownership direction: `SRNode.nodes` owns the children, while `SRNode.parent` is a weak navigation link. Retaining a child does not retain its ancestors; keep the root alive while traversing upwards.

## Values

| Value kind | API |
| --- | --- |
| Character strings | `textValues` on the element, `textValues(forTag:)` on the data set |
| Person Names | `personNames` and `personNames(forTag:)`: structured `DICOMPersonName` values with alphabetic, ideographic, and phonetic component groups |
| Dates, times, and ages | `temporalValues`: `DICOMTemporalValue` for DA, TM, and DT, a `DICOMDateTime` with only the components written or an open range; `ageValues`: `DICOMAge` for AS. No time zone is implied: a DT offset from UTC is kept when written |
| Fixed-width numbers | Typed multi-valued encoding and decoding of signed and unsigned 16, 32, and 64-bit integers, and 32 and 64-bit floating-point values |
| Historical API | The flat `value` accessor remains available |

Dictionary VM expressions, including bounded ranges and `2-2n` or `3-3n`
multiples, are validated independently from IOD requirements. Validation also
reports odd-length Value Fields.

## Parsing safeguards

| Safeguard | Behavior |
| --- | --- |
| Lengths | Malformed lengths are bounds-checked |
| Limits | `DicomInputStream.limits` bounds value sizes, element counts, sequence depth, sequence items, and encapsulated Pixel Data fragments |
| Sequences | Defined and undefined-length Sequences validate Item tags, exact boundaries, and zero-length Item and Sequence delimiters |
| Explicit VR | Unknown VR codes and non-zero reserved bytes in long-form headers are rejected |
| Private elements | Private Creator elements are read as `LO` in implicit VR data sets; private block reservations are resolved separately in the top-level data set and in every Sequence Item |
| Unknown values | Unknown private values stay byte-preserving `UN` values unless their explicit VR is present on the wire |

## Bulk data

For file-backed input, `DicomInputStream.bulkDataLoadingPolicy` can defer
defined-length `OB`, `OD`, `OF`, `OL`, `OV`, `OW`, and `UN` Value Fields above a
configurable threshold.

- `bulkDataReference` gives the source URL, byte offset, and length of a
  deferred value.
- `loadData()` reports I/O errors; the historical `data` accessor loads the
  value on first use.
- `loadData(range:)` reads a bounded subrange without loading the whole value.

The same policy applies to encapsulated Pixel Data fragments: the Basic Offset
Table and each fragment keep their own file ranges.

## Dictionary

The runtime tag and UID registry is generated reproducibly from PS3.6 2026d. It
contains 5,303 data-element entries and 1,990 UID entries. Command Set fields
are generated from PS3.7 2026d Table E.1-1. A UID in the registry does not mean
that the corresponding feature is implemented; see <doc:Conformance>.

## Coded concepts

``DICOMTerminology`` holds the PS3.16 Coding Schemes, DICOM codes, and
Context Groups:

```swift
let terminology = DICOMTerminology.shared
let regions = terminology.codes(in: 4031)            // Common Anatomic Region, with included groups
if let item = dataSet.sequence(forTagName: "AnatomicRegionSequence")?.items.first,
   let code = DICOMCode(item: item) {
    print(terminology.membership(of: code, in: 4031)) // member, allowedByExtension, ...
}
```

## Encapsulated documents

``DICOMEncapsulatedDocument`` reads and makes instances of the Encapsulated
PDF, CDA, STL, OBJ, and MTL IODs; `writePart10(to:)` writes any data set as a
Part 10 file:

```swift
let report = DICOMEncapsulatedDocument(kind: .pdf, document: pdfData, title: "Discharge letter")
try report.dataSet(context: imageOfTheStudy).writePart10(to: url)
let extracted = DICOMEncapsulatedDocument(dataSet: dataSet)?.document
```

## Images from outside DICOM

``DICOMDicomizedImage`` makes a Secondary Capture or VL Photographic instance
of decoded samples, or of a JPEG file kept as it is; on Apple platforms,
`images(contentsOf:kind:pagesAsFrames:)` reads any file ImageIO reads:

```swift
for image in try DICOMDicomizedImage.images(contentsOf: url, kind: .secondaryCapture) {
    let dataSet = try image.dataSet(context: imageOfTheStudy)
    try dataSet.writePart10(to: target, transferSyntaxUID: dataSet.transferSyntax!.tsUID)
}
```

## Waveforms

``DICOMWaveform`` reads the multiplex groups of the Waveform Sequence: channels
with their source, sensitivity, and units, samples, and values in the channel
units:

```swift
for group in try DICOMWaveform.groups(in: dataSet) {
    let leadII = group.values(channel: 1)   // microvolts for an ECG
}
```

``DICOMWaveformAnnotation`` reads the Waveform Annotation Sequence (PS3.3
C.10.10): texts, coded concepts and measurements, the channels they apply to,
and where they lie in time, sample positions counted from 0:

```swift
for annotation in DICOMWaveformAnnotation.annotations(in: dataSet) {
    let what = annotation.name?.meaning ?? annotation.text     // "QRS duration"
    let value = annotation.values.first                          // 92, in annotation.units
    let at = annotation.times(samplingFrequency: 500, duration: 10)  // seconds, pairs for segments
}
```

## Radiotherapy

``DICOMRTStructureSet``, ``DICOMRTDose``, ``DICOMRTPlan``, ``DICOMRTIonPlan``, ``DICOMRTBrachyPlan``, and ``DICOMRTBeamsTreatmentRecord`` read RT objects:

```swift
let rois = DICOMRTStructureSet(dataSet: dataSet)?.rois          // names, colors, contours
let volume = rois?.first?.volume                                 // cm³, as dicompyler-core
let dose = try DICOMRTDose(dataSet: dataSet)?.dose(frame: 0)     // Gy, row by row
let beams = DICOMRTPlan(dataSet: dataSet)?.beams                // control points, metersets
let layers = DICOMRTIonPlan(dataSet: dataSet)?.beams.first?.energyLayers // energies, scan spots
let dwells = DICOMRTBrachyPlan(dataSet: dataSet)?.channels.first?.dwellPositions // positions, seconds
let record = DICOMRTBeamsTreatmentRecord(dataSet: dataSet)?.beams // delivered and specified metersets
```

## Segmentations and Parametric Maps

``DICOMSegmentation`` reads segments and the mask of each frame, and makes
BINARY Segmentations of source images; ``DICOMParametricMap`` reads
real-world values:

```swift
let segmentation = DICOMSegmentation(dataSet: dataSet)
let mask = try segmentation?.mask(frame: 0)         // 0 or 1, row by row
let made = try DICOMSegmentation.binary(sources: images, segments: descriptions, masks: masks)
let values = try DICOMParametricMap(dataSet: map)?.values(frame: 0)
```

## IOD validation

``DICOMIODValidator`` checks a data set against the IOD of its SOP Class, as
PS3.3 2026d defines it. It is separate from parsing: a file that does not
conform is still read.

```swift
let report = DICOMIODValidator().validate(dataSet)
for finding in report.findings {
    print(finding)  // Patient: (0010,0020) is missing (Type 2) [PS3.3 Table C.7-1]
}
```

Each ``DICOMIODFinding`` gives its kind, the path of tags from the top-level
attribute, the module, and the PS3.3 table. <doc:DcmValidate> does the same
from the command line; ``DICOMIODValidationPolicy`` applies it to received
instances.

## Translating the messages

Read failures (``DicomReadFailure``), encoding checks (``ValidationResult``)
and IOD findings carry a ``DICOMDiagnostic`` beside their English message:
a ``DICOMDiagnosticTemplate``, whose raw value is the English template with
`%1$@`, `%2$@`… for its arguments, and the arguments, text or another
diagnostic. An application keeps a translation of each template, such as a
string catalog keyed by the raw values, and renders the message with it:

```swift
let text = finding.diagnostic.formatted { template in
    Bundle.main.localizedString(forKey: template.rawValue, value: template.rawValue, table: "DcmSwift")
}
```

`DICOMDiagnosticTemplate.allCases` lists every template, for a test that
none is left untranslated. The messages of DICOMDIR validation are not
templates yet: they are ``DICOMDiagnosticTemplate/verbatim``.

## De-identification

``DICOMDeidentifier`` applies the Basic Application Level Confidentiality
Profile of PS3.15 Annex E, and its options, to a data set in place:

```swift
let deidentifier = try DICOMDeidentifier(options: [.retainLongitudinalModifiedDates], key: studyKey)
let report = deidentifier.deidentify(dataSet)
```

Instances de-identified with the same key get the same replacement UIDs and
date shift. With `encryptionRecipients`, the original values are kept
encrypted for them in the Encrypted Attributes Sequence;
``DICOMEncryptedAttributes`` decrypts or restores them. <doc:DcmAnonymize> does the same from the command line.

## Digital Signatures

``DICOMDigitalSigner`` signs a data set, or a Sequence Item, with the Base RSA
Digital Signature Profile of PS3.15; ``DICOMSignatureVerification`` verifies
every signature of a data set:

```swift
let signer = try DICOMDigitalSigner(privateKeyPEM: key, certificatePEM: certificate)
try signer.sign(dataSet)
for result in DICOMSignatureVerification.verify(dataSet) {
    print(result.status, result.signer ?? "")   // valid CN=...
}
```

An invalid signature gives its ``DICOMSignatureVerification/problem``: a MAC
mismatch when the signed data changed, a signature mismatch when the Signature
does not open with the key of the certificate. Each result also gives the MAC
parameters, the purpose, the profiles met, and the Certificate of Signer, which
`verify(_:evaluatesTrust:)` evaluates against the system trust settings on
Apple platforms when asked.

## Other helpers

The library also provides helpers for DICOM dates, times, UIDs, tags, VRs,
endianness, pixel access, and radiotherapy objects. ``DICOMJSON`` and
``DICOMXML`` encode and decode the DICOM JSON Model (PS3.18 F) and the Native
DICOM Model XML (PS3.19 A.1).

## Logging

The legacy `Logger` writes to standard error by default. It writes to a file
only when asked with `Logger.addDestination(.File)`.
