# DcmSwift

[![CI](https://github.com/OPALE-dev/DcmSwift/actions/workflows/ci.yml/badge.svg)](https://github.com/OPALE-dev/DcmSwift/actions/workflows/ci.yml)
[![CodeQL](https://github.com/OPALE-dev/DcmSwift/actions/workflows/codeql.yml/badge.svg)](https://github.com/OPALE-dev/DcmSwift/actions/workflows/codeql.yml)
[![Documentation](https://github.com/OPALE-dev/DcmSwift/actions/workflows/documentation.yml/badge.svg)](https://opale-dev.github.io/DcmSwift/documentation/dcmswift/)
[![Release](https://img.shields.io/github/v/release/OPALE-dev/DcmSwift)](https://github.com/OPALE-dev/DcmSwift/releases/latest)
[![Swift 6.2+](https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Platforms](https://img.shields.io/badge/platforms-macOS%20%7C%20iOS%20%7C%20Linux-lightgrey)](#requirements)
[![DICOM 2026d](https://img.shields.io/badge/DICOM-2026d-blue)](https://www.dicomstandard.org/current)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](#license)

DcmSwift is a DICOM library and a set of command-line tools written in Swift.
It reads, writes, validates, renders, and exchanges DICOM data on macOS, iOS,
and Linux, and relies mainly on Foundation.

The normative baseline is **DICOM 2026d**. DcmSwift 2.0 is a work in progress:
the binary file format, the codecs, the DICOM Upper Layer and DIMSE services
with TLS, and the DICOM JSON and Native DICOM Model XML representations are
implemented with regression tests, fuzzing, and comparisons with independent
toolkits; rendering and presentation come next.

> **Disclaimer.** DcmSwift is not a medical diagnosis library and must not be
> used as one. Parsing a file does not mean that it conforms to its IOD, and a
> UID in the bundled dictionary does not mean that the corresponding feature is
> implemented.

## Documentation

The documentation is a [DocC catalog](Sources/DcmSwift/DcmSwift.docc), built
from the articles below and the `///` comments of the public API.

| Topic | Documents |
| --- | --- |
| Start here | <ul><li>[Getting Started](Sources/DcmSwift/DcmSwift.docc/Guides/GettingStarted.md)</li><li>[Command-Line Tools](Sources/DcmSwift/DcmSwift.docc/Guides/CommandLineTools.md)</li></ul> |
| Guides | <ul><li>[Files and Data Sets](Sources/DcmSwift/DcmSwift.docc/Guides/FilesAndDataSets.md)</li><li>[Rendering Images](Sources/DcmSwift/DcmSwift.docc/Guides/RenderingImages.md)</li><li>[DICOMDIR](Sources/DcmSwift/DcmSwift.docc/Guides/DICOMDIR.md)</li><li>[Structured Reports](Sources/DcmSwift/DcmSwift.docc/Guides/StructuredReports.md)</li><li>[Networking](Sources/DcmSwift/DcmSwift.docc/Guides/Networking.md)</li><li>[DICOMweb](Sources/DcmSwift/DcmSwift.docc/Guides/DICOMweb.md)</li></ul> |
| Qualification | <ul><li>[Conformance Statement](Sources/DcmSwift/DcmSwift.docc/Qualification/Conformance.md) (working draft)</li><li>[Traceability matrix](Sources/DcmSwift/DcmSwift.docc/Qualification/Traceability.md): requirements and their tests</li><li>[Deferred limitations](Sources/DcmSwift/DcmSwift.docc/Qualification/DeferredLimitations.md)</li><li>[Implementation plan](Sources/DcmSwift/DcmSwift.docc/Qualification/ImplementationPlan.md)</li></ul> |
| Contributing | <ul><li>[Testing and Qualification](Sources/DcmSwift/DcmSwift.docc/Guides/TestingAndQualification.md): tests, corpus, CI, interoperability scripts</li><li>[Documentation Workflow](Sources/DcmSwift/DcmSwift.docc/Guides/DocumentationWorkflow.md)</li></ul> |

Preview the documentation, or build the static site:

    Scripts/documentation/preview.sh
    Scripts/documentation/build.sh .build/documentation

## Requirements

| Requirement | Details |
| --- | --- |
| Platforms | <ul><li>macOS 10.15 or later</li><li>iOS 13 or later</li><li>Linux</li></ul> |
| Swift | 6.2 or later (Swift 5 language mode), which the AsyncHTTPClient dependencies require; CI uses Swift 6.2 on Linux and the current Xcode on macOS and iOS |
| System library | `zlib` development files (`zlib1g-dev` on Debian and Ubuntu) |

Linux is a release platform, not a best-effort target: the library, the tools,
and the tests build and run on Linux and Apple platforms, and the library and
its tests also on iOS. Only the `CGImage`, `NSImage`, and `UIImage`
conveniences are Apple-specific.

## Installation

Add DcmSwift to the dependencies of your `Package.swift`, or in Xcode by its
repository address:

```swift
dependencies: [
    .package(url: "https://github.com/OPALE-dev/DcmSwift.git", branch: "master")
],
targets: [
    .target(name: "YourTarget", dependencies: ["DcmSwift"])
]
```

## Quick start

```swift
import DcmSwift

// Read, edit, and write a file
let file = DicomFile(forPath: "/path/to/image.dcm")!
print(file.dataset.string(forTag: "PatientName") ?? "")
_ = file.dataset.set(value: "John^Doe", forTagName: "PatientName")
_ = file.write(atPath: "/path/to/copy.dcm")

// Render the first frame as PNG
let image = try DICOMImageRenderer(dataset: file.dataset).render(frame: 0)
try image.pngData().write(to: URL(fileURLWithPath: "/path/to/image.png"))

// Verify a remote node
let client = try DICOMClient(configuration: DICOMClientConfiguration(aeTitle: "DCMCLIENT"))
let remote = DICOMRemoteNode(aeTitle: "PACS", host: "pacs.example.org", port: 11112)
try await client.withAssociation(
    to: remote, presentationContexts: .proposals(abstractSyntaxes: [DICOMSOPClass.verification])
) { association in
    try await association.echo()
}
```

The guides cover each area in detail.

## DICOM coverage

This is a summary; the [Conformance Statement](Sources/DcmSwift/DcmSwift.docc/Qualification/Conformance.md)
and the [traceability matrix](Sources/DcmSwift/DcmSwift.docc/Qualification/Traceability.md)
give the detailed scope and evidence. The tag and UID registry is generated
from PS3.6 2026d.

### Data Set encodings

| Transfer Syntax | Read | Write | Notes |
| --- | :-: | :-: | --- |
| Implicit VR Little Endian | ✓ | ✓ | Structural |
| Explicit VR Little Endian | ✓ | ✓ | Structural |
| Explicit VR Big Endian | ✓ | ✓ | Retired by DICOM; kept for interoperability |
| Deflated Explicit VR Little Endian | ✓ | ✓ | Part 10 only; bounded inflation; not negotiated for DIMSE |

A malformed or truncated file can be read as far as possible with
`DicomFile(tolerantlyReadingPath:)` or `DicomInputStream.readPartialDataset()`,
which keep the elements read before the failure and report its offset and
cause (`DcmPrint --tolerant`). With `resynchronizing: true`, reading resumes at
the next plausible element after one that cannot be read, and the bytes stepped
over are reported as skipped ranges, never repaired (`DcmPrint --resynchronize`).
A file whose declared Transfer Syntax is wrong
can be read with another one (`DicomFile(tolerantlyReadingPath:transferSyntax:)`),
the File Meta Information kept as written.
Large binary Values can stay in the file until used
(`bulkDataLoadingPolicy: .lazy(minimumLength:)`): a file of several gigabytes
opens with its whole structure and little memory.

Values are read typed: binary numbers by VR, Person Names by component group,
and dates, times, date-times and ages (`temporalValues`, `ageValues`) with the
precision written and no implied time zone (PS3.5 6.2).

Two Data Sets compare attribute by attribute, Sequence Items included
(`DICOMDataSetComparison`): attributes added or removed, and those whose VR or
Value differs, character strings as decoded and other Values whatever their
byte order.

### Pixel Data codecs

Built-in codecs are written in Swift, except JPEG 2000, HTJ2K, and JPEG XL,
which use the vendored OpenJPEG 2.5.4, OpenJPH 0.33.0, and libjxl 0.12.0.
Other codecs can be registered through `DICOMCodecRegistry`. UIDs starting with
a dot abbreviate `1.2.840.10008.1.2`.

| Transfer Syntax | UID | Decode | Encode | Qualified against |
| --- | --- | :-: | :-: | --- |
| RLE Lossless | .5 | ✓ | ✓ | PS3.5 Annex G |
| Deflated Image Frame Compression | .8.1 | ✓ | ✓ | Round trips |
| JPEG Baseline and Extended | .4.50, .4.51 | ✓ | ✓ | libjpeg-turbo, bit-exact |
| JPEG retired DCT processes | .4.52 to .4.56 | ✓ | | libjpeg-turbo, bit-exact |
| JPEG Lossless | .4.57, .4.70 | ✓ | ✓ | libjpeg-turbo |
| JPEG Lossless, arithmetic (retired) | .4.58 | ✓ | | ISO reference software |
| JPEG hierarchical (retired) | .4.59 to .4.66 | ✓ | | ISO reference software, with tolerance |
| JPEG-LS Lossless and Near-Lossless | .4.80, .4.81 | ✓ | ✓ | T.87 conformance suite; CharLS, byte-identical |
| JPEG 2000 (Part 1) | .4.90, .4.91 | ✓ | ✓ | OpenJPEG; lossless pairs identical to uncompressed originals |
| HTJ2K | .4.201, .4.202, .4.203 | ✓¹ | ✓¹ | Decoded by OpenJPEG, encoded by OpenJPH; cross-checked in both directions |
| JPEG XL | .4.110, .4.111, .4.112 | ✓ | ✓ | libjxl and imagecodecs; recompressed JPEG rebuilt bit for bit |
| JPEG 2000 Part 2 multi-component | .4.92, .4.93 | ✓ | ✓ | Kakadu 8.4.1 in both directions; lossless cases bit-exact, lossy within 1 |
| JPIP Referenced | .4.94, .4.95, .4.204, .4.205 | ✓ | | Frames retrieved from the Pixel Data Provider URL over JPIP and rebuilt as codestreams; kdu_server, every codestream identical through kdu_expand |
| MPEG-2 Main Profile (frame pictures) | .4.100, .4.101 and their fragmentable .1 | ✓ | | ISO/IEC 13818-2, against the reconstruction of a test encoder; field pictures and dual prime refused |

¹ Disabled by default. HTJ2K is encoded by the OpenJPH encoder and decoded by
the HT block decoder of OpenJPEG; DcmSwift never calls the OpenJPH decoder,
whose heap out-of-bounds write (CVE-2026-111151) OpenJPH 0.33.0 corrects. A
report of heap corruption in the OpenJPH generic block encoder, which DcmSwift
runs, is still open upstream without a cause or a correction. Until the application opts in, HTJ2K frames are neither
decoded, encoded, rendered, nor transcoded, and codestreams that use HT
code-blocks are refused before OpenJPEG reads them, whatever their Transfer
Syntax. HTJ2K instances are still read, written, stored, and exchanged with
their Pixel Data as encoded. An application that accepts the risk enables the
codec once at startup:

```swift
DICOMCapabilities.isHTJ2KEnabled = true
```

Encapsulated frames are located through the Extended or Basic Offset Table, or
from the Fragment layout; under JPEG 2000 Part 2, the frames of a multi-frame
image are decoded by component collection. The Fragments of each frame or
collection are readable (`frameFragments`, `frame(ofFragment:)`); under a video
syntax, the Fragments of a multi-frame image are one stream (`streamFragments`,
PS3.5 8.2.5 to 8.2.8), its pictures read by `DICOMVideoStream`.

### Rendering

| Feature | Support |
| --- | --- |
| Grayscale pipeline | Modality LUT or rescale, then VOI LUT or LINEAR, LINEAR_EXACT, or SIGMOID window; MONOCHROME1 |
| Color | RGB, YBR_FULL, YBR_FULL_422, Palette Color (including segmented) |
| Samples | 1 to 32 bits, float and double, Big Endian |
| Frames | Multi-frame images and functional groups; `DICOMFunctionalGroups` gives what applies to a frame and whether it is written per frame, shared, or at the top level |
| Series | Slices ordered along the normal of their plane, with the gaps and mixed orientations reported |
| Calibration | Pixel size in millimeters and its source: Pixel Spacing, Imager Pixel Spacing and magnification, scanned spacing, ultrasound regions |
| Color palettes | The well-known palettes of PS3.6 annex B and the Supplemental Palette Color Lookup Table, applied after the VOI, with an optional inversion |
| Image geometry | Position in the patient of each pixel and back, reference lines between images of a Frame of Reference, patient directions of the edges |
| Mammography views | The view of a mammogram from its View Code Sequence (CID 4014) and modifiers (CID 4015), the SNOMED RT codes of older files by value, View Position as a fallback, the view its Code Meaning and View Position agree on when both contradict the code value, its ACR abbreviation (“RMLO”, “LCC SPOT MAG”), the deviations reported; For Presentation or For Processing from Presentation Intent Type or the SOP class; in a multi-frame breast image, the view and View Position of each frame from its Functional Groups, and the positioner angles of each projection |
| Volumes | A regular stack as one volume, its sections along the slices, rows and columns (orthogonal MPR), thick sections by maximum, minimum or mean (MIP, MinIP), planes of any orientation turned about a point (oblique MPR), curved reformations along a spline (panoramic) and the planes perpendicular to it (cross-sections), planes across or along an axis set between two points (an organ reoriented on its long axis), its values interpolated on any image plane (fusion of two series of one Frame of Reference), irregular stacks refused with their reason |
| PET | SUV by body weight from Bq/ml, the entries missing or inconsistent refused by name |
| Nuclear Medicine | The frames of an NM image by Frame Increment Pointer and its vectors (energy window, detector, rotation, angular view, time, R-R interval, slice), stacked by Image Type, with the angle of each projection and the plane of each reconstructed slice |
| NM quantitation | Counts or Bq/ml of an NM image (Units BQML, or a Real World Value Mapping in Bq/mL of the image or of a Real World Value Mapping object naming it), the acquisition time of a frame from Actual Frame Duration by Image Type, or of a time slot of a gated image from Time Slot Time (else Frame Time × Intervals Acquired), for counts per second, the radiopharmaceutical entries as written, and SUVbw of a quantitative SPECT, its dose decayed to the Decay Correction DateTime or the acquisition |
| Pixel aspect | The shape of a pixel for display: a calibration of the whole image, else Pixel Aspect Ratio, else square |
| Overlay planes | The Overlay Planes of an image (groups 6000 to 601E): packed in Overlay Data, several frames, or in the unused bits of the Pixel Data; a plane that does not hold together is read as far as it goes |
| Compression | A data set compressed into a lossless or lossy encapsulated syntax: one Fragment a frame, Basic or Extended Offset Table, the attributes of the encoded image and, when lossy, of a lossy derived image; what an encoder cannot write refused with its reason |
| Pixel Data consistency | The Pixel Data against the attributes that describe it: length and padding, bits set outside Bits Stored, Smallest and Largest Image Pixel Value, Pixel Padding Value, Overlay Planes; lossless compression verified by decoding, encoding again and comparing. Findings, never corrections |
| Presentation states | A Grayscale Softcopy Presentation State: the images it references, its graphics and texts by layer, its shutter, the area displayed, rotation and flip, window and Presentation LUT shape; the palette of a Pseudo-Color state, the ICC Profile of a Color one, the two sets and the opacity of a Blending one; the inputs, thresholds, palettes and steps of an Advanced Blending one, its blending of a pixel (PS3.4 N.2.6), and its writing; a Grayscale state made from its images, area, rotation and flip, window, shape, graphics, texts, layers and shutter shapes (<code>DICOMPresentationState.Grayscale</code>); a state that does not hold together is read as far as it goes |
| Grayscale Standard Display Function | The luminance of a JND index and back, and the 8-bit levels that show P-Values evenly on a display of a declared luminance (PS3.14); no display is measured nor calibrated |
| Volumetric presentation states | Planar MPR (grayscale and compositing), Volume Rendering, Segmented and Multiple Volume Rendering states read and written: the volumes they present and their windows, slabs by maximum, minimum or mean, cropping by box, oblique planes or segmentation, the plane of an MPR, the viewpoint, projection and shading of a rendering, the color and opacity tables of each input, the animation recommended; the instances made pass the IOD validator, a state that does not hold together is read as far as it goes |
| Codestream structure | Markers of a JPEG 2000, JPEG or JPEG-LS frame with their offsets and parameters, tiles and tile-parts, deviations described |
| Export | 8-bit PNG, quality-controlled JPEG, uncompressed TIFF, and PGM/PPM on every platform |

### Character sets

Every PS3.3 2026d Specific Character Set Defined Term is read and written, with
nested Data Set inheritance and override. Bundled tables give identical results
on every platform.

| Repertoires | Support |
| --- | --- |
| Single-byte | 13 repertoires |
| ISO 2022 Code Extensions | JIS X 0208 and 0212, KS X 1001, GB 2312, single-byte G1 sets |
| Unicode and Chinese national sets | UTF-8, GB18030-2022, GBK |
| Unknown or invalid declarations | Rejected rather than decoded as UTF-8 |

### Media and other formats

| Area | Status |
| --- | --- |
| DICOMDIR | <ul><li>Legacy Basic hierarchy</li><li>Generic record-tree read and write, with a lossless view of every current F.4-1 type</li><li>Validation of offsets, the record graph, selected F.5 keys, File-set IDs, and referenced Part 10 identities</li><li>File-set creation from Part 10 files, checked against the Transfer Syntax of the General Purpose profile</li></ul> |
| PS3.12 media profiles | Not yet qualified; Basic DICOMDIR support is not a media-profile claim |
| Data set structure (PS3.5 7.1, 7.5) | <ul><li>Elements inserted in tag order at the top level or in an Item, removed and put back; Items added, removed, and moved</li><li>Edited files read back by DCMTK <code>dcmdump</code> and pydicom, explicit and implicit VR</li></ul> |
| DICOM JSON Model (PS3.18 F) | <ul><li><code>DICOMJSON</code> encode and decode, <code>DcmPrint -f JSON</code></li><li>Matches pydicom on 144 of its 147 readable test files and on the local corpus</li></ul> |
| Native DICOM Model XML (PS3.19 A.1) | <ul><li><code>DICOMXML</code> encode and decode, <code>DcmPrint -f XML</code></li><li>Every output of the pydicom test files and local corpus validates against the normative schema and matches pydicom through the PS3.18 F.3 mapping</li></ul> |
| Private elements (PS3.5 7.8) | <ul><li><code>DICOMPrivateDictionary</code>: names and VRs of 9,020 private elements by Private Creator (GDCM, DCMTK), applied in Implicit VR</li><li><code>SiemensCSAHeader</code> and <code>GEProtocolDataBlock</code>: vendor blocks decoded, with the offset of each value</li><li><code>DICOMDiffusionBValue</code>: Diffusion b-value (0018,9087), else the Siemens, GE or Philips private element, else the Siemens Sequence Name, with its source</li></ul> |
| Encoding validation (PS3.5, PS3.10) | <ul><li><code>DicomFile.validate()</code>: VR, VM, even lengths and lexical rules of each Value, padding, File Meta Information and its Group Length, unique and ascending tags, Private Creators</li></ul> |
| IOD validation (PS3.3) | <ul><li>Findings, encoding checks and read failures as <code>DICOMDiagnostic</code> templates, for translation</li><li><code>DICOMIODValidator</code>, <code>DcmValidate</code>, and <code>DcmServer --validate</code></li><li>Attribute Types, Enumerated Values (errors), Defined Terms and Context Groups of code macros (warnings, or errors for a non-extensible Defined group), attributes outside the IOD, at the top level and in Sequence Items (information), terms given for one Value or under a condition; 61% of the conditions of PS3.3 evaluated, from their sentence or from supplementary rules, the others never guessed</li><li>Reports nothing dicom-validator does not, on the pydicom test files and the local corpus</li><li>The Information Entity of each module of an IOD and of an attribute in it (<code>DICOMInformationEntity</code>, <code>informationEntities(ofAttributeAt:sopClassUID:)</code>): Patient, Study, Series, Equipment, Frame of Reference, Image or the entity of the IOD</li></ul> |
| Images from outside DICOM (PS3.3 A.8, A.32.4) | <ul><li><code>DICOMDicomizedImage</code> and <code>DcmIzer</code>: Secondary Capture, single- or multi-frame, and VL Photographic; JPEG kept as it is, other images decoded with ImageIO</li><li>Checked with pydicom and DCMTK (dcmdjpeg, img2dcm); the instances made pass DcmValidate</li></ul> |
| Encapsulated documents (PS3.3 A.45, A.85) | <ul><li><code>DICOMEncapsulatedDocument</code> and <code>DcmDocument</code>: PDF, CDA, STL, OBJ, MTL</li><li><code>DICOMEncapsulatedDocument.checks(of:)</code>: MIME type, declared length, padding, content of its type</li><li>Exchanged with DCMTK both ways; the instances made pass DcmValidate and dicom-validator</li></ul> |
| Waveforms (PS3.3 C.10.9) | <ul><li><code>DICOMWaveform</code> and <code>DcmWaveform</code>: multiplex groups, channels, every sample interpretation including G.711 mu-law and A-law</li><li>Samples and values equal to those of pydicom on its ECG and on files of every interpretation</li><li><code>DICOMWaveformAnnotation</code> (C.10.10): texts, concepts and measurements on their channels, at points or segments, equal to pydicom's reading</li><li><code>DICOMSynchronization</code> and <code>DICOMFrameTimeline</code> (C.7.4.2, C.7.6.5): the Synchronization module, and the frames of a cine and the samples of a waveform on one clock</li><li><code>DICOMWaveformAlignment</code>: a cine and a waveform aligned by their dates, else by Trigger Time, Trigger Time Offset and the R waves, annotated (CID 3335, CID 3339) or found by <code>DICOMRWaveDetector</code></li></ul> |
| Microscopy Bulk Simple Annotations (PS3.3 A.87, C.37.1.2) | <ul><li><code>DICOMBulkAnnotations</code>: groups of points, polylines, polygons, ellipses and rectangles, their coordinates and measurements decoded in bulk</li><li><code>DICOMSlidePyramid.placement(of:)</code>: 2D and 3D coordinates on the pixels of the largest level</li></ul> |
| Whole slide microscopy (PS3.3 A.32.8, C.8.12.4) | <ul><li><code>DICOMSlideImage</code>: tiles of the Total Pixel Matrix, TILED_FULL and TILED_SPARSE, focal planes and optical paths</li><li><code>DICOMSlidePyramid</code>: levels, labels and overviews of a slide, the level for a scale, the spacing of each level</li><li><code>DICOMSlideTileReader</code>: one tile decoded at a time, the Pixel Data left on disk</li></ul> |
| MR Spectroscopy (PS3.3 C.8.14) | <ul><li><code>DICOMSpectroscopy</code>: the spectra of every voxel, COMPLEX, REAL, IMAGINARY or MAGNITUDE, their axis in Hz and ppm, free induction decays transformed to spectra</li><li>Voxels and localization slabs in the patient, and their sections by another image</li><li>Processing for display (exponential apodization, zero filling, zero- and first-order phase, baseline offset), peaks of a window of shifts (position, height, area, FWHM, signal-to-noise), area ratios, peak maps of a frame's voxels</li></ul> |
| Radiotherapy (PS3.3 A.18 to A.20, A.29, A.49, A.50) | <ul><li><code>DICOMRTStructureSet</code>, <code>DICOMRTDose</code>, <code>DICOMRTPlan</code>, and <code>DcmRT</code>: ROIs, contours, and volumes, dose grids and DVHs, prescriptions and beams</li><li>Equal to dicompyler-core on the pydicom test files and the local corpus</li><li><code>DICOMRTIonPlan</code>: ion beams, devices, energy layers and scan spots; <code>DICOMRTBrachyPlan</code>: sources decayed, channels, dwell positions and times; <code>DICOMRTBeamsTreatmentRecord</code>: delivered against specified meterset; <code>DICOMRTBeamGeometry</code>: the beam axis in the patient; deviations reported, synthetic instances only</li></ul> |
| Spatial Registration (PS3.3 A.39) | <ul><li><code>DICOMSpatialRegistration</code> and <code>DICOMAffineTransform</code>: the matrix of each registered Frame of Reference, two of them related through the Registered one, applied to points and image geometries</li><li><code>DICOMDeformableSpatialRegistration</code> (A.39.2): matrices and grid of each source Frame of Reference, a registered point carried to the source, a source volume sampled on a registered plane, and the reverse by iteration</li></ul> |
| Spatial Fiducials, Surface Segmentation, Tractography Results (PS3.3 A.40, A.57, A.78) | <ul><li><code>DICOMSpatialFiducials</code>: the fiducials of each set, in its Frame of Reference or on its images</li><li><code>DICOMSurfaceSegmentation</code>: the points and the primitives of each surface as triangles and lines, its segments, and where a surface cuts the plane of an image</li><li><code>DICOMTractographyResults</code>: the tracks of each set, its statistics, and the parts of the tracks within the slab of an image</li><li>Read only; what does not hold together is left out and said</li></ul> |
| Hanging Protocols (PS3.3 A.44, C.23) | <ul><li><code>DICOMHangingProtocol</code>: definition, image sets with their selectors and time based image sets (current and priors), nominal screens, display sets with their image boxes, filters, sorts, reformatting and presentation intent, synchronized scrolling and navigation</li><li>Read and written; the instances made pass the IOD validator and read back equal; deviations are reported, not refused</li><li>Matched to studies; the standard palette of a display set and the tiles of a TILED image box with their scroll step</li></ul> |
| Volumetric Presentation States (PS3.3 A.80, C.11.22 to C.11.32) | <ul><li><code>DICOMVolumetricPresentationState</code>: Planar MPR (grayscale, compositing), Volume Rendering, Segmented and Multiple Volume Rendering</li><li>Read and written; the instances made pass the IOD validator and read back equal; deviations are reported, not refused</li></ul> |
| Structured Display (PS3.3 A.33.5, C.11.16 to C.11.18) | <ul><li><code>DICOMStructuredDisplay</code>: screens, image boxes with their images, frames and presentation states, synchronization of the boxes, text boxes</li><li>Read and written in the study of a context instance; the instances made pass the IOD validator and read back equal; deviations are reported, not refused</li></ul> |
| Teeth of dental images (PS3.3 C.8.11.7; PS3.16 CID 4016 to 4019, 4025) | <ul><li><code>DICOMTooth</code>: ISO 3950 (FDI), Universal numbering and the SCT codes of PS3.16, read and converted</li><li><code>DICOMDentalAnatomy</code>: regions, their modifiers, primary anatomic structures and the teeth among them, of an image or a frame</li></ul> |
| Stereometric Relationship (PS3.3 A.43, C.8.18) | <ul><li><code>DICOMStereometricRelationship</code>: the left and right images of each stereo pair, with their frames, the baseline angle and displacement, and the pixel offsets and rotation of the right image over the left one</li><li>Read only; a pair without both images is left out and said</li></ul> |
| Real World Value Mapping (PS3.3 A.46, C.7.6.16.2.11) | <ul><li><code>DICOMRealWorldValueMapping</code>: slope and intercept or table, range of stored values, unit and quantity, in an image (top level, shared or per-frame Functional Groups)</li><li><code>DICOMRealWorldValueMappingObject</code>: the mappings a standalone object gives to the images and frames it names</li></ul> |
| Segmentations and Parametric Maps (PS3.3 A.51, A.75) | <ul><li><code>DICOMSegmentation</code> (BINARY, FRACTIONAL, LABELMAP, read and made), <code>DICOMParametricMap</code> (read and made: float, double, or integer with its Real World Value Mapping), and <code>DcmSeg</code></li><li><code>DICOMRegion</code> and <code>DICOMRegionStatistics</code>: the volume of a segment or of an RT ROI, the values of a series and the dose under it</li><li>Read like pydicom on highdicom instances; DcmSwift Segmentations and Parametric Maps read back by highdicom</li></ul> |
| Structured Reports (PS3.3 C.17, PS3.16 TID 1500) | <ul><li><code>DICOMStructuredReport</code>: every Value Type read and written; <code>DICOMMeasurementReport</code> and <code>DcmSR measure</code>: TID 1500</li><li><code>DICOMCADReport</code>: Mammography CAD (TID 4000) findings with their rendering intent, certainty, properties (TID 4005 to 4014), source when restated (TID 4022) and coordinates on the images of the Image Library, or in the patient (SCOORD3D of a tomosynthesis CAD), deviations reported</li><li>Trees equal to pydicom on 24 reports; DcmSwift reports read by highdicom, dsrdump, and dicom-validator</li></ul> |
| Terminology (PS3.16) | <ul><li>Coding Schemes, DCM codes, and the 1,467 Context Groups of 2026d, with versions and included groups</li><li>Identical to the FHIR value sets NEMA publishes for the edition</li></ul> |
| Robustness | <ul><li>Mutation fuzzing of the parser and pixel decoders, also run under AddressSanitizer</li><li>Reproducers kept as regression fixtures</li></ul> |

### Networking and security

| Area | Status |
| --- | --- |
| DICOM Upper Layer (PS3.8) | <ul><li>Every PDU and item, byte-exact with pynetdicom</li><li>State machine covering all 494 cells of Table 9-10</li><li>Negotiation: role selection, asynchronous operations window, user identity</li><li>Fragmentation and reassembly, large data sets spilled to disk</li><li>ARTIM, idle timeout, release, abort</li></ul> |
| DIMSE-C (PS3.7, PS3.4) | <ul><li>C-ECHO, C-STORE, C-FIND, C-MOVE, C-GET, C-CANCEL</li><li>SCU and SCP, checked against pynetdicom 3.0.4 in both directions</li></ul> |
| DIMSE-N (PS3.7 10) | <ul><li>N-EVENT-REPORT, N-GET, N-SET, N-ACTION, N-CREATE, N-DELETE, SCU and SCP</li><li>Services plugged in per SOP Class</li></ul> |
| Archive storage | <ul><li>Index and instance store behind protocols; memory and JSON-file indexes, Part 10 files</li><li>SQLite index in the optional <code>DcmSwiftSQLite</code> product; SQLKit adapter as a separate package; both checked by <code>DcmSwiftArchiveConformance</code></li></ul> |
| Modality Worklist (PS3.4 K) | <ul><li>C-FIND SCU and SCP with sequence and combined date-time matching</li><li>Worklist items from memory or a directory</li><li>Responses identical to DCMTK <code>wlmscpfs</code></li></ul> |
| Modality Performed Procedure Step (PS3.4 F) | <ul><li>N-CREATE and N-SET with the IN PROGRESS, COMPLETED, and DISCONTINUED rules of Table F.7.2-1</li><li>Retrieve (N-GET) and Notification (N-EVENT-REPORT)</li><li>Checked against pynetdicom</li></ul> |
| Instance Availability Notification (PS3.4 R) | <ul><li>N-CREATE SCU and SCP; <code>DcmServer</code> notifies stored studies</li><li>Checked against pynetdicom</li></ul> |
| Application Event Logging (PS3.4 P) | <ul><li>Procedural Event Logging and Substance Administration Logging, SCU and SCP</li><li>Checked against pynetdicom</li></ul> |
| Storage Commitment (PS3.4 J) | <ul><li>Push Model SCU and SCP</li><li>Results on the same association or a new one with role selection</li><li>Checked against pynetdicom in both roles</li></ul> |
| TLS (PS3.15 B.12, B.13) | <ul><li>TLS 1.2 and 1.3 with swift-nio-ssl (BoringSSL); ECDHE with AEAD suites only</li><li>Server verification with host name; mutual authentication; peer certificate given to services</li><li>Version negotiated and peer certificate in the PDU trace</li><li>Checked against Python <code>ssl</code> (OpenSSL) through pynetdicom</li></ul> |
| DICOMweb Studies Service (PS3.18 10) and URI Service (PS3.18 9) | <ul><li>QIDO-RS, WADO-RS (instances, metadata, frames, Pixel Data, rendered, thumbnails), STOW-RS, Retrieve Capabilities</li><li>WADO-URI: one object as a Part 10 file, a rendered image, or a rendered report, as user agent and origin server</li><li>User agent on AsyncHTTPClient, origin server on SwiftNIO over HTTP/1.1 or HTTPS</li><li>Server checked with dicomweb-client, client with Orthanc and its DICOMweb plugin</li></ul> |
| De-identification (PS3.15 E) | <ul><li><code>DICOMDeidentifier</code> and <code>DcmAnonymize</code>: Basic Application Level Confidentiality Profile with the Retain and Clean options</li><li>Overrides attribute by attribute: keep, empty, remove, a value or a pseudonym, dates shifted, UIDs replaced</li><li>Same table as the 2026c one of dicom-anonymizer but one row added in 2026d; same outcomes on the pydicom test files and the local corpus</li></ul> |
| Audit trail (PS3.15 A.5 to A.7) | <ul><li><code>DICOMAuditMessage</code> for the fifteen messages of A.5.3; <code>DcmServer --audit</code> over syslog TLS or UDP</li><li>Messages validated against the A.5.1 schema and parsed by an independent RFC 5424 parser</li></ul> |
| Digital Signatures (PS3.15 C) | <ul><li><code>DICOMDigitalSigner</code>, <code>DICOMSignatureVerification</code>, and <code>DcmSign</code>: Base RSA profile, at the top level and in Sequence Items</li><li>Verification reports why a signature is invalid (MAC or signature mismatch, missing elements), the MAC parameters, purpose, and Certificate of Signer, with trust evaluation on Apple platforms</li><li>Signatures checked by DCMTK dcmsign, and dcmsign signatures checked by DcmSwift, on the pydicom test files and the local corpus</li></ul> |
| Encrypted attributes (PS3.3 C.12.1.1.4) | <ul><li><code>DICOMEncryptedAttributes</code>; <code>DcmAnonymize --encrypt-for</code> and <code>--restore-with</code></li><li>CMS envelopes exchanged with <code>openssl cms</code> both ways</li></ul> |
| Trace of a modification (PS3.3 C.12.1) | <ul><li><code>DICOMModificationTrail</code>: Original Attributes Sequence with the values replaced, removed, or added, and Contributing Equipment Sequence</li><li>Deep copy of a Data Element</li></ul> |

## Command-line tools

Build them with `swift build -c release`; the binaries are in `.build/release`.
Every tool documents its options with `--help`.

| Tool | Purpose |
| --- | --- |
| [DcmPrint](Sources/DcmSwift/DcmSwift.docc/Commands/DcmPrint.md) | Print a data set as text, DICOM JSON, or Native DICOM Model XML |
| [DcmConvert](Sources/DcmSwift/DcmSwift.docc/Commands/DcmConvert.md) | Export frames as PNG, JPEG, TIFF, or PGM/PPM |
| [DcmValidate](Sources/DcmSwift/DcmSwift.docc/Commands/DcmValidate.md) | Validate files against the IODs of PS3.3 |
| [DcmSign](Sources/DcmSwift/DcmSwift.docc/Commands/DcmSign.md) | Sign files and verify their Digital Signatures |
| [DcmDocument](Sources/DcmSwift/DcmSwift.docc/Commands/DcmDocument.md) | Wrap PDF, CDA, STL, OBJ, and MTL documents in DICOM, or extract them |
| [DcmWaveform](Sources/DcmSwift/DcmSwift.docc/Commands/DcmWaveform.md) | Print the channels of a waveform instance or export their samples |
| [DcmRT](Sources/DcmSwift/DcmSwift.docc/Commands/DcmRT.md) | Print RT Structure Sets, Doses, and Plans |
| [DcmSeg](Sources/DcmSwift/DcmSwift.docc/Commands/DcmSeg.md) | Print Segmentations and Parametric Maps, or make binary Segmentations |
| [DcmAnonymize](Sources/DcmSwift/DcmSwift.docc/Commands/DcmAnonymize.md) | De-identify files with the PS3.15 Basic Profile and its options |
| [DcmIzer](Sources/DcmSwift/DcmSwift.docc/Commands/DcmIzer.md) | Convert a JPEG, PNG, TIFF, or other image to a Secondary Capture or VL Photographic instance |
| [DcmSR](Sources/DcmSwift/DcmSwift.docc/Commands/DcmSR.md) | Print a Structured Report tree as text, HTML, or JSON, or make a TID 1500 Measurement Report |
| [DcmEcho](Sources/DcmSwift/DcmSwift.docc/Commands/DcmEcho.md) | Verification SCU |
| [DcmStore](Sources/DcmSwift/DcmSwift.docc/Commands/DcmStore.md) | Storage SCU, with optional Storage Commitment |
| [DcmFind](Sources/DcmSwift/DcmSwift.docc/Commands/DcmFind.md) | Query SCU (C-FIND), including Modality Worklist |
| [DcmServer](Sources/DcmSwift/DcmSwift.docc/Commands/DcmServer.md) | Verification, storage, Query/Retrieve, Storage Commitment, Modality Worklist, and MPPS SCP over directories, also served over DICOMweb |

The network options and TLS settings shared by the network tools are listed in
[Command-Line Tools](Sources/DcmSwift/DcmSwift.docc/Guides/CommandLineTools.md).

## Development

    swift build -c release
    swift test --parallel

The unit suite uses only synthetic fixtures versioned with the source. iOS
builds, the synthetic corpus, CI, and the pynetdicom, pydicom,
and DCMTK cross-checks are described in
[Testing and Qualification](Sources/DcmSwift/DcmSwift.docc/Guides/TestingAndQualification.md).

## Dependencies

All dependencies are resolved by Swift Package Manager, except the system
`zlib`.

| Dependency | Use |
| --- | --- |
| [swift-nio](https://github.com/apple/swift-nio), [swift-nio-ssl](https://github.com/apple/swift-nio-ssl) | Networking and TLS |
| [async-http-client](https://github.com/swift-server/async-http-client) | DICOMweb user agent |
| [swift-log](https://github.com/apple/swift-log) | Network logging |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser) | Command-line tools |
| [swift-html](https://github.com/pointfreeco/swift-html) | HTML rendering of Structured Reports |
| [swift-docc-plugin](https://github.com/swiftlang/swift-docc-plugin) | Documentation |
| OpenJPEG 2.5.4, OpenJPH 0.33.0, libjxl 0.12.0 | JPEG 2000, HTJ2K, and JPEG XL codecs, vendored in `Sources` |
| System `zlib` | Deflate transfer syntaxes |

## Contributing

Contributions are welcome: read [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Report vulnerabilities privately, as
described in [SECURITY.md](SECURITY.md). Changes are listed in
[CHANGELOG.md](CHANGELOG.md).

Contributors:

* Rafaël Warnault <rw@opale.pro>
* Paul Repain <pr@opale.pro>
* Colombe Blachère

## License

DcmSwift is released under the [MIT License](LICENSE). The vendored OpenJPEG,
OpenJPH, and libjxl libraries keep their own licenses, reproduced in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

### STOW memory behavior (2026-10-23)

The origin server consumes the request body incrementally and limits the complete multipart payload with `maximumRequestLength`. Each DICOM part spills to `temporaryDirectory` above `memoryLimit`. Spilled Part 10 files are decoded in place with deferred binary values (at least 1 MiB), including metadata after Pixel Data, before invoking `DICOMwebStoreService`. Small in-memory parts use the bounded memory decoder. Store service implementations and metadata can have additional allocations; this is not a global memory quota or disk reservation. Deflated STOW datasets are limited to 64 MiB compressed and 256 MiB inflated because inflation still uses memory. The service continues to support only `application/dicom` parts, not separate Metadata and Bulk Data.

Synthetic mandatory tests in `DcmSwiftWebServerTests` cover deferred native Pixel Data, metadata following Pixel Data, file-backed RLE and Deflated parts, split multipart boundaries and cleanup after truncation. The independent oracle test remains optional.

### Structured DIMSE diagnostics

A client or server configuration also takes a `pduTrace`: each PDU sent or received, with its bytes as on the wire, its decoded form, time, connection and addresses (PS3.8 9.3), for a protocol debugging console. Without one, nothing is copied. `DICOMPDULayout` tells where each field of a PDU lies in its bytes, for a hexadecimal view. In the same way, `DICOMwebClient` and `DICOMwebServerNetworkConfiguration` take an `httpTrace`: the request head, the response head, each piece of either payload and the end of every HTTP exchange, with its origin, connection and peer.

The network server logger attaches an association identifier, calling/called AE titles, socket endpoints and TLS state. Acceptance records negotiated PDU sizes and asynchronous windows; separate context events preserve each accepted SOP Class, transfer syntax and SCU/SCP role, or its refusal reason. Debug service events correlate DIMSE command, Message ID, context, handler duration and final response status. These records do not dump datasets or user identity negotiation fields. Applications forwarding SDK logs should allowlist structured fields rather than parsing message text. `DcmSwiftNetworkIntegrationTests.testNegotiationAndDIMSELogsRetainNetworkContextAndCorrelateResponses` uses synthetic loopback traffic to qualify this behavior.
