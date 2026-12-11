# Changelog

All notable changes to DcmSwift are listed here, newest first. This file is
generated from the commit history with [git-cliff](https://git-cliff.org); do
not edit it by hand.

## [2.2.0] - 2026-12-11

### Added

- Write the trace of a modification into the instance
- Compress a data set into an encapsulated Transfer Syntax
- The level at which instances share an Information Entity
- Terms for one Value or under a condition, attributes of Sequence Items
- The Information Entity of each module and attribute of an IOD
- The Pixel Data is checked against the attributes that describe it
- Reading resumes at the next plausible element after an unreadable one
- A File-set is written from Part 10 files, a deviant directory outlined
- The findings of a DICOMDIR are templates, each orphan record its own
- A Grayscale Softcopy Presentation State is made, valid and read back
- The titles of CID 7010 for a Key Object Selection, its frames and its IOD tested
- Add the diffusion b-value of an image with vendor fallbacks
- Add processing, peak measures and maps of MR spectra
- Add Body Part Examined terms of the spine, knee, jaws and abdomen-pelvis to matching
- Add saving of many archive entries in one call
- Add removal of many archive entries in one call
- Decode MPEG-2 video in software
- Add a reader of Deformable Spatial Registration
- Add a reader of the Real World Value Mapping macro and object
- Add readers of Spatial Fiducials, Surface Segmentation and Tractography Results
- Add a private dictionary and decoders of the Siemens CSA header and GE protocol block
- The notification connection of a UPS-RS subscriber
- A measurement group measured in the patient, its coordinates in 3D
- The requestor keeps the presentation contexts rejected, with their reason
- A mask of voxels grown, shrunk, filled, reduced to its largest part, smoothed
- The voxels of a volume whose value lies in an interval
- The color and the common properties of a segment made
- The coordinates of a measurement group on an image, in a Measurement Report
- An RT Structure Set made from masks of its source images
- A shape between two planes, the voxels reached from a seed
- The RT Dose grid as a volume
- A color palette of the caller's own tables
- Spatial Registration, two Frames of Reference related by its matrices
- Planes of any orientation through a volume, turned about a point
- The Functional Groups of a frame and where each is written
- The volume of a segment or an ROI, and the values under it
- The frames of a Parametric Map as a volume
- The values of a volume on any plane, and the SUV of a PET image
- Thick sections of a volume by maximum, minimum or mean
- Grayscale Softcopy Presentation States, read
- The Overlay Planes of an image, read bit by bit
- The dose of a whole image plane, sampled at once
- The annotations of a waveform, on their channels and in time
- The bytes of two files aligned element by element
- The dose of an RT Dose at a point of the patient
- CIELab colors, as stored and in sRGB
- Clean the identifying values out of text, and claim a Clean option only when it cleaned
- Add overrides of the de-identification, attribute by attribute
- Add checks of an Encapsulated Document
- Add DICOMDicomizedImage: Secondary Capture and VL Photographic images from outside DICOM
- Add DICOMColorPipeline: the color stages of a frame, and its channels alone
- Add DICOMGrayscalePipeline: the grayscale stages of a frame, and the Presentation LUT
- Add DICOMDecompression, and decompress on C-STORE when the receiver refuses a compressed syntax
- Add DICOMQueryKey: query keys as paths with values, and the identifier they make
- The area of a contour, and the volume, planes, and bounds of an ROI
- Messages as templates and arguments, for translation
- Trace the HTTP exchanges of DICOMweb clients and servers
- Compare two data sets attribute by attribute
- A DICOMweb client with its own TLS configuration
- A remote node with its own TLS configuration
- The TLS session of a connection in its PDU trace
- The shape of a pixel, for showing an image in its proportions
- Geometry of a volume section without its values
- Volumes of regular stacks and their orthogonal sections
- Patient position of pixels and reference lines
- Well-known color palettes, inversion after the VOI
- Lay out the fields of a PDU's bytes
- Presentation contexts of a C-GET
- Index a file where it is, remove an instance
- Choose the uncompressed syntaxes of C-STORE proposals
- Name DIMSE statuses by service
- Make UIDs derived from a UUID
- Add, remove and move elements and Items
- Trace each PDU sent and received
- Read a file tolerantly with large values left in the file
- Check the encoding of a file as read
- Read a data set with an imposed Transfer Syntax
- Expose the Fragments of each encapsulated frame
- Add typed DA, TM, DT and AS Values
- Print the readable part of malformed files
- Read malformed files as far as possible
- Let acceptors decide on the requestor's address
- Disable the HTJ2K codec unless the application enables it
- Expose bounded reads of payload bytes
- Public retrieve item that owns its temporary file

### Fixed

- Give no list of values when PS3.3 gives none for the case
- Check a deflated data set apart from its File Meta Information
- The frames of a video are in its stream, not in its Fragments
- Build on Linux without simd, type-check a test expression in time
- Refuse a lossy rate out of its encoder's bounds
- JPEG-LS Near-Lossless refuses signed samples
- A sort item is written without Selector Attribute VR
- A SNOMED RT code matches under SNM3 and 99SDM, as under SRT
- SNOMED RT codes under SNM3 and 99SDM, as under SRT
- Read a file through a symbolic link up to its own size
- Gaps that alternate by rounding are a regular stack
- An ROI beside the grid holds none of its voxels
- One reader of a connection when a traced request is answered before its payload is read
- Name the tag and the VRs of a VR or VM mismatch readably
- Ignore the other keys of a C-MOVE or C-GET identifier
- A lone * in Modalities in Study matches every study
- Index deviant files as far as they can be read
- Match Modalities in Study in the C-FIND service too
- Match Modalities in Study against the series of a study
- Parse a string set on a binary-number VR in the type of the VR
- Link the SDK SQLite when building for iOS
- Bound the OpenJPEG encoder packet inclusion table
- Refuse images over the limits or without a decoder with 406
- Bound the OpenJPEG tile-part index written by read_sod
- Keep the OpenJPEG 5/3 vertical pass inside its buffer
- Update the vendored Brotli to 1.2.1
- Bound decoded and rendered image sizes before allocating
- Preserve affected SOP identifiers on commitment events
- Expose raw storage commitment events to normalized handlers

### Changed

- Read the view a code's meaning and View Position agree on against its value
- Expect the PS3.16 units in the Parametric Map cross-check
- Code the SUVbw and Bq/ml units of Parametric Maps as PS3.16 does
- Read RT Ion Plans, brachytherapy plans and beams treatment records
- Report the details and problems of Digital Signatures
- Make FRACTIONAL and LABELMAP Segmentations and Parametric Maps
- Accept conditional Enumerated Values and shared module attributes
- Name TRANSVERSE among the initial view directions of a reformatting
- Check Defined Terms, Context Groups and attributes outside the IOD
- Read more PS3.3 conditions, Defined Terms and Context Groups
- Give the codes of a jaw as anatomic region and as dental arch
- Read SNOMED RT codes, per-frame View Position and tomosynthesis CAD geometry
- Resolve the palette and the tiles of a hanging protocol display
- Align a cine and a waveform by their cardiac trigger
- Invert the Presentation LUT of an XA/XRF state of a MONOCHROME1 image
- Keep the mask subtraction of an angiography in an XA/XRF presentation state
- Time the frames of a DYNAMIC NM image and read the R-R window of a gated one
- Quantify a SPECT: time slots of gated images, separate mappings and SUVbw
- Order H.264 pictures of every picture order count type and index entry points
- Report video deviations as values and check profile and level
- Read the palette of a Color Palette Storage instance
- Apply the Supplemental and Enhanced Palette Color LUTs of grayscale images
- Make a Stereometric Relationship from its pairs
- Read the stereo pairs of a Stereometric Relationship
- Read MR Spectroscopy spectra, their axes and their voxels
- Read ophthalmic frame locations, thickness maps and wide field projections
- Read Microscopy Bulk Simple Annotations and place them on their slide
- Read the tiles and pyramid levels of whole slide microscopy images
- Make an image reference of a presentation state public to build
- Read, blend and write the Advanced Blending Presentation State
- Accept the Planar MPR Volumetric Presentation State Storage classes
- Read and write Volumetric Presentation States
- Accept empty image boxes in a Structured Display
- Do not take a Structured Display for a presentation state
- Read and write the Basic Structured Display IOD
- Keep paths in the patient in a Measurement Report and find an arch across any axis
- Read the Synchronization module and place frames and waveform samples on one clock
- Read the findings of a Mammography CAD report with their place on the images
- Read the view and the positioner angles of each frame of a breast image
- Set an orthonormal frame on an axis and cut planes across and along it
- Read the teeth of dental images
- Read the counts, activity and acquisition time of NM images
- Decompose the frames of NM images by their vectors
- Cut a volume along a curve: panoramic and cross-sections
- Read the video stream of an MPEG-2, H.264 or HEVC Pixel Data
- Read the Mask module and subtract the masks of a cine
- Read the view of a mammogram and the intent of a projection image
- Let a Hanging Protocol match be made by the application
- Match Hanging Protocols against studies and images
- Read the Patient Orientation and the laterality of an image or a frame
- Read and write Hanging Protocols
- Read the display shutters an image carries, frame by frame
- Read the dimensions of a multi-frame image and its frames by phase
- Make RT Structure Sets and Segmentations on frames of multi-frame images
- Carry an RT dose grid into another Frame of Reference
- Read the values of Tractography Results track by track and point by point
- Invert a Deformable Spatial Registration point by point
- Read private Sequences of defined length, double surface points and track colors
- Read the palette, the ICC Profile and the blended sets of presentation states
- Read the GE private Transfer Syntax and a File Meta Information in Implicit VR
- List the identifiers of a collection with a metadata value, without decoding
- Index a file off the archive's actor, or from a data set already read
- Narrow C-FIND candidates by the usual query keys; metadata found in SQL
- Find documents by UID through the index; WAL and normal sync
- Read the dose grid once for its maximum
- Make new instance UIDs with UID.derived
- Rewrite DcmIzer on DICOMDicomizedImage
- Read the structure of a compressed frame without decoding it
- Give the size of a pixel in millimeters and its source
- Give the whole cells of native Pixel Data, unused bits included
- Order the slices of a series along the normal of their plane
- Find the pixel of a byte of native Pixel Data
- Locate the bytes of each pixel in native Pixel Data
- Set the HTJ2K default in one place

### Documentation

- Document every parameter, so that DocC builds with warnings as errors
- Trace the sort item of a Hanging Protocol
- Document the items of the context proposals
- Link the tolerant initializer by its full signature
- State which libraries the HTJ2K switch keeps out of reach
- Document that HTJ2K is disabled by default
- Redirect the site root to the documentation

### Tests

- A bound for the bulk deletion that fits the iOS Simulator of the CI
- Run the DCMTK file-set check only where a process can be launched
- URLSession from FoundationNetworking on Linux, the RT check without its unversioned file
- One more arithmetic expression typed for the runner's type checker
- Build the tests on Linux and iOS 13, type-check them in time on runners
- The File-set written holds the records dcmmkdir makes of the same files
- Test another presentation state class with a volumetric one
- Add a short fuzzing campaign of the vendored OpenJPEG
- Cover the disabled HTJ2K capability

## [2.1.1] - 2026-11-19

### Changed

- Prepare the repository for public release

## [2.1.0] - 2026-11-17

### Added

- Add DIMSETiming protocol for operation latency metrics

## [2.0.0] - 2026-11-12

### Added

- Hand the written bytes of a received instance to the caller
- Applications announce their own implementation identity
- Negotiate only the information models a service answers
- Publish the acceptor's negotiation table
- Follow calling AE titles live and stop accepting without cutting associations
- Validate SR documents against every template of PS3.16
- Convert diagnostic imaging reports to HL7 CDA and back
- Validate SR documents against their templates
- Add report templates TID 2000, 2010, dose, CAD and ultrasound
- Add structured association and service diagnostics
- Decode undeclared Unicode DICOM JSON as UTF-8
- Implement deterministic enhanced Q/R views and extended frame extraction
- Implement negotiated Query/Retrieve extensions and patient information service
- Implement UPS-RS worklist origin and WebSocket notifications
- Select stored representations after DIMSE negotiation
- Add standalone SQLite archive adapter and Linux CI job
- Implement UPS DIMSE core and archive-backed subscriptions
- Add the PS3.16 terminology
- Add the DICOMweb Studies Service origin server
- Add DICOMweb media types, multipart payloads, search queries, and resources
- Add Dependabot, CodeQL, and Swift Package Index configuration
- Add the license, third-party notices, and community files
- Add status badges to the README
- Publish the DocC site to GitLab and GitHub Pages
- Add DcmConvert image conversion tool
- Add the Native DICOM Model XML (PS3.19 A.1)
- Add DIMSE-N services and Storage Commitment
- Model DICOM Upper Layer PDUs and the PS3.8 state machine
- Encode JPEG XL and rebuild recompressed JPEG
- Encode JPEG 2000 Part 2 multi-frame images
- Decode JPEG 2000 Part 2 multi-component images
- Model Person Name and multi-valued text
- Decode DICOM JPEG XL with vendored libjxl
- Encode HTJ2K with OpenJPH, and plan the rendering phase
- Decode JPEG 2000 and HTJ2K, and encode JPEG 2000, with OpenJPEG
- Decode and encode JPEG-LS in Swift
- Decode the hierarchical JPEG transfer syntaxes
- Decode arithmetic JPEG transfer syntaxes
- Encode JPEG Baseline and Extended frames
- Decode JPEG Baseline and Extended bit-exactly with libjpeg-turbo
- Encode JPEG Lossless (Process 14) in Swift
- Decode JPEG Lossless (Process 14) in Swift
- Decode encapsulated frames with RLE and Deflated codecs
- Support every DICOM Specific Character Set Defined Term
- Publish JUnit test reports from every CI job
- Add a generic DICOMDIR record tree writer
- Model PS3.3 directory record types
- Add gitlab CI config
- Add format option to DcmPrint binary (TEXT, JSON, XML)
- Support DICOM File-set Descriptor references
- Implement Deflated Explicit VR Little Endian files
- Add file-backed lazy Bulk Data values
- Support multi-valued binary VRs and dictionary VM rules
- Add DcmIzer target to play with dicomization of standard image formats

### Fixed

- Complete missing type 2 attributes on creation
- C-FIND returns non-ASCII values declared as UTF-8
- A Storage Commitment result caught in a release is not held
- Tolerate even presentation context IDs on reception
- Bound loose matches of defined terms and name each row once
- Read a diagnostic imaging report by title only without template
- Break dataset and structured report ownership cycles
- Decode spilled datasets with deferred bulk data
- Fix two network races seen on Linux CI
- Fix Logger to be Linux compliant
- Fix FoundationXML import
- Fix Image extension for Linux
- Fix FoundationXML import

### Changed

- Retrieve a study's instances together, copy chunks without vm_copy
- Store the parts of one STOW-RS request concurrently
- Hand the STOW data set already decoded to the store
- Acknowledge DIMSE segments at once on Linux
- Find multipart delimiters with memchr and memcmp
- Look up the subscriptions of one work item instead of reading them all
- Stream stored payloads and decode frames lazily
- Accept the bare Transaction UID query of UPS-RS updates
- Expose UPS operations to embedding applications
- Record the iOS qualification of the Q/R extensions
- Qualify enhanced Q/R views and document the conversion profile
- Define complete enhanced multi-frame Q/R view conversion contract
- Qualify Query/Retrieve extensions and reject unsupported frame vectors
- Define Query/Retrieve extensions contract
- Define UPS-RS HTTP and notification integration contract
- Complete UPS DIMSE validation, subscriptions and event lifecycle
- TCP_NODELAY at the TCP level: DICOM connections failed on Linux
- DICOM server keeps accepting when a connection is reset before accept
- Mark Phase 11 archive adapters complete
- Complete SQLKit archive adapter with three-dialect conformance
- Retry Storage Commitment results that cannot be delivered
- Split C-MOVE sub-operations beyond 128 presentation contexts
- Release the C-GET association of the pynetdicom interop script
- Receive application events in DcmServer
- Number the archive adapters as Phase 11, sixth in order
- Log procedural and substance administration events
- Send Instance Availability Notifications from DcmServer
- Notify and receive Instance Availability
- Record the archive protocols across the plan
- Build the Query/Retrieve archive on an index and an instance store
- Keep worklist items and procedure steps in an archive index
- Define the archive index protocol and its conformance kit
- Describe C-FIND keys as a neutral query for archive adapters
- Plan pluggable archive storage before UPS
- Serve MPPS from DcmServer and plan a database-backed archive
- Perform Modality Performed Procedure Steps with their state rules
- Query and serve Modality Worklists from the tools
- Match C-FIND keys by meaning and serve the Modality Worklist
- Give each planned area a relative effort
- Plan Phases 5 to 10 and the out-of-scope topics
- Read and write Structured Reports, with TID 1500
- Read and make Segmentations, read Parametric Maps
- Read RT Structure Sets, Doses, and Plans
- Read waveforms
- Wrap and extract encapsulated documents
- Sign, verify, and encrypt DICOM attributes
- Send PS3.15 audit messages over syslog TLS and UDP
- De-identify with the PS3.15 Basic Confidentiality Profile
- Evaluate the conditions of PS3.3 that test attributes
- Validate data sets against the IODs of PS3.3
- Replace stored instances with rename(2)
- Require Swift 6.2 and quiet the iOS test log
- Reject JPIP SIZ segments with invalid tiling
- Rename the DcmConvert entry file so Xcode builds it
- Retrieve JPIP Referenced Pixel Data
- List the 1.0.0, 0.1, and 0.0.1 releases in the changelog
- Serve and consume DICOMweb over HTTP
- Generate the changelog with git-cliff
- Require Swift 6.1 tools in the Swift 5 language mode
- Rename DcmServer --destination-tlsca to --destination-tls-ca
- Run the GitLab test jobs on GitHub Actions too
- Reorganize the README around the DocC guides
- Move the documentation into a DocC catalog
- Export rendered frames as JPEG TIFF and Netpbm
- Validate DICOM values and preserve file bytes
- Make JSON and XML decoding strict on Linux too
- Split expressions that Swift 6.1 on Linux cannot type-check
- Finish TLS: the PS3.15 B.12 profile, typed failures, and loopback tests
- Move the network tools to the new stack and remove the old one
- Serve and request associations over SwiftNIO
- Negotiate associations and frame DIMSE messages
- Track the implementation plan as a checklist
- Present the coverage documents as themed tables
- Prepare the JPEG decoders for hierarchical frames
- Read the retired progressive Huffman JPEG syntaxes
- Recompute defined Sequence and Item lengths on write
- Render native Pixel Data portably
- Build iOS CI jobs in a per-job DerivedData
- Pin the 2026.10.07 interoperability corpus checksum
- Run the interoperability corpus in CI on every platform
- Declare iOS support and qualify Apple platforms in CI
- Keep unknown and retired DICOMDIR records traversable
- Expose parsed DICOMDIR record trees
- Validate PS3.3 DICOMDIR icon images
- Validate DICOMDIR SOP instance reference macros
- Validate the DICOMDIR Scope of Inventory macro
- Validate unconditional DICOMDIR macro attributes
- Validate coded entry macros in DICOMDIR records
- Qualify all current DICOMDIR record types
- Validate referenced-instance DICOMDIR conditions
- Enforce self-contained PS3.3 record conditions
- Validate common PS3.3 directory record conditions
- DICOMDIR PS3.3 WIP
- Separate synthetic tests from interoperability corpus
- Record the remaining Swift 6 concurrency gate
- Make RT helper tests report real coverage
- Make the test suite portable to Linux CI
- Validate PS3.3 directory record relationships
- Make DcmIzer main Linux compliant
- Make DicomImage Linux compliant
- Update CI config
- Update CI config
- DcmPrint now prints prettyfied XML and JSON
- Validate DICOMDIR graphs and referenced file identities
- Rebuild Basic DICOMDIR serialization and traversal
- Defer encapsulated Pixel Data fragments
- Reject malformed Explicit VR headers
- Prioritize the binary DICOM roadmap
- Scope character sets across nested datasets
- Resolve private creator blocks within dataset scope
- Validate sequence item boundaries and delimiters
- Bound untrusted DICOM parsing resources
- Validate Part 10 identity consistency and refresh the README
- Complete modern scalar VR encoding paths
- Preserve encapsulated syntaxes and isolate round-trip tests
- Enforce transfer syntax support and correct Part 10 metadata
- Define the DcmSwift 2.0 conformance target and add character sets
- Harden DICOM core and add a 2026d capability baseline
- The current way DICOM is parsed is not ideal for this kind of task

### Removed

- Remove the obsolete test.sh and docs/ ignore rule

### Documentation

- Document the index parameter of the event logging service
- Document pluggable archive storage
- Document Structured Reports and close Phase 4
- Document Segmentations and Parametric Maps
- Document the RT objects
- Document waveforms
- Document encapsulated documents
- Document signatures and encrypted attributes
- Document the audit trail
- Document de-identification
- Document the evaluated IOD conditions
- Document IOD validation
- Document the PS3.16 terminology
- Document JPIP Referenced Pixel Data
- Document the DICOMweb Studies Service
- Document every parameter of the public API comments

### Tests

- Distinguish conditional and optional creation attributes
- Use the CID 4030 chest code in dose report examples
- Fuzz the parser and decoders, add the DICOM JSON Model, compare with pydicom

## [1.0.0] - 2022-01-07

### Changed

- Update README + minor fixes
- Update test suite resources files

## [0.1] - 2021-12-21

### Added

- Add script to upload resources file for testing
- Add item type documentation
- Add Assoc documentation
- Add Assoc documentation
- Add DicomClient documentation
- Add DicomServer documentation
- Add QueryRetrieveLevel documentation
- Add DataSet documentation
- Add PixelDataAccess documentation
- Add DicomImage documentation
- Add DicomDir documentation
- Add DicomInputStream documentation
- Add StructureSet documentation
- Add Anonimyzer documentation
- Add OffsetInputStream documentation
- Add DicomFile documentation
- Add DicomOutputStream documentation
- Add DicomInputStream documentation
- Add PixelData documentation
- Add DataTag documentation
- Add DataElement documentation
- Add RT documentation
- Add RT documentation : exemples, parameters, returns
- Implement C-ECHO-SCP service using FSM
- Start acceptor side implementation (DicomServer)
- Add StructureSet class for helpers
- Add Plan for RTPlan helpers
- Init RTDose class, with dcmtk as template : https://support.dcmtk.org/docs/classDRTDose.html#aab575ebb9e190a17ae45c1a9abb9ee68
- Add para in dataset's string method, improve dicomdir class
- Add values to directory record sequence
- Add formatPath method, add 4 arrays in class properties
- Add browse method and started to fill images array
- Add createDirectoryRecordSequence method, and add method in dataset
- Start transition to SwiftNIO channel
- Add missing fixes
- Add recursive load of SR items, basic codes and measurements
- Add SR related classes
- Add DicomDir class
- Add format() method to AgeString + unit test
- Add vr and length offsets

### Fixed

- Fix things related to PDU negociation + start C-FIND-SCP
- Fix little issue with implicit C-STORE-RSP
- Fix storescu with DCM4CHEE (test file was broken)
- Fix DcmStore main
- Fix test (wrong argument order)
- Fix CStoreRQ
- Fix fragmented PDU messages
- Fix CStoreRQ which now works
- Fix accepted transfer syntax for C-FIND
- Fix read with ByteToMessageDecoder and improve PDU message decoding
- Fix bug in DcmStore
- Fix Dataset magicbyte again and ECHO succeeded
- Fix dataset transfert syntax for implicit no-preamble DICOM file
- Fix DICOM RT file reading and add test assets for RT and SR
- Fix CStore + add target CFIND
- Fix C-STORE-RQ Dataset byte order + little refactor on DataValue

### Changed

- Make all tests succeeded
- Refactor service classes
- C-FIND-SCU now handle multiple Query Retrieve Levels
- Refactor and reorganize SCU services
- Refactor DicomRT constructor
- Disconnect associations properly
- Let DicomClient C-DIMSE methods throw exceptions
- Update README
- Polish logs
- Reduce warnings
- Better error handling when assoc get rejected
- C-STORE-SCU now working (with HOROS only for now)
- Make C-FIND SCU works with fragmented RSP
- Better DicomService class
- FSM works for C-ECHO-SCU
- Rewrite DicomAssociation using finite state machine pattern (DICOM Upper Layer Protocol for TCP/IP State Machine P08 S9.2)
- Experiment new PDU decoding techniques
- RTPlan helpers done
- Refactor RTDose to Dose
- GetDoseImages + refactor
- RTDose : get dose image done
- TestGetDose pass
- Clean
- Refactor RTDose and DicomRT
- Refactor test for getUnscaledDose
- Convert image to PNG
- Last changes
- Properties structure changed from [:[]] to [:[:]]
- Refactor and add values to createDirectoryRecordSequence
- AddValue methods
- 3 new testing classes + modifications DicomDir
- Improve studies dictionnaries
- Unitary tests dicomdir and [:[]] for studies
- Modifications DICOMDIR class
- C-STORE-SCP proof-of-work, more work needed on file meta info
- Try to fix PDU decoding done wrong
- Better message logging
- Refactor PDUEncoder/decoder for shorter wode
- ECHO server is working again
- Adopt PDUData class in CEcho and CFind
- Introduce PDUData class to encode/decode PDU data in a cleaner way
- Mostly refactoring
- Update README
- Some good progress but still dataset reading issues
- More completion fo better completion
- Complete refactoring for SwiftNIO, only ECHO works for now
- Better channelRead() impl
- Refactor completion for ECHO command
- Echo almost works with NIO
- Clean some logs
- Update README and try Gitlab CI (remove)
- Update README and try Gitlab CI
- Update README
- Minor fix
- Minor fix
- Enable all working unit tests
- Clean
- Trying to fix CFIND
- Better HTML formatting for DICOM SR output
- Use sub-commands in DcmSR
- DICOM SR to HTML basic support
- Better catch of DICOM preamble (or not)
- Modified validate method of UID + related unit test
- Make DataSet empty constructor public again

### Removed

- Remove test resources from source code

### Documentation

- Documentation for RT module
- Comments and copyright
- Documentation
- Documentation + better error handling
- Comment + Clean
- Comments
- Comment and refactor
- Comment and refactor
- Comment and refactor
- Comment and refactor
- Comment and refactor
- Comments and refactor
- Comments and refacor

### Tests

- Tests + Documentation
- Test getUnscaledDose pass
- Test isValid, getImageWidth, getImageHeight for RTDose

## [0.0.1] - 2021-06-25

### Added

- Init AgeString with string + unit tests for AgeString
- Add validate for AgeString
- Add support for AgeString with precision
- Add ArgumentParser support to DcmPrint
- Add swift-argument-parser support to DcmAnonymize
- Add some todos
- Add minimal support form DICOM age string format in DicomAge class
- Add exception support to readDataset() method for cleaner error return
- Implement DicomInputSream
- Add file size deviation indicator to test output
- Added popup button to filter logs by log level
- Added Logger Window; TODO: sorting columns; Issue: columns of AE not sorted ?
- Support C-ECHO
- Support assoc-rq and echo-rq
- Add value format in Magix View menu
- Added file size limit to logger
- Added choose file option; TODO : save file path manually in the settings
- Add better progression support to DicomClient store method
- Add log level + name of file is name of target by default
- Add preferences to magX, with tabs
- Added some documentation to Logger
- Add Logger to replace SwiftyBeaucver
- Add C-Store message support
- STart supporting multiple presentation contexts
- Add PDU support
- Add MagiX target
- Add gitignore (fix)
- Add gitignore
- Add CocoaPods and better unit tests

### Fixed

- Fix writing of explicit items with DicomOutputStream
- Fix sequence with implicit VR elements
- Fix read dataset in big endian
- Fix read explicit VR
- Fix items with explicit length in sequence of undefined length
- Fix read some multiframe JPEGBaseline by GE, still some work to do
- Fix font color in binary console with dark mode
- Fix all warning in DcmSift
- Fix a few multithread issues
- Fix write of PixelSequence
- Fix logs
- Fix assoc close in Dicom Client
- Fix saving the size file limit; TODO : save in user defaults. dropped the cleaning of logs by period
- Fix send operation progress in sidebar
- Fix sidebar remove item
- Fix return date in DataElement (DCMSwift)
- Fix merge conflicts
- Fix assoc workflow
- Fix signing
- Fix test
- Fix some function calls
- Fix CFind

### Changed

- Release beta 0.1
- Revive the Networking related stuff
- Move Transfer Syntax related constants to TransferSyntax class (2)
- Move Transfer Syntax related constants to TransferSyntax class
- Divagations...
- Move Anonymizer class to DcmSwift in a new Tools directory
- Move Anonymizer class to DcmSwift in a new Tools directory
- Refactor VR
- Better preamble reading + Anonymizer refactor
- Little refactoring
- Round some corners
- Pass all the test: DICOM file round-trip is working again, using streams instead Data
- Almost fixed DicomOutputStream
- Switch to Swift 5.3 and add test files to DcmSwiftTests target
- Switch to Swift 5.3 and add test files to DcmSwiftTests target
- Use DicomInputStream to load dataset from network command
- Update README
- Switch to SPM and make DcmSwift a standard library package for Swift
- Prepare DicomOutputStream to write datasets
- DicomFile.isDicomFile() now also uses DicomInputStream class (with lower memory footprint)
- Finally use DicomInputStream (using InputStream) in DicomFile class
- Minor fixes
- DicomInputStream is finally working
- Problem with implicit elements
- Revert DataSet changes, add better value formatiing to DicomiX
- Partially use DicomInputStream to read DICOM files
- Mostly refactoring and commenting (2)
- Mostly refactoring and commenting
- Reduce warnings and add some comments
- Improve split views and associated controls synchronization and validation
- Better unit tests with custom invocations
- Convert project to Swift 5
- Server tests
- Searching for better Pixel Sequence data representation
- Cleans
- Scroll to bottom automatically done
- Search done (not pretty)
- Refresh + Erase logs toolbar buttons; TODO: search logs
- Sort columns in Magix
- Moved setPreferences to AppDelegate + UserDefault default values in AppDelegate.init()
- Clear merge errors
- Big pref update: Storages, Listener, Advanced + Storage model + IOD and file copy
- Listener pref panel
- Make DICOM server works
- Revert "dicom_server"
- Dicom_server
- Rename menu and close #3
- Better management of dA,TM,DT in DataSet class
- Some documentation for logger
- Path of file log is displayed in file field in preferences
- Default : save in Documents; added attribute filePath:URL?
- Settings for log level, type of output done : console and file; TODO : file destination to set + make popup button working + find a solution for clearing logs (based on time, or size)
- Logger preferences panel
- Edit remote on double click
- User can remove or add remote in MagiX
- Multi-thread C-STORE operation in MagiX
- Ascending sort for magX ID
- Some documentation
- Replace SwiftyBeauver by Logger class. Add console and file destination !
- Fields displays date in readable format
- Update gitignore
- Done refactoring + tests. Ideally, it would have been better to make DA, TM and DT sub classes of Date, to avoid the 12 conditions for the description of a date range
- Implementation of DateTime; next : refactor some redundant code
- Date reviewed
- Time with FRAC done
- Working on StoreSCU
- Better DicomDate documentation
- Better DicomDate documentation
- Little fix and typo
- Big refactor and add many constants
- Mostly document DicomDate file and start using it in MagiX for C-FIND query date range parameters
- Review all the MagiX design and features
- New slit view UI
- Update README
- Read/write DICOM files
- First commit
- Initial Commit

### Removed

- Remove ByteOrder and VRMethod anum from DicomConstants
- Remove conditions for remote
- Remove framework SwiftyBeaver

### Tests

- Tests fixed for description of date (local problem)
- Tests done right

<!-- generated by git-cliff -->
