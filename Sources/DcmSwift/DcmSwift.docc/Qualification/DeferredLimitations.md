# DcmSwift 2.0 deferred limitations register

Baseline: DICOM 2026d
Goal: complete, evidence-backed coverage of the applicable DICOM standard

This register records intentionally deferred work. An item stays here until
its implementation, normative tests, malformed-input tests, interoperability
evidence, and Conformance Statement have all been completed. “Structurally
readable” must never be promoted to semantic, codec, profile, or service
conformance without that evidence.

## Binary file and Data Set model

- Complete per-VR lexical and semantic validation, including maximum lengths,
  padding, character repertoires, ranges, and the detailed rules for AE, AS,
  CS, DA, DS, DT, IS, LO, LT, PN, SH, ST, TM, UC, UI, UR and UT.
- Complete context-dependent VR resolution beyond the currently covered cases.
- Person Name component groups and multi-valued character strings now have
  typed read/write APIs. The historical flat `value` and `string(forTag:)`
  accessors remain for source compatibility. Full per-VR length, repertoire,
  and lexical validation remains deferred.
- Specific Character Set: undecodable bytes make the whole value unavailable
  as text; the PS3.5 6.1.2.3 `\nnn` display substitution is not offered. Text
  encoders do not yet validate per-VR repertoires (for example CS and AE).
  GB18030 four-byte codes that the 2022 edition remapped decode one-way to the
  new two-byte characters, so their former private-use characters are not
  encodable. Exchange of DcmSwift-encoded ISO 2022 text with DCMTK or devices
  has not been qualified beyond decoding their sample files.
- The GE private Transfer Syntax 1.2.840.113619.5.2 is read and converted,
  not written: an instance in it is saved in a standard syntax. Its 8-bit
  Pixel Data is read in stored order, as GDCM does; DCMTK swaps it by words.
  Other private syntaxes are refused.
- Private dictionary: community definitions (GDCM, DCMTK), not normative and
  not checked against vendor Conformance Statements. A private Sequence of
  defined length is read as one in Implicit VR only when its whole value
  parses as Items; otherwise it stays UN. The Siemens CSA header and the GE
  protocol data block are decoded from their public descriptions and tested
  on synthetic blocks only; other vendor blocks (Philips, Canon) are not
  decoded. `DICOMDiffusionBValue` reads the b-value from the Siemens, GE and
  Philips private elements and the Siemens Sequence Name as dcm2niix and GDCM
  describe them, tested on synthetic data sets only; the diffusion direction
  and Canon or other vendors' b-values are not read.
- Add byte-preserving editing guarantees for values whose semantics are not
  understood, including explicit tests for unusual private and retired data.
- Reads are compared with pydicom through the DICOM JSON Model
  (`Scripts/crosscheck/pydicom_json.py`); DCMTK and GDCM comparisons, and
  comparisons of written files, remain to do.
- A partial read stops at the first unreadable element unless
  resynchronization is asked for; the unreadable element is dropped where
  pydicom may keep it with a truncated value. `DicomFile.init(forPath:)`
  still rejects such files.
- Resynchronization resumes at elements of the data set only: after a
  failure inside an Item, the rest of the enclosing Sequence is stepped
  over, not the rest of the Item alone. After a failure in a nested Sequence
  of undefined length, an inner Sequence Delimitation Item followed by a
  plausible element of higher tag may be taken for the end of the outer
  Sequence. An element followed by a second unreadable element is not a
  place to resume. The File Meta Information and deflated data sets are not
  resynchronized, and the search stops after
  `DicomReadLimits.maximumResynchronizationLength` bytes.
- Fuzzing is in-process mutation fuzzing (`DcmSwiftFuzzTests`), not
  coverage-guided: libFuzzer is not available in the Apple toolchain.
- `DICOMDataSetComparison` pairs Sequence Items by position: an Item inserted
  at the head of a Sequence shows as every following Item changed. Private
  attributes are paired by tag, so a Private Creator block reassigned to
  another element number shows as removed and added attributes.

## Bulk Data and Pixel Data

- Lazy loading is opt-in; eager loading remains the default for compatibility.
- File-backed lazy access currently covers defined-length binary VR Value
  Fields and individual encapsulated Pixel Data Items. It does not yet provide
  a general streaming Data Set API.
- Serializing deferred values may materialize them in memory; implement bounded
  streaming output and test source-file changes during a write.
- `DICOMPixelDataCheck` reads the sample values of native integer Pixel Data
  only: the bits and the Smallest and Largest values of encapsulated or float
  Pixel Data are not checked, nor those of color images, of the frames one by
  one, or of a series (Smallest/Largest Pixel Value in Series). Pixel Padding
  Value is checked against the range of the stored values, not against the
  values present. The lossless round trip compares DcmSwift's decoder with
  DcmSwift's encoder: it does not compare with another implementation, and
  JPEG 2000 Part 2 and JPEG Lossless process 15 are not verified.
- Native Pixel Data rendering does not yet apply Overlay Planes (60xx),
  Pixel Padding Value and Range, Presentation States, ICC profiles, or Real
  World Value Mapping. The Supplemental Palette and the Enhanced Palette Color
  LUT are applied (see the conformance statement) with these limits: the
  frames of each Data Type are paired by their order, not by their
  dimension indices; the VOI LUT macro of a Data Frame Assignment item is not
  applied, the Bits Mapped most significant bits of the stored value index the
  table; a PRIMARY_PVALUES frame blended with a secondary path enters the
  blending as equal R, G and B; Alpha NONE is taken as 1, IDENTITY as the
  input normalized to 0 to 1; a Blending Lookup Table is indexed by Alpha 1 and
  Alpha 2 quantized to 8 bits each, PS3.3 C.7.6.23.4 not fixing their width. Rendered output is 8 bits per channel; a high bit depth display
  path is not offered. These are planned in Phase 3 of the implementation
  plan. YBR_ICT and YBR_RCT frames are returned as RGB by the JPEG 2000
  codec; YBR_PARTIAL_420 is only used by video syntaxes, which are out of
  scope.
- Curved planar reformation: the curve is a spline through the points given, not fitted
  to them; the reformation sweeps it along one direction (no curve that turns
  out of the plane orthogonal to it, no stretched or straightened vessel
  reformation that turns the rows with the curve); its columns are spaced
  along the curve, so lengths measured across columns away from the curve are
  not those of the patient. `angularCenterline` needs a band seen around its
  center, as a dental arch is, and a threshold given by the caller; it looks
  through the sections of one axis of the stack, not through planes turned.
- JPEG XL decodes and encodes through the vendored libjxl 0.12.0. A reliable,
  high-performance Swift implementation remains future work. Reliable,
  high-performance Swift implementations of JPEG 2000 and HTJ2K are also a
  later goal. RLE
  Lossless, Deflated Image Frame Compression, JPEG Lossless, JPEG
  Baseline/Extended, and JPEG-LS are implemented in Swift; JPEG 2000 and HTJ2K
  use the vendored OpenJPEG 2.5.4 (decoding, JPEG 2000 encoding) and OpenJPH
  0.33.0 (HTJ2K encoding). JPEG XL uses libjxl 0.12.0, with Brotli and skcms. OpenJPH is
  built without its SIMD variants, which
  need per-file compiler flags that SwiftPM does not allow. AVC and HEVC
  pictures are not decoded: `DICOMVideoStream` gives their elementary
  stream, access units and display order to a platform decoder. MPEG-2 is
  decoded in Swift by `DICOMMPEG2Decoder` (see Video streams).
- HTJ2K is disabled by default (`DICOMCapabilities.isHTJ2KEnabled`, whose
  initial value is `DICOMCapabilities.isHTJ2KEnabledByDefault`). HTJ2K is
  encoded by the OpenJPH 0.33.0 encoder and decoded by the HT block decoder
  of OpenJPEG 2.5.4 (`ht_dec.c`). DcmSwift never calls the OpenJPH decoder.
  OpenJPH 0.33.0 corrects its heap out-of-bounds write on one-row
  code-blocks (CVE-2026-111151, upstream pull request 415); OpenJPEG's
  `ht_dec.c` bounds the same second-row writes by the code-block height.
  HTJ2K stays disabled because upstream issue 273, a heap corruption in the
  generic (non-SIMD) block encoder on Apple silicon reported against 0.26.3
  and 0.27.0, is open without a cause or a correction; the allocator and
  block encoder it points to are unchanged in 0.33.0, and a third party did
  not reproduce it. The switch keeps the HTJ2K code of both libraries out of
  reach until the application opts in. While disabled:
  - `DICOMCapabilities.transferSyntax(_:)` reports neither decoding nor
    encoding for .201 to .205, and `DICOMCodecRegistry` returns no built-in
    decoder for them; decoders registered by the application still apply;
  - decoding, rendering, DICOMweb transcoding to Explicit VR Little Endian,
    and JPIP HTJ2K resolution throw an unsupported Transfer Syntax error;
  - `DICOMJPEG2000Codec` refuses to encode HTJ2K and to decode any
    codestream whose COD or COC segments select HT code-blocks, whatever its
    Transfer Syntax, before OpenJPEG or OpenJPH is called; a codestream whose
    main header cannot be followed to its first tile-part is then rejected as
    corrupted before OpenJPEG reads it;
  - data sets are still read, written, negotiated over DIMSE, and returned
    over DICOMweb as stored (`image/jphc` frames included), with their Pixel
    Data preserved as encoded.
- JPEG XL limits:
  - what the encoder writes was read back by libjxl only, its own library
    (Image I/O embeds it too): no independent decoder has read it, unlike
    JPEG 2000, which Kakadu reads to the same samples;
  - the encoder takes unsigned 8 or 16-bit cells only (no signed, 24-bit, or
    YBR input) and labels lossy color frames RGB rather than XYB;
  - JPEG recompression keeps 8-bit Huffman JPEG with 4:4:4, 4:2:2, 4:2:0, or
    4:4:0 chroma; libjxl renders its pixels with its own IDCT and chroma
    upsampling, up to 16 levels from libjpeg-turbo at chroma edges;
  - signed or floating-point samples, alpha or other extra channels, animation,
    and non-identity orientation are rejected;
  - the tracked fixtures cover lossless 8/12-bit, RGB, lossy, raw/container,
    and reversible JPEG recompression streams, but no external DICOM JPEG XL
    corpus is currently qualified.
- JPEG 2000 limits:
  - memory reports open upstream against OpenJPEG 2.5.4 are classified in
    `Sources/COpenJPEG/README.DcmSwift.md`: 1673 is corrected locally; 1686
    (partial decoding) and 1693 (encoding a subsampled image at an offset)
    concern calls and parameters DcmSwift never uses;
  - JPIP Referenced (.94, .95, .204, .205): frames are retrieved at full
    resolution and quality only; codestreams with packed packet headers
    (PPM, PPT) are refused; JPIP over UDP is not supported (PS3.5 excludes
    it); no DICOM JPIP provider was available, so Kakadu's kdu_server, which
    numbers JPX code streams from 0, is the reference; the rendering and
    WADO-RS paths need `DICOMJPIPClient.resolve(_:)` first;
  - OpenJPEG 2.5.4 cannot decode codestreams whose components or tiles have
    different decomposition levels together with a multiple component
    transform ("Tiles don't all have the same dimension"), nor some
    subsampled ones; Kakadu decodes them;
  - the Part 2 encoder handles grayscale frames only and writes one wavelet
    collection per codestream (no array-based transforms); its PSNR target
    applies to the codestream components and is approximate;
  - OpenJPEG 2.5.4 cannot decode Part 2 multiple component transformations,
    so it decodes a rewritten codestream (Part 2 markers turned into COM,
    codestream components declared signed and wider) and the Annex J inverse
    runs in Swift; irreversible codestream components keep 8 fractional bits
    but are still clamped to their nominal SIZ range;
  - the samples of a Part 2 frame are taken from consecutive components (one
    per frame for grayscale), an ordering PS3.5 does not spell out for color;
  - multi-frame Part 2 images ignore offset tables: collections are found
    from codestreams starting Fragments, and frames cannot be read encoded;
  - Part 2 qualification uses the Kakadu 8.4.1 demonstration decoder, which
    is not redistributable and not run in CI; its `kdu_compress` crashes on
    dependency transforms and its decoder does not read MCC series split
    over several segments, so those fixtures carry hand-built segments and
    one is checked against its source; no
    external DICOM .92/.93 corpus is known;
  - subsampled components are rejected;
  - the pydicom JPEG 2000 and HTJ2K files (20 decodable files, including
    signed, 10 to 16-bit, YBR_RCT/YBR_ICT, and multi-frame images) were
    checked manually against pylibjpeg-openjpeg and the uncompressed
    originals, not in CI.
- JPEG-LS limits:
  - mapping tables (palettized JPEG-LS, LSE types 2 and 3) and oversize
    dimensions (LSE type 4) are rejected;
  - DICOM decoding rejects subsampled components, which the decoder itself
    supports for line interleaving;
  - the encoder uses default coding parameters and equal sampling;
  - the HP color transforms are decoded as CharLS does (lossless, 8 or 16-bit,
    interleaved); DICOM does not allow them, but old files may carry them;
  - decoding takes about 1.7 times as long as CharLS in release builds; SIMD
    and table-driven Golomb decoding remain.
- Retired JPEG Transfer Syntaxes must stay readable. The progressive Huffman
  syntaxes (.53, .55), the non-hierarchical arithmetic syntaxes
  (.52, .54, .56, .58), and the hierarchical syntaxes (.59 to .66) decode.
- Hierarchical JPEG is qualified against the ISO reference (Thomas Richter's
  libjpeg) within a stated tolerance, not bit-exactly: the reference computes
  in fixed point with extra fraction bits, so its IDCT, color conversion, and
  two-dimensional upsampling differ by a few levels from the IJG algorithms
  and from the two successive truncations of T.81 J.1.1.2, which DcmSwift
  follows. A DCT first frame followed by a lossless differential frame is
  lossless only with the encoder's own IDCT, which T.81 does not specify
  (A.3.3); such streams decode within one level of the original. Lossless
  hierarchical frames with subsampled components are rejected.
- JPEG Baseline/Extended encoding currently accepts unsigned MONOCHROME1/2 and
  RGB frames only. Encoding and decoding remain below SIMD-library throughput;
  streaming coefficient storage, entropy acceleration, and SIMD work remain.
  Decoded YCbCr frames are always converted to RGB.
- JPEG Lossless decoding rejects subsampled components, restart intervals that
  start inside a line, and DNL markers. Encoded streams were verified with
  libjpeg-turbo 3.2.0, including restart intervals and point transforms.
  pylibjpeg-libjpeg decodes point-transformed streams differently from T.81
  H.1.2.1 (it predicts the first sample from 2^(P-1) instead of 2^(P-Pt-1)), so
  point transforms may not interoperate with readers built on it.
- JPEG arithmetic decoding is implemented in Swift from T.81 Annex D/F/G/H.
  SOF9/SOF10 have fixed and live libjpeg-turbo oracles; SOF11 is checked
  against streams from the ISO reference encoder, since libjpeg-turbo omits
  that combination. As T.81 B.2.3 requires, components that share a DC table
  share its statistics area.
- There is no Data Set level transcoding API yet: frames are encoded with
  the codec types directly.

## Deflated Explicit VR Little Endian

- Inflation and serialization currently operate on the complete Data Set in
  memory, subject to an inflation limit. Add bounded streaming inflate/deflate.
- Qualify files produced by, and consumed by, independent implementations.
- On the network, deflated data sets are inflated and deflated in memory;
  streaming PDVs through Deflate remains to do.

## DICOMDIR, file-sets, and media profiles

- The legacy convenience writer emits the Basic Directory hierarchy PATIENT →
  STUDY → SERIES → IMAGE. A typed generic record-tree writer can emit additional
  current types and nested Sequences through the same offset and validation
  path. All 35 current F.4-1 types round-trip synthetically with their
  unconditional top-level Type 1/2 keys, including keys introduced by the
  Content Identification Macro and the top-level Scope of Inventory Sequence.
  Complete the conditional and nested included-macro semantics for every
  applicable type. Current
  type names and F.4-1 parent/child relationships are validated, and all current
  F.5 tables have their unconditional top-level Type 1 and Type 2 keys
  represented. Common Type 1C rules cover PRIVATE record UIDs, referenced-SOP
  identity tuples, extended character sets in record keys, verified SR
  documents, and Hanging Protocol Definition Items. Conditional requirements
  directly mirrored by a referenced SOP Instance are checked during file-set
  integrity validation. Deeper IOD/module-dependent conditions, complete
  included macro validation beyond the current recursive Basic/Enhanced Coded
  Entry checks, SOP Instance Reference UID checks, Scope of Inventory
  structural/dependency checks, and unconditional top-level macro attributes
  remains unfinished. In particular,
  Scope of Inventory cannot infer whether range, UID-list, empty-value, general,
  or other matching was applied when the corresponding Sequence is absent.
  Complete semantic per-type qualification also remains unfinished.
- Icon Image validation covers F.7 structure and restricted pixel metadata,
  native Pixel Data length, and palette attribute presence. It does not yet
  validate palette LUT descriptor/data consistency, displayed colors, or
  exchange with independent File-set readers.
- Unknown and retired Directory Record types are preserved, traversed, and
  reported without blocking the load. Placement rules for retired types are
  not modeled from historical editions of Table F.4-1, and unknown types are
  not round-tripped by the typed generic writer, which only emits current
  F.4-1 types. Qualify the behavior against externally generated legacy media.
- Decode File-set Descriptor content according to its declared character set;
  the ID, declaration, containment, and existence are currently preserved and
  validated without interpreting the non-DICOM text file.
- Implement File-set update semantics for additions, replacements, deletions,
  and safe offset rewriting. Current PS3.3 requires FileSetConsistencyFlag to
  be 0000H and RecordInUseFlag to be FFFFH; their former inconsistent/inactive
  values are retired and intentionally rejected.
- Decide and document whether file-set integrity validation must be mandatory
  during writing. It is currently an explicit validation step so callers can
  construct the DICOMDIR before copying all referenced files into place.
- Qualify undefined-length and externally generated Directory Record Sequences,
  non-preorder physical record layouts, retired inactive records, empty
  directories, symlink escapes, malformed cycles, and orphan records with a
  retained external corpus.
- Implement and qualify the applicable PS3.12 media formats and PS3.11 media
  storage application profiles. Current Basic DICOMDIR support is not a
  PS3.12 or application-profile conformance claim.
- Exchange generated file-sets with independent tools and representative
  devices before claiming interoperability. `DICOMFileSetWriter` is checked
  with DCMTK only: `dcmdump` reads its DICOMDIR, and `dcmmkdir` makes the
  same records of the same files.
- `DICOMFileSetWriter` limits:
  - it checks the Transfer Syntax of the General Purpose profile (PS3.11
    Annex D) and nothing else of a profile: neither the physical medium
    and its file system (PS3.12), nor the SOP Classes of a profile that
    restricts them; no other profile is known;
  - an instance outside the profile is written as it is or left out, never
    transcoded;
  - the records of the Root Directory Entity other than PATIENT (hanging
    protocols, palettes, implant templates, inventories) are not written:
    such instances are left out;
  - a Type 1 key the instance lacks is given a value (19000101, 000000, OT,
    a number in sequence) and reported; no Icon Image is made; optional
    keys are not copied;
  - patients are told apart by Patient ID, then by name when it is empty;
    two instances that disagree on the keys of their patient, study or
    series are recorded with those of the first one read;
  - an existing File-set is not added to; no File-set Descriptor is written.

## Grayscale Softcopy Presentation State made

- `DICOMPresentationState.Grayscale` writes windows, a rescale and a
  Presentation LUT Shape, not Modality, VOI or Presentation LUT tables; the
  shapes of a Display Shutter, not a Bitmap Display Shutter nor Overlay Planes;
  no Mask module, Graphic Group, compound graphic or text style.
- The rescale is one for the state (PS3.3 C.11.1): images whose frames carry
  different Pixel Value Transformation values cannot share a state made here.
- The images of a state are of one SOP Class (C.11.11): a state over images
  of several is refused, not split.

## Key Object Selection made

- A Key Object Selection over several studies is written without its
  Identical Documents Sequence (C.17.6.2).

## Advanced Blending Presentation State

- `DICOMPresentationState.AdvancedBlending` reads the inputs and steps and blends
  the colors of one pixel; it does not sample the inputs on a plane, register
  them (the Referenced Spatial Registration Sequence is given, not resolved) or
  apply a Modality LUT: the caller does. Thresholds and windows are compared
  with the values the caller gives, Modality values in DicomiX.
- PS3.3 C.11.33 does not say over which values an input without a window is
  spread: those its thresholds keep within the values of the input, else every
  value of the input. A VOI LUT given as a table, a VOI LUT Function other than
  LINEAR, a Referenced Optical Path Identifier, Time Series Blending and
  Geometry for Display are read or reported, not applied.

## Alternate representations

- DICOM JSON: private elements keep VR UN unless sent with a VR (no vendor
  dictionaries); the legacy `toJSON()` convenience output remains, distinct from
  `DICOMJSON`.
- Native DICOM Model: trailing empty Person Name components cannot be written
  (XML has one element per non-empty component), BulkData `uuid` references
  are kept as URIs, and the legacy `toXML()` output remains alongside
  `DICOMXML`.
- Define lossless conversion boundaries between binary, JSON, and XML rather
  than assuming every representation preserves every original byte choice.

## Semantic conformance beyond encoding

- NM frames by vectors (`DICOMNuclearMedicineFrames`, PS3.3 C.8.4.8): the
  angle of a projection follows Start
  Angle, Angular Step and Rotation Direction only, without Radial Position or
  Type of Detector Motion; the planes of reconstructed slices assume they
  follow row × column from the first Detector Information Item. The time of
  a DYNAMIC frame (`timing(frame:)`) counts an absent Phase Delay or Pause
  Between Frames as 0 and ignores Trigger Vector and its R-R windows of a
  gated dynamic acquisition; a time slot starts (slot − 1) × Frame Time after
  the trigger, whatever the Cardiac Framing Type (a backward-framed slot is
  not placed from the next trigger). No independent tool has been compared
  on vendor files: no public vendor NM file (DYNAMIC, GATED) was reachable
  offline, the tests use synthetic images.
- Frame on an axis (`DICOMAxisFrame`): geometry only. The two points and the
  reference direction are the caller's; no organ is found nor its axis fitted
  (no automatic reorientation of a heart), and the planes are sampled
  trilinearly by `DICOMVolume.values(on:)`, one voxel thick. Not compared with
  an independent reorientation tool.
- NM quantitation (`DICOMNuclearMedicineQuantitation`): a time slot without
  Time Slot Time takes Frame Time × Intervals Acquired, which the standard
  gives as approximate (a late slot may miss the shorter beats); a GATED TOMO
  projection gets no time when one Data Information Item covers all its
  views, and several rotations are not told apart there. The counts per second
  of a reconstruction take the counts of its slices as those of the whole
  acquisition, whatever the reconstruction did to them. The activity is that
  of the image's first frame (one mapping for all its slices), and the
  values are not themselves decayed: only the dose of the SUV is.
- SPECT SUV (`DICOMPETSUV(nuclearMedicine:)`): by body weight only; a
  Radionuclide Total Dose written in Bq rather than the MBq of PS3.3
  C.8.4.10.1.7 is not recognized; without decay correction the activity is
  taken at the start of the acquisition, its decay during the acquisition
  left out; Corrected Image is not required to hold ATTN or DECY; offsets
  from UTC are ignored. No independent tool (vendor workstation, or a
  reference implementation on public vendor quantitative SPECT) was
  reachable offline: the SUV is checked against cases worked by hand only.
- The Information Entities of an attribute
  (`DICOMIODSpecification.informationEntities(ofAttributeAt:sopClassUID:)`)
  are those of every module of the IOD that holds it, whatever the usage of
  the module and the condition of an inclusion: the modules actually present
  in an instance are not told apart, so an attribute of two modules of
  different entities has both. Composite IODs only: the normalized IODs and
  the attributes a Standard Extended SOP Class adds have no entity.
- IOD validation (PS3.3) evaluates the conditions that test attributes or
  modules, and those of the supplementary rules: 1,460 of 2,406 (61%). The
  946 others, in prose, are not evaluated, never guessed. Enumerated Values
  and Defined Terms given for one Value or under a condition are applied when
  the attribute table lists them (11 attributes); those written in another
  section, as most Values of Image Type, are not. Context Groups only when
  PS3.3 states Baseline or Defined beside the code macro. Attributes outside
  the IOD are reported in the Items of the Sequences whose Items PS3.3
  describes, whatever the conditions of the macros they include. No
  comparison with dciodvfy (dicom3tools) yet.
- PS3.16: TID 1500/1501, 2000/2002, 2010 and the CT dose report (10011) have
  builders; the projection X-ray, radiopharmaceutical and patient dose reports,
  Mammography and Chest CAD, and the ultrasound reports are read but not made.
  Other templates are written through the content tree.
- Mammography CAD (TID 4000) is read for its findings, their intent,
  certainty and geometry; the properties of TID 4005 and 4007 to 4014
  (shape, margins, calcification type and the like) are kept as written,
  codes, numbers and texts nested by depth, not interpreted one by one. Of
  TID 4022, the Original Source and the observers are kept; language and
  the rest of the observation context are not. The category of a finding
  type comes from its SNOMED CT code, or from the SNOMED RT code of older
  files for the codes of CID 6014 to 6017 (`DICOMLegacySNOMED`, after
  PS3.16 2017e); another code is sorted by the words of its meaning.
  SCOORD3D, which TID 4021 does not have but breast tomosynthesis CAD may
  write, is kept as geometry in its Frame of Reference and reported as a
  deviation; finding the slice that holds it is left to
  `DICOMImageGeometry.nearestFrame(to:in:frameOfReferenceUID:)`.
- SR template validation (`DICOMSRTemplateValidator`) checks every template
  of PS3.16 Annex A, generated from the Standard. Not evaluated: MC and UC
  conditions on values or written as prose (490 of 742; such rows are
  optional), constraints written as prose in value set cells (147 rows),
  Context Groups defined by rules, and the content of six included templates
  whose tables do not have the usual columns (TID 1604 to 1607, 1701, 5030),
  nor content nested more than 12 inclusions deep. When several rows fit an
  item, the one whose check finds fewest errors is chosen. IOD validation
  does not apply Context Groups to other attributes.
- Hanging Protocols (PS3.3 A.44) are read and written as objects, and
  matched: a definition against a study, the protocols ranked, the image
  sets selected, the display sets filtered and sorted; the standard
  palette of a display set is resolved, and the tiles of a TILED image box
  are given their order and their scroll step. Laying them out on screens
  and drawing them is left to the application; a Pseudo-Color Palette
  Instance Reference to a palette that is not a standard one is not
  resolved. Anatomic Region Modifiers are not
  compared; Body Part Examined stands for an anatomic region through a
  short table of PS3.16 Annex L codes and the code meaning; abstract prior
  codes are read by their meaning; the order of the ranking (priors that
  fit, level, criteria met, name) is the library's, PS3.4 U leaving it to
  the application. Selector values of OB, OD, OF, OL, OW and UN are
  reported, not read. The Hanging Protocol Query/Retrieve
  information models (PS3.4 U) are not offered.
- Structured Displays (PS3.3 A.33.5) are read and written as objects; their
  layout is not applied by the library. Icon Image Sequence, alternate
  content descriptions, Content Creator's Identification Code and
  Referenced Segment Number are not read nor written; a reference whose
  series is unknown is written in its box but left out of the Common
  Instance Reference Module. Defined terms other than those of the 2026d
  edition (layout types) are reported, not refused.
- Volumetric Presentation States (PS3.3 A.80) are read and written as
  objects; the library does not render them. Volumetric Graphic Annotation
  (C.11.28) and the planar Graphic Annotation, Graphic Layer and Graphic
  Group modules are counted, not read nor written. A VOI LUT Sequence of an
  input is flagged, not read. Rendered Image Reference Sequence, Alternate
  Content Description, Content Creator's Identification and the coded
  anatomy and view of Presentation View Description are not read; the
  writer leaves the anatomy and the view empty (Type 2). No independent
  implementation was found to exchange these states with.
- The view of a frame of a multi-frame breast image is read from the
  Functional Group that holds View Code Sequence, whichever macro it is,
  without checking that the IOD places it there; View Position likewise
  (`DICOMViewPosition`), else at the top level. Positioner angles are read
  the same way; the increments of a cine at the top level are taken as the
  change from frame to frame, the first frame's included. SNOMED RT codes
  of older files are known by value for the views of CID 4014 and the
  modifiers of CID 4015 (`DICOMLegacySNOMED`, the SNOMED-CT Concept ID
  column of PS3.16 2017e); other codes outside the groups by their meaning
  only.
- Ophthalmic images: the Ophthalmic Frame Location of a frame is read
  from its Functional Group, its points against the size of the image
  referenced are not checked. A thickness map is placed on its localizer by
  the corners of its Registration to Localizer Sequence only, in PIXEL
  units; without them it is not placed. The equations of the stereographic
  projection of C.8.17.11.1.1 are read as a stereographic projection of the
  sphere of the axial length centered on the image, the center pixel view
  angles as the angle a pixel covers there; the eye is taken as a sphere.
  A Two Dimensional to Three Dimensional Map is interpolated from its four
  nearest points; no area is given from a map, and a surface contour gives
  the distance along the line drawn, not the shortest on the surface.
- A Stereometric Relationship (`DICOMStereometricRelationship`) is read, not
  written, and checked against synthetic objects only. The Rows and Columns
  of the two images of a pair, which C.8.18.2.1.1 requires equal, are not
  compared: the images are not read. The center the Stereo Rotation turns
  about is taken as the middle of the image (Columns / 2, Rows / 2), which
  the Standard does not state more precisely.
- Teeth of dental images (`DICOMTooth`, `DICOMDentalAnatomy`) are read, not
  validated: a code outside CID 4018, 4019 and 4025 is read by its scheme
  when its designator names ISO 3950, FDI or the Universal system, and else
  by the English words of its Code Meaning; other notations (Palmer,
  Haderup) and supernumerary teeth in ISO 3950 are not read. The teeth a
  region and its modifiers imply are the library's reading, the Standard
  does not define it. Primary Anatomic Structure Modifier Sequence (surfaces,
  roots) is not read.
- Radiotherapy plans and records: the RT Ion Plan, brachytherapy plan and
  beams treatment record readers are checked on synthetic instances only,
  no vendor file nor independent tool. Ion wedges, blocks and compensators
  are counted, not read; Ion Tolerance Tables, Range Shifter, Lateral
  Spreading Device and Range Modulator Settings of the control points,
  Snout Position, Meterset Rate and Gantry Pitch Angle are not read.
  Brachytherapy applicators, Brachy Accessory Devices, Channel Shields and
  Brachy Referenced Dose Reference Sequence are not read; the decay of a
  source ignores offsets from UTC. The beam axis
  (`DICOMRTBeamGeometry`) ignores table top pitch and roll, gantry pitch
  and eccentric rotation, and decubitus positions. RT Brachy Treatment
  Record, RT Treatment Summary Record and the second generation RT objects
  (PS3.3 A.86 and following) are not modelled: their tree only.
- TID 2000 to HL7 CDA R2 follows the PS3.20 mapping without writing the
  PS3.20 or C-CDA template identifiers, so no conformance to those templates
  is claimed; reading a CDA keeps the section narrative only. AIM (PS3.21) is
  not supported.
- Semantic APIs read Structured Reports, waveforms, segmentations, parametric
  maps, encapsulated documents, hanging protocols, and radiotherapy objects, each checked
  against an independent tool; making them is limited to Structured Reports,
  segmentations (BINARY, FRACTIONAL, LABELMAP), parametric maps, hanging protocols, structured displays, encapsulated documents, and Secondary Capture and
  VL Photographic images from outside DICOM. Writing the others, and
  the object families not yet modelled, are Phases 6 to 8 of the
  implementation plan; the topics left out of scope are listed there.

## Network, web, and security

- Network qualification so far is pynetdicom 3.0.4 in both directions and the
  loopback tests; DCMTK and dcm4che peers, and fuzzing of live associations,
  remain to do.
- Extended Negotiation (D.3.3.5) and SOP Class Common Extended Negotiation
  (D.3.3.6) items are carried but no service interprets them.
- C-GET sends its sub-operations on the requesting association, so it is
  limited to the presentation contexts negotiated there (at most 128); C-MOVE
  and `DcmStore` split theirs into several associations.
- The `DcmServer` archive keeps its instance index in memory (rebuilt from
  the files at start-up) and matches the attributes of PS3.4 C.6 key tables
  only; it is a tool, not a PACS. No database adapter exists yet: they are
  planned as separate packages.
- The memory and file indexes ignore query conditions and let the services
  filter every document of a collection.
- Matching is done on instances: a query reads (and an index decodes) every
  instance that may match, before its entities are grouped, even for the first
  C-FIND response. A page of QIDO-RS reads the entities of the page alone only
  for studies, series and instances, whose conditions are UIDs, from an index
  that lists entities and whose instances each hold one value of those UIDs;
  a condition on another attribute (a name, a date, a modality) and the
  patient level read every candidate. Only the counts of the entities are read
  apart, and only for studies and series by an index that summarizes them
  (patients are counted from their instances).
- C-MOVE reads its first 32 instances before it opens its first association,
  to propose their presentation contexts; an instance read later whose
  contexts that association lacks waits for the associations opened after the
  others are sent, so the instances do not always leave in the order the
  service yields them.
- Modality Worklist: the extended negotiation of fuzzy person-name
  matching and timezone query adjustment is not accepted (names already
  match without regard to case and accents), and Timezone Offset From UTC
  is not used to adjust queries.
- Modality Performed Procedure Step: the conditional (1C, 2C) requirements
  of Table F.7.2-1 and the Code Sequence macros are not checked, the
  Deleted event is never sent, and a step does not update the Modality
  Worklist (PS3.4 F.7.2.1.2 makes it optional).
- Instance Availability Notification: `DcmServer` notifies ONLINE instances
  only, without Referenced Performed Procedure Steps, and keeps pending
  notifications in memory (lost if it stops before the delay).
- Application Event Logging: procedural events are checked for a CONTAINER
  with content, not against TID 3001; they are kept as received, and no
  Procedure Log instance is made from them. Synchronization Frame of
  Reference UIDs are not compared (no B101H).
- UPS (PS3.4 CC) retains final instances indefinitely; releasing the last
  deletion lock does not delete the instance. Events have no durable retry
  queue. Subscription management assumes one owning service per index;
  the index's per-document versioning protects concurrent UPS claims/updates,
  but does not make global subscription fan-out a cross-document transaction.
  Conditional requirements needing external task, patient, performer, or
  referenced frame/segment knowledge remain the application's responsibility;
  code scheme ambiguity and clinical suitability are not inferred.
  UPS-RS uses the same state machine and retention policy.
- DIMSE-N is generic: Print Management behavior is not built in yet.
  Storage Commitment's optional
  Storage Media File-Set attributes are carried but not interpreted, and
  duplicate Transaction UIDs are left to the service.
- A Storage Commitment result that cannot be delivered is retried by
  `DICOMStorageCommitmentOutbox`; `DcmServer` keeps the pending results in
  memory, so they are lost if it stops.
- WADO-URI (PS3.18 9): a multi-frame image has no default rendering (no
  animated GIF or video): it is returned as `application/dicom` unless
  `frameNumber` names a frame. `anonymize`, `presentationUID`, and
  `presentationSeriesUID` are refused with 501; `annotation` and `charset`
  are ignored; `windowCenter` and `windowWidth` apply a linear window only.
  The service is not described in the WADL of Retrieve Capabilities, and the
  user agent has not been checked against an independent origin server.
- DICOMweb (PS3.18): Studies and Worklist (UPS-RS) origin services are implemented.
  UPS-RS has JSON/XML HTTP operations and WebSocket Event reports, but no
  dedicated client SDK or replay queue. The native WebSocket server requires
  macOS 13/iOS 16 or Linux; earlier Apple targets retain the existing HTTP server.
  Matching extensions and character set transcoding/negotiation remain limited
  as described in <doc:UPSREST>. Still missing:
  - the Non-Patient Instance, Storage Commitment, MWL, and MPPS services;
  - STOW-RS of metadata with separate Bulk Data, and of compressed images
    supplied as image/jpeg or other Bulk Data media types (10.5.2);
  - the study, series, and instance Bulk Data resources: metadata references
    only Pixel Data, through the Pixel Data resource, and keeps other binary
    values inline;
  - a status for a frame that fails to decode while uncompressed frames are
    streamed: the frames resource checks the limits and the decoder before
    its 200 status, but decodes each frame as it is sent, so a corrupt frame
    ends the response early instead of being reported;
  - rendered image/gif (required for REST origin servers), video, and the
    MPR and 3D volume resources; burned-in annotations and ICC profiles are
    answered with 299 Warnings;
  - character set transcoding (Accept-Charset, the charset parameter), fuzzy,
    empty-value, and multiple-value matching, Prior Record Key paging, HTTP
    Range, HTTP/2, and authentication or access control;
  - the search matches only the attributes the archive indexes; others are
    returned empty;
  - the HTTP trace of the user agent lacks the Host and framing header
    fields AsyncHTTPClient adds, and the end of a response stream its caller
    stops reading; UPS event notifications over WebSocket are not traced.
- Messages: the DICOMDIR findings on the container, the record graph, the
  record types, the Type 1 and Type 2 keys, and the referenced files are
  templates of `DICOMDiagnosticTemplate`; those on Icon Images, coded entries,
  SOP Instance Reference Items, and the Scope of Inventory are still carried
  verbatim, in English.
- TLS: BoringSSL has no CCM suites, so a server does not offer every suite B.13
  lists (TLS_ECDHE_ECDSA_WITH_AES_*_CCM*, TLS_AES_128_CCM*_SHA256), nor the
  optional Camellia and DHE ones. Certificate key sizes and signature hashes
  are not checked beyond BoringSSL's own rules, and revocation (CRL, OCSP) is
  not checked.
- Encrypted attributes: no Triple-DES content encryption, key agreement, or
  symmetric key-encryption keys.
- Digital Signatures: certified timestamps are reported, not verified;
  certificates are evaluated against the system trust settings on Apple
  platforms only, without fetching intermediate certificates or checking
  revocation lists; the profile a signature meets is inferred from the data
  set (who signed, which tells Creator from Authorization RSA, is not known);
  a MAC mismatch does not say which signed Data Element changed.
- Audit: messages are sent, not received; a collector that cannot be reached
  loses the messages, which are logged as errors.
- De-identification does not inspect Pixel Data (burned-in annotations) nor
  clean free text by itself: the Clean options need a cleaner from the
  application.

## Cross-platform implementation

- Image rendering and PNG export are portable, encapsulated frames included.
- GitLab CI currently qualifies the official Swift 6.2 Linux image, plus macOS
  and an iOS Simulator (newest installed runtime) on the `swift` macOS runner.
  Physical iOS devices, the minimum declared iOS 13 runtime, and other Apple
  platforms are not exercised. Additional
  Linux distributions, architectures, Swift releases, and libc variants are
  not yet part of the tested platform matrix.
- The package uses Swift tools 6.2 in Swift 5 language mode. Strict
  Swift 6 concurrency checking currently reports NIO pipeline `Sendable`
  diagnostics that would become errors in Swift 6 language mode; that migration
  remains a separate release gate.
- The versioned corpus is synthetic: files written by pydicom and DCMTK, not
  by modalities. It covers the main transfer syntaxes and pixel layouts, but
  not vendor private attributes or the defects of real devices, and remains no
  substitute for exchange with independent DICOM toolkits.

## Completion rule

The target is broad coverage of the standard, but claims remain capability
specific. This register is complete only when each applicable item is either
implemented and qualified or explicitly documented as out of product scope
with a reason. A passing parser test alone never closes an item.

### Query/Retrieve extensions

Negotiated relational and temporal/fuzzy matching, Composite Instance Root,
Retrieve Without Bulk Data, and Relevant Patient Information are implemented
within the scope in <doc:QueryRetrieveExtensions>. Classic/enhanced CT/MR/PET
views and native/independently compressed FRAME extraction are implemented.
<doc:EnhancedMultiFrameConversion> declares the supported representation profile:
no general overlay/curve-to-GSPS conversion, encrypted attribute conversion,
ambiguous coordinate/by-reference SR expansion, unsupported video extraction,
or invention of unrecoverable mandatory acquisition metadata. Conversion is
atomic and rebuilds the view for each request: of the patients a literal Patient ID
or Study Instance UID of the identifier selects, else of the complete catalogue
(Composite Instance Root requests, queries by other keys); an instance that
references one of another patient is not rewritten when only its own patient is
converted.
Empty and Multiple Value Matching are declined. Patient information providers
remain responsible for full PS3.16 template and clinical content qualification.
No external archive or CI result is implied by local loopback evidence.

### Mask subtraction

REV_TID subtracts the frame TID Offset frames after each frame, the reading of
"reversed" Time Interval Differencing that DcmSwift takes. A shift limited to a
region (Vertices of the Region of Region Pixel Shift Sequence) is reported and
the shift of the whole frame applied. The subtraction is made on the values
the caller gives: Pixel Intensity Relationship is not converted to a
logarithmic scale, and the XA/XRF presentation state written leaves out Pixel
Intensity Relationship LUT Sequence (C.11.19, Type 1C when the frames are not
LOG), which it would only fill with a conversion it does not make. Mask
Visibility Percentage is that of the first Frame Display item that holds the
frame; Display Filter Percentage, Skip Frame Range Flag and the Frame Display
Shutter Sequence items after the first are read or written as is, not
applied.

### Synchronization and acquisition times

Instances are placed on one clock by their dates: Acquisition DateTime, else
Content Date and Time, else Acquisition Date and Time, with the offset they
carry or Timezone Offset From UTC, else as UTC; two undated instances, or two
whose clocks are not synchronized (Acquisition Time Synchronized N), are not
aligned by their dates. `DICOMWaveformAlignment` then aligns them by the
trigger: Trigger Time (0018,1060) is taken from the trigger to the first frame,
and a Frame Time Vector without Trigger Time as counted from the trigger; the
Nominal Cardiac Trigger Delay Time of each frame of an enhanced image is not
read. Without Trigger Time Offset (0018,1069), the trigger of the waveform is
its first R wave, which is wrong when the waveform starts beats before the
cine. Frame Delay is counted from Content Time as C.7.6.5 says; without
Content Time, from the reference. An R wave is recognized by its code (MDC
10:576 of CID 3335, its context-free form 655936, DCM 109043 of CID 3339,
MDC_ECG_WAVC_RWAVE) or a meaning starting with R wave or R peak; Hemodynamic
Annotations (CID 3337, such as Beat detected) are not taken as R waves.
`DICOMRWaveDetector` places a trigger, it does not analyse a rhythm: no
band-pass filter, a fixed threshold at 30 % of the 98th percentile of the
integrated slope, no search back for missed beats; pacing spikes and large
T waves can be taken for R waves.

### MR Spectroscopy

`DICOMSpectroscopy` places the transmitter frequency at point ⌊N/2⌋ of a
spectrum, the customary reading, which C.8.14 does not state; the chemical
shift there is Chemical Shift Reference. First Order Phase Correction Angle,
water referenced phase and the apodization or zero filling written are read as
attributes, not applied or undone. Two-dimensional spectra are read row by row
of their points; their evolution axis is neither transformed nor placed on a
frequency axis. The direct transform used for a number of points that is not a
power of two costs N² operations. No vendor file nor independent reader has
been compared.

The processing of `processedSpectrum` is for display: apodization is
exponential only (no Gaussian), the first point of a zero filled decay is not
halved, the baseline is a constant offset (no polynomial nor spline), and no
phase is found automatically. `measurePeak` integrates a window of shifts on
the real part: no line fitting, overlapping lines share their tails, a doublet
is measured at its highest line, and the noise is taken at both ends of the
spectrum whatever they hold. Areas, heights and their ratios are relative
values in the units of the data: no concentration, no water reference, no
relaxation correction.

### Video streams

`DICOMVideoStream` reads the stream, it does not decode it. The display order
of H.264 pictures is derived for the three picture order count types, with
memory_management_control_operation 5; a picture whose slice header cannot be
read keeps its decoding order. A picture is split from the next by its first
slice (first_mb_in_slice or first_slice_segment_in_pic_flag set), which
arbitrary slice order would defeat, and redundant coded pictures are taken as
pictures. Two H.264 field pictures of opposite parity and the same frame_num
are one access unit, a frame for the platform decoder, which weaves them;
they are not shown as two pictures (bob), and HEVC field coding
(field_seq_flag) is not recognized. Decoding starts at IDR and BLA pictures,
at H.264 recovery points whose recovery_frame_cnt is 0 and at HEVC CRA
pictures; a gradual decoding refresh (recovery_frame_cnt above 0) and a
non-IDR I picture without recovery point SEI are not entry points. The
non-base views of MVC (Stereo High, .106) are reported by their view_id and
left in the stream. The profile checked against the
Transfer Syntax is profile_idc: the constraint flags are not read, so a
Baseline stream that is not Constrained Baseline passes under High Profile.

`DICOMMPEG2Decoder` decodes the frame pictures of the Main Profile: field
pictures (picture_structure 1 or 2), dual-prime prediction, MPEG-1 streams
and chroma formats other than 4:2:0 are refused with their reason. Interlaced
frames are given as decoded, their fields woven. A quantiser matrix loaded by
a picture before the entry point decoding starts from is not known to the
pictures after it. Every I picture after the first is taken as an entry
point for the pictures shown from it; the B pictures of an open GOP shown
before it are decoded from the entry point before. Chroma is repeated over
its four luma samples, not interpolated. The decoder is qualified against a
test encoder written for it, no independent MPEG-2 encoder being available
offline.

### Whole slide microscopy

`DICOMSlideImage` and `DICOMSlidePyramid` read the tiling and the levels of a
slide; pyramids are not made. A level split by Concatenation (Concatenation
UID, Concatenation Frame Offset Number) is not reassembled: each part is read
as an image of its own from its first frame, so the TILED_FULL tiles of the
parts after the first are misplaced. Images of one size are joined as one
level, for focal planes or optical paths written apart. The
ICC Profile of an optical path is not applied by the tile reader. TILED_FULL
focal planes without a shared Z offset are numbered, not placed in
micrometers. Tiling has been checked on synthetic files only, not yet
against wsidicom or highdicom on vendor slides.

### Microscopy Bulk Simple Annotations

`DICOMBulkAnnotations` reads the annotations; they are not made. Z planes,
Common ZCoordinate Value and the optical paths a group applies to are read but
not used to choose what is shown. 3D coordinates are placed with the Total
Pixel Matrix Origin taken as the top left corner of the matrix (2D coordinate
0, 0), and with the orientation and spacing of the largest level only. 2D
coordinates whose referenced image is not among the images of the slide are
not placed. Reading has been checked on synthetic objects only, not yet
against highdicom.
