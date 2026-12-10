# DcmSwift DICOM Conformance Statement (working draft)

Edition: DICOM 2026d  
Implementation: DcmSwift 2.0 development branch  
Status: incomplete implementation statement; not a claim of full DICOM
conformance

All deliberately deferred gaps are tracked in the
[limitations register](DeferredLimitations.md); they are not implied to be
covered by broader structural claims in this document.

## Implementation model

DcmSwift is a Swift library with command-line examples. It currently provides
an in-memory Data Set model, Part 10 file parsing/writing, partial encapsulated
Pixel Data preservation, and an experimental DICOM Upper Layer/DIMSE stack.

The PS3.6 registry bundled at runtime contains 5,303 data-element entries and
1,990 UID entries generated from the 2026d DocBook source. Command-set elements
are temporarily supplied by the legacy embedded registry because they are
defined by PS3.7 rather than the PS3.6 data-element registry.

## File and Data Set support

### Part 10 files and Transfer Syntaxes

| Capability | Current status |
| --- | --- |
| Part 10 preamble and `DICM` prefix | Read and write |
| File Meta Information | <ul><li>Read and write</li><li>Group length recalculated and SOP/Transfer Syntax identity consistency validated</li></ul> |
| Implicit VR Little Endian | Structural read and write |
| Explicit VR Little Endian | Structural read and write |
| Explicit VR Big Endian (retired) | Structural read and write for interoperability |
| Deflated Explicit VR Little Endian | <ul><li>Part 10 read/write using raw RFC 1951 Deflate</li><li>Decompressed size is bounded</li><li>Negotiated on DIMSE associations; network data sets inflated and deflated in memory</li></ul> |

### Data elements

| Capability | Current status |
| --- | --- |
| Unknown/private elements | <ul><li>Unknown implicit values preserved as UN</li><li>Private creator blocks resolved within each Data Set scope</li><li><code>DICOMPrivateDictionary</code>: 9,020 Private Data Elements of 427 Private Creators named and typed by (creator, group, low byte), from GDCM (through pydicom) and DCMTK; none normative, each names its source</li><li>In Implicit VR, a private element of a known creator takes the VR of the dictionary; in Explicit VR it stays as written and <code>privateDefinition</code> gives the definition</li><li>Vendor blocks: <code>SiemensCSAHeader</code> (SV10 and the older layout, with the ASCCONV protocol) and <code>GEProtocolDataBlock</code>, through <code>DICOMPrivateBlock</code>; formats not published by the vendors, read as nibabel, GDCM and dcm2niix describe them</li><li><code>DICOMDiffusionBValue</code>: Diffusion b-value (0018,9087, PS3.3 C.8.13.5.9) first, then B_value (0019,xx0C) of SIEMENS MR HEADER, (0043,xx39) of GEMS_PARM_01 less its multiple of 10⁹, Diffusion B-Factor (2001,xx03) of Philips Imaging DD 001, then the <code>ep_b&lt;N&gt;</code> of a Siemens Sequence Name; the source is returned with the value</li></ul> |
| Private Transfer Syntax and deviant File Meta Information | <ul><li>GE private syntax <code>1.2.840.113619.5.2</code> (Data Set in Implicit VR Little Endian, Pixel Data in Big Endian): read, its Pixel Data decoded and converted to a standard syntax; not written, not negotiated</li><li>16-bit cells are swapped; 8-bit samples are read in their stored order</li><li>A File Meta Information encoded in Implicit VR is read, and reported (PS3.10 7.1)</li></ul> |
| Defined/undefined-length sequences | <ul><li>Read and write</li><li>Item tags, boundaries, delimiters, nesting depth, and resource limits validated</li></ul> |
| Specific Character Set | <ul><li>All PS3.3 2026d Defined Terms (Tables C.12-2 to C.12-5), including ISO 2022 Code Extensions, GB18030-2022, and GBK</li><li>Nested inheritance and local override</li></ul> |
| Text and Person Name values | <ul><li>Typed multi-valued character-string read/write</li><li>PN alphabetic, ideographic, and phonetic groups with five named components</li><li>Interior empty Values, groups, and components preserved</li></ul> |
| Fixed-width numeric VR values | Scalar and multi-valued signed/unsigned integer and floating-point read/write with dictionary VM validation |
| Lazy Bulk Data | Opt-in file-backed references and bounded reads for defined-length binary VRs and encapsulated Pixel Data Items |
| Data Set comparison | <ul><li><code>DICOMDataSetComparison</code>: attributes paired by tag at each level, File Meta Information included or not; Sequence Items paired by position</li><li>Added and removed attributes and Items; VR and Value changes, character strings as decoded with the Specific Character Set, other Values as Little Endian bytes</li><li>An attribute repeated at one level paired by occurrence; encapsulated Pixel Data compared as its fragments</li></ul> |
| Binary comparison | <ul><li><code>DICOMBinaryComparison</code>: each file cut into blocks (preamble, DICM, elements, Sequence and Item headers, delimitation items, fragments, unparsed bytes), paired by their path of tags and Item indexes</li><li>The longest run of pairs in the same order stays in place, the others are moved; blocks of one file only are inserted or removed</li><li>Each pair compared byte for byte, header (tag, VR, length) apart from value; bytes equal, modified, inserted, and removed</li></ul> |

### Pixel Data

| Capability | Current status |
| --- | --- |
| Encapsulated Pixel Data | <ul><li>Frame assembly from the Extended Offset Table, the Basic Offset Table, or the Fragment layout (PS3.5 A.4, PS3.3 C.7.6.3.1.8)</li><li>JPEG 2000 Part 2 multi-frame images decoded by component collection, each starting a Fragment (PS3.5 A.4.4)</li><li>Built-in codecs are listed below; other syntaxes are preserved and decodable only through registered codecs</li></ul> |
| Video streams | <ul><li><code>DICOMVideoStream</code>: the Fragments of an MPEG-2 (PS3.5 8.2.5), MPEG-4 AVC/H.264 (8.2.6) or HEVC/H.265 (8.2.7) Pixel Data concatenated as one elementary stream, fragmentable or not; Frame Time, else Cine Rate</li><li>H.264 and HEVC: NAL units of the Annex B byte stream, access units in decoding order (H.264 7.4.1.2.3, H.265 7.4.2.4.4), IDR and BLA pictures as random access points, H.264 recovery points (D.2.8, recovery_frame_cnt 0) and HEVC CRA pictures as entry points for the pictures shown from them, picture order count (H.264 8.2.1 types 0, 1 and 2 with memory_management_control_operation 5, H.265 8.3.1) and display order, H.264 field pairs as one access unit, interlacing and MBAFF of the sequence parameter set, the view_id of MVC non-base views, the parameter sets in effect, the size, profile, level, chroma format and bit depth of the sequence parameter set</li><li>MPEG-2: size, profile and level of the sequence header and its extension, interlacing (progressive_sequence 0); each picture an access unit with the headers before it, in display order (I and P pictures after the B pictures that follow them), I pictures as entry points</li><li>Deviations reported, not refused, as <code>DICOMVideoStream.Deviation</code>: several Fragments where one is required, a Photometric Interpretation other than YBR_PARTIAL_420, no picture found, a picture count other than Number of Frames, a size other than Rows and Columns, a profile or level beyond those of the Transfer Syntax (MPEG-2 Main Profile at Main or High Level, Simple accepted; H.264 High Profile at Level 4.1 or 4.2, Constrained Baseline and Main accepted, Stereo High under .106; HEVC Main or Main 10 Profile at Level 5.1)</li><li>H.264 and HEVC pictures are not decoded: a platform decoder decodes the access units</li></ul> |
| MPEG-2 video decoding | <ul><li><code>DICOMMPEG2Decoder</code>: ISO/IEC 13818-2 Main Profile (PS3.5 8.2.5, MP@ML and MP@HL), in Swift, written from the standard</li><li>4:2:0 frame pictures, I, P and B; Tables B-1 to B-15; intra DC precision 8 to 11 bits; zigzag and alternate scans; linear and non-linear quantiser scales; default and loaded quantiser matrices (sequence header, quant matrix extension); inverse quantisation, saturation and mismatch control (7.4); separable inverse DCT in single precision (7.5)</li><li>Frame and field DCT; frame and field motion compensation in frame pictures, at half sample, forward, backward and averaged (7.6); skipped macroblocks; concealment motion vectors read</li><li>Pictures to RGB by the YCbCr of partial range (PS3.3 C.7.6.3.1.2), BT.601 unless the sequence display extension says BT.709; chroma repeated over its four luma samples</li><li>Refused with their reason: field pictures, dual-prime prediction, MPEG-1 streams, chroma formats other than 4:2:0</li></ul> |
| Native uncompressed Pixel Data | <ul><li>Stored values for 1 to 32 bits allocated, any High Bit, signed or unsigned, planar configurations, YBR_FULL_422 chroma, multi-frame (unpadded 1-bit frames), Float/Double Float Pixel Data, Big Endian</li><li>Rendering through the PS3.3 C.11 grayscale pipeline (Modality LUT or rescale, VOI LUT or LINEAR/LINEAR_EXACT/SIGMOID window, MONOCHROME1) with Functional Group precedence</li><li>RGB, YBR_FULL, YBR_FULL_422, and Palette Color (including segmented) to 8-bit RGB</li><li>Portable PNG export</li></ul> |
| Image plane and slice order | <ul><li><code>DICOMImagePlane</code>: Image Position and Orientation (Patient), normal, position along a direction (PS3.3 C.7.6.2.1.1)</li><li><code>DICOMSliceOrder</code>: slices ordered along the normal, else by Instance Number, else by SOP Instance UID compared as numbers; missing planes, mixed orientations, duplicate positions and uneven spacing reported, not corrected; gaps that differ by more than 0.01 mm are uneven only when a slice lies farther from where an even spacing puts it than 0.01 mm and than a hundredth of that spacing (positions written rounded are a regular stack)</li></ul> |
| Pixel calibration | <ul><li><code>DICOMPixelCalibration</code>: row and column spacing in millimeters and their source, the most specific first: Pixel Spacing (top level or Pixel Measures functional group, per frame then shared) with Pixel Spacing Calibration Type; Imager Pixel Spacing divided by Estimated Radiographic Magnification Factor when given; Nominal Scanned Pixel Spacing; ultrasound regions in centimeters, each bounded to its pixels (PS3.3 10.7.1.3, C.7.6.2.1.1, C.8.11.4.1.1, C.8.5.5.1)</li><li>Lengths of anisotropic pixels and areas; no calibration is a result, not an error</li></ul> |
| Color palettes | <ul><li><code>DICOMColorPalette</code>: Hot Iron, PET, Hot Metal Blue, PET 20 Step (normal LUT data) and Spring, Summer, Fall, Winter (segmented LUT data) from the tables of PS3.6 annex B, by SOP Instance UID; the Supplemental Palette Color Lookup Table of a grayscale image, normal or segmented, 8 or 16 bits (PS3.3 C.7.9, C.8.16.2.1.1)</li><li><code>init(paletteInstance:)</code>: the Palette Color Lookup Table of a Color Palette Storage instance (PS3.3 A.58, C.7.9); one of annex B by its SOP Instance UID keeps that source, another is its SOP Instance UID and Content Label</li><li><code>DICOMRenderingOptions.palette</code> colors the output of the VOI, 0 to 255 as the index; <code>inverts</code> inverts it after the polarity of MONOCHROME1; color images are left as they are</li><li>Linear segments round halves away from zero; PS3.3 C.7.9.2 does not fix the rounding</li><li>A palette of the caller's own, 256 entries of each channel (<code>init(red:green:blue:)</code>, source <code>custom</code>): a palette of practice, outside the standard</li><li><code>DICOMSupplementalPalette</code> and <code>DICOMPixelPresentation</code>: the Supplemental Palette Color Lookup Table (PS3.3 C.7.6.19) applied as C.8.16.2.1.1 says, stored values from its first value mapped as its colors (past the table, the last entry), those below through the grayscale pipeline, where the Pixel Presentation (0008,9205) of the frame (its Frame Type macro, then the image) is COLOR or MIXED</li><li><code>DICOMEnhancedPalette</code>: the Enhanced Palette Color Lookup Table Module (C.7.6.23), Data Frame Assignment (PRIMARY_PVALUES, PRIMARY_SINGLE, SECONDARY_SINGLE, SECONDARY_HIGH and SECONDARY_LOW concatenated), Bits Mapped to Color Lookup Table, RGB LUT Transfer Function EQUAL_RGB or TABLE, Alpha LUT Transfer Function NONE, IDENTITY or TABLE, Blending LUT 1 and 2 (CONSTANT, ONE_MINUS, ALPHA_1, ALPHA_2, TABLE), the weighted sum clamped to 0 to 1 (C.7.6.23.1 to .4)</li><li><code>DICOMRenderingOptions.showsImageColors</code>, on by default, renders these colors; off, the frames stay gray</li></ul> |
| Image geometry | <ul><li><code>DICOMImageGeometry</code>: plane, size and Pixel Spacing of a frame, from its Plane Position, Plane Orientation and Pixel Measures functional groups (per frame, then shared) or the Image Plane Module, with its Frame of Reference UID (PS3.3 C.7.6.2, C.7.4.1)</li><li>Patient position of a pixel by equation C.7.6.2.1-1, and the pixel and distance of a patient point, row and column cosines not assumed orthogonal</li><li>Reference line: the segment where two non-parallel images of one Frame of Reference cross, clipped to both, in the pixels of the first; none across two Frames of Reference</li><li>Edge labels from the LPS letters L/R, P/A, H/F (C.7.6.1.1.1), components under 0.25 left out</li></ul> |
| Volumes | <ul><li><code>DICOMVolume</code>: the Modality values of a regular stack (PS3.3 C.7.6.2), in the order of <code>DICOMSliceOrder</code>; refused with its reason when the order reports an issue, when a slice lacks a plane or Pixel Spacing or differs in size or spacing, when slices shift sideways (gantry tilt, over 0.1°), or above a memory limit (1 GiB by default)</li><li>Sections along the three axes of the stack, each with its geometry: the slices, and the planes through a row or a column of every slice, the last slice at the top; one row a slice as stored, or rows interpolated linearly to the spacing of the section, marked as such</li><li>No oblique planes, no MIP</li><li><code>slab(_:at:count:projection:isotropic:)</code>: a thick section, each value the maximum (MIP), the minimum (MinIP) or the mean of the voxels crossed over a number of sections, projected as stored then interpolated between the slices; not defined by the standard</li><li><code>values(on:step:)</code> and <code>value(at:)</code>: the values on any image plane, or at a point of the patient, interpolated between the eight voxels around (trilinear), nan or nil outside the volume; that the plane is of the same Frame of Reference (PS3.3 C.7.4.1) is for the caller to check, no registration is applied</li></ul> |
| PET SUV | <ul><li><code>DICOMPETSUV</code>: SUV by body weight of a PET image (PS3.3 C.8.9.1, C.8.9.2, C.8.9.4), the Bq/ml times the Patient's Weight in grams over the Radionuclide Total Dose decayed, for Decay Correction START, from the radiopharmaceutical start to the Series Date and Time, and not decayed for ADMIN</li><li>Refused, with the entry named: Units other than BQML, Corrected Image without ATTN or DECY, Decay Correction NONE or absent, a weight, dose, half life or time absent or unusable, a start after the series</li><li><code>DICOMPETSUV(nuclearMedicine:)</code>, for a quantitative SPECT (PS3.3 C.8.4.10): Radionuclide Total Dose in MBq; Decay Correction ADMIN not decayed, START, NONE or absent decayed from the radiopharmaceutical start to Decay Correction DateTime (0018,9701), else Acquisition DateTime, else Acquisition Date and Time, else Series Date and Time, the keyword used kept in <code>reference</code>; refused for another Decay Correction, a weight, dose, half life or time absent or unusable, a start after that time</li><li>No SUV by lean body mass or body surface area; no vendor private attributes; the acquisition time of a frame is not used; offsets from UTC are ignored</li></ul> |
| Pixel aspect | <ul><li><code>DICOMPixelAspect</code>: the vertical and horizontal sizes of a pixel, from the first calibration that applies to the whole image (Pixel Spacing, Imager Pixel Spacing, Nominal Scanned Pixel Spacing; PS3.3 10.7.1.3), else Pixel Aspect Ratio (0028,0034, C.7.6.3.1.7), else square</li><li>A Pixel Aspect Ratio that is not two positive numbers is reported and not used; ultrasound regions, which calibrate only their pixels, do not give the shape</li></ul> |
| Overlay planes | <ul><li><code>DICOMOverlayPlane</code>: each plane of the groups 6000 to 601E (PS3.3 C.9.2): size, origin, type (G or R), subtype, label and description, one bit a pixel from Overlay Data (60xx,3000), least significant bit first</li><li>Multi-frame Overlay (C.9.3): Number of Frames in Overlay and Image Frame Origin give the frame of the image each frame of the plane lies on</li><li>The retired form, a bit of each sample of the Pixel Data above Bits Stored, is read and reported</li><li>A plane without a size, without data, with data shorter than its size or with an unknown type is read as far as it goes, each deviation reported</li><li>The planes are read, not drawn: rendering does not apply them</li></ul> |
| Mask subtraction and frame times | <ul><li><code>DICOMMaskSubtraction</code>: the Mask module (PS3.3 C.7.6.10): Mask Operation AVG_SUB, TID, REV_TID, Applicable Frame Range, Mask Frame Numbers, Contrast Frame Averaging, Mask Sub-pixel Shift, TID Offset, Recommended Viewing Mode; the mask and contrast frames of each frame and their subtraction with a sub-pixel shift; Mask Sub-pixel Shift read and written as the standard orders it (C.7.6.10.1.2: row offset first, positive down, then column offset, positive toward the left), kept as a move of the mask to the right and down</li><li>Enhanced XA/XRF (#363): Subtraction Item ID of each item and the Frame Pixel Shift macro of each frame (C.7.6.16.2.14), per frame or shared, which prevails over the shift of the item; Frame Display Sequence of the XA/XRF Multi-frame Presentation module (C.8.19.7): trims, Recommended Viewing Mode, Mask Visibility Percentage, applied as Psub = Pcontrast - (1 - X/100) Pmask (C.8.19.7.1.1), Recommended Display Frame Rate in Float</li><li><code>presentationState(of:subtracted:shift:visibility:frameRate:…)</code> (#363): an XA/XRF Grayscale Softcopy Presentation State (A.33.6) of the image, a new instance of its study: XA/XRF Presentation State Mask (C.11.19: each item that applies to a frame, its Pixel Shift Sequence by runs of frames of one shift, over the whole frame), XA/XRF Presentation State Presentation (C.11.21: SUB or NAT, Mask Visibility Percentage, frame rate), the whole image as Displayed Area, Presentation LUT Shape IDENTITY (INVERSE for a MONOCHROME1 image), General and Enhanced General Equipment; read back by <code>DICOMMaskSubtraction(dataSet:frameCount:)</code> with the shifts of its ranges and the items restricted to an image by their Referenced Image Sequence</li><li><code>DICOMFrameTimes</code>: the intervals of a cine from Frame Time Vector or Frame Time (C.7.6.5)</li></ul> |
| Synchronization and acquisition times | <ul><li><code>DICOMSynchronization</code>: the Synchronization module (PS3.3 C.7.4.2): Synchronization Frame of Reference UID, Synchronization Trigger, Trigger Source or Type, Synchronization Channel, Acquisition Time Synchronized, Time Source, Time Distribution Protocol</li><li>The reference of an instance: Acquisition DateTime, else Content Date and Time, else Acquisition Date and Time, placed by its offset or Timezone Offset From UTC; the seconds between two instances</li><li><code>DICOMFrameTimeline</code>: the start of each frame from Frame Acquisition DateTime or Frame Reference DateTime of each frame (C.7.6.16.2.2), else from Content Time plus Frame Delay and Frame Time Vector, Frame Time, or Cine Rate (C.7.6.5); Actual Frame Duration, Frame Acquisition Duration and Trigger Time; the frame shown at an instant</li><li>Waveforms (C.10.9): the time of each sample from Multiplex Group Time Offset, Sampling Frequency, and Channel Time Skew or Channel Sample Skew; Trigger Time Offset; Waveform Annotations that mark R waves, by code (MDC 10:576 of CID 3335, DCM 109043 of CID 3339, MDC_ECG_WAVC_RWAVE) or by meaning</li><li><code>DICOMWaveformAlignment</code>: a cine and a waveform placed by their dates, else, when either is not dated, a clock is not synchronized, or the frames fall outside the waveform, by the trigger: the first frame less Trigger Time (or the first frame of a Frame Time Vector), against the first sample less Trigger Time Offset, else the first R wave of the trigger channel (Synchronization Channel, else lead II, else the first in volts)</li><li><code>DICOMRWaveDetector</code>: R waves found in a lead by its slope squared and integrated (after Pan and Tompkins), either polarity, 200 ms apart; the frame whose start is nearest to an instant</li></ul> |
| Patient Orientation and laterality | <ul><li><code>DICOMPatientOrientation</code>: Patient Orientation (PS3.3 C.7.6.1.1.1) of an image or of a frame (Patient Orientation in Frame, C.7.6.16.2.15), the letters of the edges of a projection image</li><li><code>DICOMLaterality</code>: Frame Laterality (C.7.6.16.2.8), else Image Laterality, else the Laterality of the series</li></ul> |
| Mammography views and presentation intent | <ul><li><code>DICOMMammographyView</code>: the view of View Code Sequence (PS3.3 C.8.11.7) among CID 4014 by its SNOMED CT code, the SNOMED RT code of older files (<code>DICOMLegacySNOMED</code>, after PS3.16 2017e), else its meaning; the modifiers of the View Modifier Code Sequence nested in it (CID 4015), by their SNOMED CT or SNOMED RT code, else their meaning; View Position when the code is missing, of the frame when a Functional Group holds it (<code>DICOMViewPosition</code>); the ACR abbreviation (“RMLO”, “LCC SPOT MAG”); a missing code, a code outside its context group, a View Position that says another view, a code value that its Code Meaning and View Position both contradict (the view they agree on read, <code>source</code> <code>.viewCodeMeaning</code>), a missing laterality and Image Laterality against the Laterality of the series reported, the view still read</li><li>In a multi-frame breast image (Breast Tomosynthesis, PS3.3 A.84; Breast Projection X-Ray, A.86), the View Code Sequence a Functional Group of the frame holds, else the shared Functional Groups, else the top level, and where it was read (<code>viewCodeSource</code>); <code>DICOMFunctionalGroups.macro(holding:frame:)</code> finds the macro of a frame that holds an attribute, whichever macro it is</li><li><code>DICOMPositionerAngles</code>: Positioner Primary and Secondary Angle (0018,1510), (0018,1511) of each frame, from the Functional Group that holds them, else from the top level with the Positioner Primary and Secondary Angle Increments (0018,1520), (0018,1521) added up to the frame</li><li><code>DICOMPresentationIntent</code>: For Presentation or For Processing from Presentation Intent Type (C.8.11.1.1.1), else from the SOP class (DX, MG, IO, Breast Projection X-Ray); the two disagreeing reported</li></ul> |
| Teeth of dental images | <ul><li><code>DICOMTooth</code>: a tooth by its ISO 3950 (FDI) designation, its Universal number or letter (supernumerary forms included), its code in CID 4018, 4019 or 4025 (PS3.16) read by value, a code of a scheme of ISO 3950, FDI or the Universal system, else the words of its Code Meaning; its quadrant, position, kind, dentition and the SCT code of PS3.16 for it</li><li><code>DICOMDentalAnatomy</code>: Anatomic Region Sequence and its Anatomic Region Modifier Sequence (CID 4016, 4017), Primary Anatomic Structure Sequence and the teeth among it (PS3.3 10.5, C.8.11.7), of a frame from its Frame Anatomy macro (C.7.6.16.2.8) else of the image; the jaws of the regions, and the teeth a region and its modifiers imply on a side when no tooth is named</li><li><code>DICOMDentalAnatomy.Jaw</code>: the maxilla or the mandible, its code as anatomic region (CID 4016) and as dental arch (CID 4061), read from either by value or by meaning</li></ul> |
| Presentation states | <ul><li><code>DICOMPresentationState.Shutter.ofImage(_:frame:)</code>: the Display Shutter and Bitmap Display Shutter an image carries (PS3.3 C.7.6.11, C.7.6.15), per frame from the Frame Display Shutter macro (C.7.6.16.2.11), with Shutter Presentation Value and Shutter Presentation Color CIELab Value</li><li><code>DICOMPresentationState</code>: a Grayscale Softcopy Presentation State (PS3.3 A.33.1), read: referenced images and frames, Graphic Annotation (C.10.5: texts with box and anchor, POINT, POLYLINE, INTERPOLATED, CIRCLE, ELLIPSE, in PIXEL or DISPLAY units), Graphic Layer (C.10.7: order, recommended gray and CIELab), Display Shutter (C.7.6.11: rectangular, circular, polygonal, tested pixel by pixel) and the group of a Bitmap Display Shutter (C.7.6.15), Displayed Area (C.10.4), Spatial Transformation (C.10.6), Softcopy VOI LUT window (C.11.8), Presentation LUT Shape (C.11.6)</li><li>Not applied by the library: the state is read, the caller applies it; a Modality LUT, a VOI LUT or a Presentation LUT given as a table is reported, not read</li><li><code>DICOMPresentationState.Grayscale.dataSet(context:seriesNumber:date:)</code> makes a Grayscale Softcopy Presentation State (A.33.1) in the study of its images, valid for the IOD validator: Presentation State Identification and Relationship (C.11.10, C.11.11: images of one SOP Class, with their frames), Displayed Area (C.10.4: SCALE TO FIT, TRUE SIZE with its spacing, MAGNIFY with its ratio), Spatial Transformation (C.10.6), the rescale of the images as Modality LUT (C.11.1), Softcopy VOI LUT windows (C.11.8), Presentation LUT Shape (C.11.6), Graphic Annotation (C.10.5: texts with box and anchor, POINT, POLYLINE, INTERPOLATED, CIRCLE, ELLIPSE, Graphic Filled for a closed graphic) in its Graphic Layers (C.10.7, a layer named and not given is added), and the rectangular, circular and polygonal shapes of a Display Shutter with its Shutter Presentation Value (C.7.6.11, C.11.12). Tables (Modality, VOI and Presentation LUT), a Bitmap Display Shutter, Overlay Planes, the Mask module and Graphic Groups are not written</li><li>Color, Pseudo-Color and Blending states (A.33.2 to A.33.4): their class (`kind`), the Palette Color Lookup Table of the state (C.7.9, descriptors and data, or a well-known Palette Color Lookup Table UID), its ICC Profile (C.11.15) and, for a Blending state (C.11.14), its underlying and superimposed sets (study, series, images, window) and their Relative Opacity; the state then applies to its underlying images. The blending itself, the Modality and VOI tables of each set and the Referenced Spatial Registration Sequence are left to the caller or not read. An XA/XRF Grayscale state (A.33.6) is read as a grayscale state with its <code>mask</code> (C.11.19, C.11.21) and the first item of its Frame Display Shutter Sequence (C.11.20); any other class (volumetric) is read for what it shares with a grayscale state and says so; volumetric states are read in full by <code>DICOMVolumetricPresentationState</code></li><li>Advanced Blending Presentation State (A.33.7, C.11.33, C.11.34): <code>advancedBlending</code> gives its inputs by Blending Input Number (study, series, images, Referenced Spatial Registration, window, Threshold Sequence of the six Threshold Types, Palette Color Lookup Table Sequence, Time Series Blending, Geometry for Display) and its EQUAL and FOREGROUND steps, put in the order they chain to the single output; the state applies to the images of each input, a series named without images by <code>applies(to:frame:seriesInstanceUID:)</code>. <code>Input.color(of:range:)</code> and <code>blend(_:)</code> give the color of a pixel as PS3.4 N.2.6 does: padding where no threshold shows a value, EQUAL weights the inputs not padding alike, FOREGROUND lays the first over the second at the Relative Opacity. Without a window the values are spread over those the thresholds keep, else over those of the input. <code>advancedBlendingDataSet(_:study:frameOfReferenceUID:iccProfile:label:stateDescription:creator:seriesNumber:)</code> writes one, valid for the IOD validator, its palettes in 16-bit entries. The sampling of the inputs on a plane, their registration and the Modality LUT are the caller's</li><li>Deviations reported: image not referenced, layer not defined, graphic unreadable, text without a place, shutter incomplete, rotation not a quarter turn, area incomplete, no Presentation LUT, palette unreadable or missing, blending incomplete; for an Advanced Blending state, no input, input numbers not ordinal, threshold unreadable, unknown Blending Mode, step unreadable, no single output</li></ul> |
| Ophthalmic images | <ul><li><code>DICOMOphthalmicFrameLocation</code>: the Ophthalmic Frame Location Sequence (0022,0031) of each frame of an Ophthalmic Tomography Image (PS3.3 C.8.17.10.1), from its Per-Frame Functional Group, else the shared ones, else the top level (en face images): the instance and frames referenced, Reference Coordinates as row and column pairs from the outer corner of the first pixel, Ophthalmic Image Orientation, Depth of Transverse Image; the path drawn on the image referenced (a segment, a path, the rectangle of a TRANSVERSE frame) and the distance of a point to it; an odd number of values, an orientation missing or not enumerated, a count of points against the orientation or the columns, a missing instance reported, the location still read</li><li><code>DICOMOphthalmicThicknessMap</code>: an Ophthalmic Thickness Map (C.8.28.2): its type (CID 4263), its Real World Value Mapping in µm, the localizer of Referenced Instance Sequence (purpose 121311, else the only instance referenced), the corners of Registration to Localizer Sequence as column and row in pixels; a missing mapping, another unit, other units than PIXEL, missing corners reported</li><li><code>DICOMWideFieldProjection</code>: a pixel of a Wide Field Ophthalmic Photography on the retina, by its stereographic projection (C.8.17.11: center pixel view angles, Ophthalmic Axial Length) or its Two Dimensional to Three Dimensional Map (C.8.17.12, OF values decoded); the distance on the retina in millimeters, and the area of a polygon for a stereographic image</li></ul> |
| Codestream structure | <ul><li><code>DICOMCodestreamStructure</code>: markers of a compressed frame read without decoding it, with offset, length and main parameters: JPEG 2000 main and tile-part headers (SIZ, COD, QCD, COM…), tile-parts from SOT to the end of their data, tile grid and the tile of a pixel (ISO/IEC 15444-1 annex A); JPEG and JPEG-LS markers and scans with their restart markers (ITU-T T.81 annex B, T.87)</li><li>Unknown markers, lengths past the end, missing end markers and JP2 boxes (PS3.5 A.4.4) described, not refused</li></ul> |

Built-in codecs, written in Swift except JPEG 2000, HTJ2K, and JPEG XL, which
use the vendored OpenJPEG 2.5.4, OpenJPH 0.32.0, and libjxl 0.12.0 (UIDs
abbreviate `1.2.840.10008.1.2.4`). Release builds compile the vendored libraries
with `NDEBUG`, so a malformed codestream is refused with an error instead of
aborting the process; debug builds keep their assertions:

| Transfer Syntax | Decode | Encode | Details |
| --- | :-: | :-: | --- |
| RLE Lossless (PS3.5 Annex G) | ✓ | ✓ | Every layout |
| Deflated Image Frame Compression (A.4.13) | ✓ | ✓ | |
| JPEG Baseline and Extended (.50, .51) | ✓ | ✓ | <ul><li>Decode: sequential and progressive 8/12-bit streams with sampling factors, restart intervals, and libjpeg color detection; IJG integer IDCT, fancy upsampling, and YCbCr conversion, bit-exact with libjpeg-turbo</li><li>Encode: unsigned 8/12-bit monochrome and RGB, quality scaling, 4:4:4, 4:2:2, or 4:2:0 chroma, restart markers, optimized Huffman tables, IJG integer FDCT and quantization</li><li>Color frames are returned as RGB</li></ul> |
| Retired JPEG DCT (.52 to .56) | ✓ | | Progressive Huffman (.53, .55) and arithmetic (.52, .54, .56), as above |
| JPEG Lossless (.57, .70) | ✓ | ✓ | <ul><li>Decode: every predictor and point transform, interleaved or separate component scans, line-aligned restart intervals</li><li>Encode: 2 to 16-bit samples, any predictor and point transform, line-aligned restart intervals, optimized Huffman tables</li></ul> |
| Retired JPEG Lossless, arithmetic (.58) | ✓ | | Statistics areas shared per table (T.81 B.2.3) |
| Retired JPEG hierarchical (.59 to .66) | ✓ | | <ul><li>T.81 Annex J: Huffman and arithmetic, sequential, progressive, and lossless first and differential frames, with expansion</li><li>Within a stated tolerance of the ISO reference software</li></ul> |
| JPEG-LS Lossless and Near-Lossless (.80, .81) | ✓ | ✓ | <ul><li>Decode: every interleave mode, near-lossless coding, LSE preset parameters, restart intervals, HP color transforms</li><li>Encode: 2 to 16-bit frames with default parameters, any NEAR, any interleave mode, restart intervals; byte-identical to CharLS</li></ul> |
| JPEG 2000 Lossless and lossy (.90, .91) | ✓ | ✓ | <ul><li>Decode: raw codestreams and JP2 files, signed and unsigned samples up to 16 bits in 8 or 16-bit cells; frames using the multiple-component transform are returned as RGB</li><li>Encode: reversible 5/3 (YBR_RCT for color) or irreversible 9/7 with a compression ratio or PSNR target (YBR_ICT for color)</li><li>Subsampled components are rejected</li></ul> |
| JPEG 2000 Part 2 multi-component (.92, .93) | ✓ | ✓ | <ul><li>ISO/IEC 15444-2 Annex J: array-based decorrelation and dependency transforms, reversible or irreversible, 5-3 and 9-7 wavelet transforms across components, component collections and reordering, null components, several stages, MCT and MCC series over several segments, tile-part overrides</li><li>The components of each codestream are the samples of consecutive frames; YBR_RCT and YBR_ICT frames are returned as RGB</li><li>Other Part 2 extensions, which PS3.5 forbids, are rejected</li><li>Encode: grayscale 1 to 16-bit frames in collections of consecutive frames, decorrelated by a reversible 5-3 (lossless) or irreversible 9-7 wavelet across frames, with a compression ratio or approximate PSNR target</li></ul> |
| HTJ2K (.201, .202, .203) | ✓ | ✓ | <ul><li>Disabled by default, until a corrected OpenJPH is vendored (limitations register); enabled by <code>DICOMCapabilities.isHTJ2KEnabled</code></li><li>Decode through OpenJPEG, as for JPEG 2000</li><li>Encode through OpenJPH: reversible (.201), reversible RPCL with TLM markers and a base resolution of at most 64 (.202), or irreversible with a quantization step (.203); YBR_RCT or YBR_ICT for color</li></ul> |
| JPIP Referenced (.94, .95, .204, .205; PS3.5 8.4.1, A.6, A.7, A.11, A.12) | ✓ | | <ul><li><code>DICOMJPIPClient</code> requests each frame at full resolution and quality from the Pixel Data Provider URL, frame N as code stream N of a multi-frame image</li><li>JPP-streams and JPT-streams, and image/jp2, image/jph, and image/jphc responses (ISO/IEC 15444-9 Annex A)</li><li>Sessions continue the transfer when the server ends a response at a byte or response limit</li><li>A JPP-stream is rebuilt as a codestream in the RPCL progression, without SOP, TLM, PLM, PLT, and POC markers</li><li><code>resolve(_:)</code> turns the instance into JPEG 2000 or HTJ2K encapsulated Pixel Data</li><li>The deflated variants are inflated like Deflated Explicit VR Little Endian</li></ul> |
| JPEG XL (.110, .111, .112) | ✓ | ✓ | <ul><li>Decode through libjxl from raw codestreams or containers</li><li>Lossless, lossy, and reversible JPEG recompression streams yield native grayscale or interleaved RGB pixels; the original JPEG bitstream of a recompression frame can also be rebuilt</li><li>Unsigned integer samples up to 16 bits; image dimensions, channel count, and bit depth are checked against the DICOM attributes</li><li>Encode: unsigned MONOCHROME1/2 (1 to 16 bits) and RGB (8 to 16 bits), lossless (.110) or at a Butteraugli distance (.112); lossless recompression of 8-bit JPEG frames with their reconstruction data (.111)</li></ul> |

### Media and other representations

| Capability | Current status |
| --- | --- |
| Basic DICOMDIR | <ul><li>Legacy PATIENT/STUDY/SERIES/IMAGE and generic typed record-tree read/write</li><li>Lossless view of all current F.4-1 types</li><li>Validation of serialized Item offsets, complete reachability, all unconditional top-level F.5 keys, common Type 1C keys, File-set/File IDs, the consistency flag, and referenced Part 10 identities</li><li>A tolerant outline of a directory whose offsets do not hold together: reached records and orphans</li><li>File-set creation from Part 10 files (`DICOMFileSetWriter`): files copied unchanged under `DICOM\PTnnnnnn\STnnnnnn\SEnnnnnn\IMnnnnnn`, one record a SOP Instance with the type of its SOP Class, instances outside the Explicit VR Little Endian of the General Purpose profile (PS3.11 Annex D) reported or left out</li></ul> |
| PS3.12 media profiles | Not qualified; no media-profile conformance claim |
| DICOM JSON Model | PS3.18 Annex F, encode and decode (see below) |
| Native DICOM Model XML | PS3.19 A.1, encode and decode (see below) |

Known UIDs are not automatically supported. `TransferSyntaxCapability` is the
authoritative programmatic statement for structural I/O, Pixel Data
preservation, codec operations, and DIMSE negotiation.

The next file-core priorities are remaining semantic VR validation, broader
DICOMDIR Directory Record coverage, and PS3.12 media-profile qualification.
### Native DICOM Model (PS3.19 A.1)

| Rule | Behavior |
| --- | --- |
| Document | <ul><li>UTF-8, namespace <code>http://dicom.nema.org/PS3.19/models/NativeDICOM</code>, <code>xml:space="preserve"</code> as A.1.4 requires (the normative schema omits it)</li><li>Attributes in tag order, with <code>keyword</code> for dictionary attributes; Group Lengths left out</li></ul> |
| Values | <ul><li>Same value rules as DICOM JSON, through the PS3.18 F.3 mapping</li><li>Numbered Value, Item, and PersonName elements; empty Values as empty elements</li><li>Person Names split into FamilyName, GivenName, MiddleName, NamePrefix, NameSuffix</li><li>IS and DS as written</li></ul> |
| Private elements | <code>gggg00ee</code> tags with <code>privateCreator</code>; Private Creator elements implied, blocks reassigned in order of appearance on decoding |
| Decoding | Foundation <code>XMLParser</code> (FoundationXML on Linux); numbers may be out of order; CDATA accepted; repeated or invalid numbers, unknown namespaces, and malformed attributes rejected |

### DICOM JSON Model (PS3.18 Annex F)

| Rule | Behavior |
| --- | --- |
| Structure | <ul><li>Attributes keyed by uppercase tag, in plain lexicographic order</li><li>Group Length attributes left out; File Meta Information on request</li><li>Several data sets as one top-level array</li></ul> |
| Values | <ul><li>Empty attributes without Value; empty Values as <code>null</code>; empty Items as <code>{}</code></li><li>PN by component group; AT as eight hexadecimal digits</li><li>IS and DS as numbers, or as their trimmed strings on request; non-finite FL/FD as the strings NaN, Infinity, -Infinity (JSON has no such numbers)</li></ul> |
| Binary data | <ul><li>InlineBinary in Little Endian, or a BulkDataURI chosen by the caller</li><li>Encapsulated Pixel Data as its Items, without the Sequence Delimitation Item</li><li>Decoding loads BulkDataURI values through a caller-supplied loader</li></ul> |
| UN | Written with the dictionary VR when it is unambiguous (PS3.5 6.2.2): Values decoded, Sequences read as Implicit VR Little Endian, Private Creators as LO; unknown private elements stay UN |
| Decoding | Strings encoded in the object's Specific Character Set, padded to even lengths; mixing Value, InlineBinary, and BulkDataURI, wrong types, and delimiter characters in multi-valued strings are rejected |

### Reading files other toolkits read

| Case | Behavior |
| --- | --- |
| Preamble | Any 128 bytes before <code>DICM</code> (PS3.10 7.1), e.g. a TIFF header |
| Implicit VR data set labelled Explicit VR | Detected on the first data set element and read as Implicit VR, with a warning |
| Undefined-length UN, or unknown element in Implicit VR | Read as a Sequence in Implicit VR Little Endian (PS3.5 6.2.2) |
| Ambiguous VRs in Implicit VR | OB/OW as OW (encapsulated Pixel Data as OB); US/SS from Pixel Representation |
| Deflated data set | A trailing gzip CRC-32 and size that match the inflated data are accepted |
| Trailing bytes | Fewer than a tag's four bytes end the data set; an unreadable element is an error, never a loop |
| Truncated or malformed files | Rejected by <code>DicomFile(forPath:)</code> and <code>readDataset</code>. <code>DicomFile(tolerantlyReadingPath:)</code> and <code>readPartialDataset</code> keep the elements before the first unreadable one, and the Items of a Sequence read before it, with the stop offset, tag, and cause; the unreadable element is dropped, where pydicom may keep it with a truncated value. On request (<code>resynchronizing: true</code>, <code>DicomInputStream.resynchronizes</code>), reading resumes at the next plausible element of the data set (PS3.5 7.1) and each run of bytes stepped over is reported as a <code>DicomSkippedRange</code> (offsets, cause, tag where reading resumed) and as an error result of the data set; nothing is repaired, the data set stays marked corrupted, and the search is bounded (<code>DicomReadLimits.maximumResynchronizationLength</code>, <code>maximumResynchronizationCount</code>) |

The Basic DICOMDIR implementation uses Explicit VR Little Endian, defined
length Directory Record Sequence Items, and offsets that reference Item Tags.
It rejects dangling, cyclic, duplicate, or orphan graph references, invalid
PS3.3 Table F.4-1 record relationships, and Referenced File IDs outside the
PS3.10 one-to-eight component syntax. PRIVATE records require their defining
UID and retired record types remain observable. Unknown, retired, and
misplaced Directory Record Types are reported by structure validation but do
not prevent loading: their records and lower-level entities stay in the parsed
hierarchy, while graph-integrity errors still fail closed. Retired types,
including HL7 STRUC DOC, only produce warnings and do not constrain the types
below them. A public read-only tree view
reconstructs reachable records from the encoded offsets and returns no partial
tree for malformed or orphaned graphs. Explicit
file-set integrity validation checks unique contained targets and their SOP
Class, SOP Instance, and Transfer Syntax identities. It does not yet claim
complete conditional and nested macro qualification for every Directory Record
type, File-set update semantics, descriptor content decoding, remaining
record-specific conditional F.5 keys, or any specific media storage application
profile.
Unconditional top-level Type 1 and Type 2 keys are represented for every
current F.5 record type, including attributes from the Content Identification
and Scope of Inventory Macros. Common Type 1C validation covers PRIVATE record UIDs,
referenced-SOP identity tuples, extended character sets in record keys, present
non-empty conditional keys, verified SR documents, and Hanging Protocol
Definition Items. File-set integrity validation additionally enforces Related
General SOP Class UID and selected F.5 conditions mirrored by the referenced
SOP Instance. Deeper IOD/module-dependent conditions remain deferred. The
optional File-set Descriptor File ID and
character-set declaration are preserved, and the descriptor target can be
checked for containment and
existence.

The generic writer has synthetic round-trip coverage for all 35 current F.4-1
types populated with their unconditional top-level Type 1/2 keys, including
those introduced by included macros. This is not a claim that every conditional
or nested included-macro rule or referenced-IOD condition is qualified.
Basic and Enhanced Coded Entry attributes are recursively validated in code
sequences, including code-value choice, meaning, scheme, Context Group, and
extension provenance conditions. SOP Instance Reference Macros explicitly
included by F.5 Presentation and Waveform Presentation records require a
non-empty referencing Sequence and both Type 1 UIDs in each Item. Scope of Inventory validation covers the
outer Sequence cardinality, RELATIONAL and TIMEZONE_ADJUST dependencies, and
the cardinality of present matching Sequences. Conditions that depend on
knowing which matching operations were applied remain outside this claim.
Optional Icon Image Keys enforce the F.7 single-Item and restricted Image Pixel
rules, including required attributes, monochrome or palette encoding, bit/high
bit/unsigned representation constraints, native Pixel Data length, and presence
of palette descriptors and data. Palette LUT content consistency and external
viewer qualification remain deferred.

## Network support

The network stack (`Sources/DcmSwift/Network`) is built on SwiftNIO with
`NIOAsyncChannel`; the PS3.8 state machine is a value type tested without
sockets.

### Upper Layer (PS3.8)

| Area | Behavior |
| --- | --- |
| PDUs | <ul><li>All seven PDU types and every item and sub-item of PS3.8 9.3 and PS3.7 D.3.3</li><li>Unknown User Information sub-items preserved</li><li>Byte-exact with pynetdicom 3.0.4 encodings</li></ul> |
| Framing and limits | <ul><li>PDU lengths checked from the header, before buffering</li><li>Maximum Length Received enforced on both sides</li><li>Bounded A-ASSOCIATE PDUs and command sets</li></ul> |
| State machine | <ul><li>States Sta1 to Sta13, events and actions of Table 9-10</li><li>All 494 cells tested</li><li>ARTIM (PS3.8 9.1.5), plus an idle timeout</li></ul> |
| Negotiation | <ul><li>Odd, unique presentation-context IDs; per-context results</li><li>The requestor keeps the reason of each rejected context (<code>rejectedPresentationContexts</code>)</li><li>SCP/SCU Role Selection (D.3.3.4)</li><li>Asynchronous Operations Window (D.3.3.3), never above the proposal</li><li>User Identity (D.3.3.7), accepted through a hook</li><li>Called and calling AE title policies, association limit (transient rejection)</li><li>A hook that decides on the AE titles and the requestor's IP address together; a refusal is a permanent rejection, service-user, calling-AE-title-not-recognized (PS3.8 Table 9-21)</li></ul> |
| Messages | <ul><li>Command and data fragmentation within the peer's maximum length, fragments of one message contiguous</li><li>Reassembly with ordering checks; data sets above a memory limit spilled to a temporary file</li></ul> |
| Release and abort | <ul><li>Release waits for operations in progress</li><li>Abort on protocol errors, timeouts, errors in the requestor's scope, and task cancellation</li></ul> |

### DIMSE-C services (PS3.7 9, PS3.4)

| Service | SCU | SCP |
| --- | --- | --- |
| Verification | <code>echo()</code> | Always served |
| Storage | <ul><li><code>store(_:)</code> from a file (streamed), a data set, or encoded bytes</li><li>Sent as encoded, or converted between uncompressed syntaxes</li><li><code>send(_:decompressing:)</code>: an instance whose compressed syntax was refused is decompressed (<code>DICOMDecompression</code>, every syntax with a decoder) and sent on an uncompressed context; Photometric Interpretation and bit depths follow the decoded frames, and an always-lossy syntax sets Lossy Image Compression to 01 (PS3.3 C.7.6.1.1.5)</li></ul> | <ul><li><code>DICOMStorageService</code></li><li>Every storage SOP class of PS3.4 B.5, retired ones included</li><li>Every transfer syntax that encodes a data set, kept as received; the requestor's order of preference is followed</li></ul> |
| Query | <code>find(_:)</code>: an <code>AsyncSequence</code> of matches; stopping early sends C-CANCEL | <ul><li><code>DICOMQueryService</code>, Patient Root, Study Root, Patient/Study Only (retired)</li><li><code>DICOMQueryMatching</code>: PS3.4 C.2.2.2 matching</li></ul> |
| Retrieve | <ul><li><code>move(_:destination:)</code>, <code>get(_:)</code>, with progress</li><li>Task cancellation sends C-CANCEL</li></ul> | <ul><li><code>DICOMRetrieveService</code>, with Composite Instance Root</li><li>C-MOVE through a new association to the destination, C-GET on the same association</li><li>Sub-operation counts and Failed SOP Instance UID List</li></ul> |

### Query/Retrieve extensions

See <doc:QueryRetrieveExtensions> for the accepted negotiation layout, matching
algorithms, identifier rules, corrected Composite Instance Root UIDs, bulk-free
retrieval and the separate Relevant Patient Information provider. The archive
supports relational, combined date/time, fuzzy PN, timezone and enhanced conversion
FIND options, plus relational/conversion MOVE/GET. Annex Y and Z retain the
reserved first byte. Classic/Enhanced CT/MR/PET views, reference closure and
native/independently compressed Secondary Capture or enhanced image FRAME
extraction follow the profile in <doc:EnhancedMultiFrameConversion>. All three
selectors are supported. Unsupported video, presentation conversion and
ambiguous reference structures fail explicitly. SR template validation
covers every template of PS3.16 Annex A within the limits stated under
Structured Reports; conditions on values and clinical content remain the
provider application's responsibility.

### Archive storage

| Part | Protocol | Implementations in DcmSwift |
| --- | --- | --- |
| Index | <code>DICOMArchiveIndex</code>: documents in collections (instances, worklist, performed and unified procedure steps), DICOM JSON attributes, versions for optimistic concurrency | <ul><li><code>DICOMMemoryArchiveIndex</code></li><li><code>DICOMFileArchiveIndex</code></li></ul> |
| Instances | <code>DICOMInstanceStore</code> | <code>DICOMFileInstanceStore</code> |
| Queries | <code>DICOMQuery</code>: normalized conditions that adapters may translate in part; results filtered by <code>DICOMQueryMatcher</code> | — |
| Conformance | <code>DcmSwiftArchiveConformance</code>, without a test framework | Both indexes pass |

### Workflow services (PS3.4 K, F)

| Service | SCU | SCP |
| --- | --- | --- |
| Modality Worklist (K.6) | <ul><li><code>find</code> on <code>DICOMSOPClass.modalityWorklistFind</code></li><li><code>DcmFind -m worklist</code>, with keys inside sequences (<code>Sequence[0].Keyword</code>)</li></ul> | <ul><li><code>DICOMModalityWorklist</code>: items in memory, or read at each query from a directory (Part 10, bare <code>.wl</code> data sets, DICOM JSON)</li><li>Every attribute can be matched: no unsupported optional key, status FF00</li><li>Scheduled Procedure Step Start Date and Time matched as one period when both are ranges</li><li>Several Scheduled Procedure Step Items: A900</li><li><code>DcmServer --worklist-directory</code></li></ul> |
| Modality Performed Procedure Step (F.7) | <code>nCreate</code> and <code>nSet</code> on <code>DICOMSOPClass.modalityPerformedProcedureStep</code> | <ul><li><code>DICOMPerformedProcedureStepService</code>, kept in memory or as DICOM JSON files</li><li>N-CREATE: IN PROGRESS only (0106H); Type 1 and 2 attributes of Table F.7.2-1, Items included (0120H, 0121H); existing instance 0111H</li><li>N-SET: attributes without N-SET usage refused (0106H, Attribute Identifier List); no update once COMPLETED or DISCONTINUED (0110H, Error ID A710H); sequences replaced whole</li><li>Final state: End Date, End Time, and Performed Series Sequence (one Item at least to be COMPLETED)</li><li><code>DcmServer --mpps-directory</code></li></ul> |
| Unified Procedure Step (CC) | Generic <code>nCreate</code>, <code>nGet</code>, <code>nSet</code>, <code>nAction</code>, and C-FIND on UPS contexts | <ul><li>Push/Pull state transitions, ownership, nested attribute validation, and final-state requirements</li><li>Specific, global, and filtered subscriptions with specific-subscription precedence; persistent deletion locks</li><li>Event types 1–5, incoming Event callback, and restart/shutdown notifications</li><li><code>DcmServer --ups-directory --ups-notify</code>; C308 for unknown recipients, C315 when notifications are disabled</li><li>Final instances retained indefinitely; no automatic deletion, lock removal, or event retry</li><li>See <doc:UnifiedProcedureStep> for host responsibilities and external-knowledge conditions</li></ul> |
| Instance Availability Notification (R) | <ul><li><code>notifyAvailability</code> (N-CREATE)</li><li><code>DICOMInstanceAvailabilityNotifier</code>: one notification per study once its instances stop arriving, Retrieve AE Title and ONLINE</li><li><code>DcmServer --ian-destination</code>, <code>--ian-delay</code></li></ul> | <ul><li><code>DICOMInstanceAvailabilityService</code>: Table R.3.2-1 checked (0120H, 0121H, 0106H for an unknown Instance Availability); kept in the archive index</li><li><code>DcmServer --ian-directory</code></li></ul> |
| Application Event Logging (P) | <code>logProceduralEvent</code>, <code>logSubstanceAdministration</code> (N-ACTION, Action Type 1) | <ul><li><code>DICOMEventLoggingService</code>: Procedural Event Logging and Substance Administration Logging on their well-known instances</li><li>Tables P.2-2 and P.3-2 checked; C102H (not a CONTAINER with content), C103H (no Study Instance UID), C110H (no patient identifier)</li><li>Action Reply with Study Instance UID and Patient ID; events kept in the archive index</li><li><code>DcmServer --event-log-directory</code></li></ul> |
| MPPS Retrieve (F.8) | <code>nGet</code> | N-GET of the listed attributes, or all of them |
| MPPS Notification (F.9) | Events received through a <code>DICOMNormalizedService</code> | <ul><li>In Progress, Completed, Discontinued, and Updated events given to a closure</li><li><code>DICOMPerformedProcedureStepNotifier</code> sends them on new associations proposing the SCP role; <code>DcmServer --mpps-notify</code></li></ul> |

C-FIND matching (`DICOMQueryMatcher`, PS3.4 C.2.2.2) is shared by the
workflow services:

| Matching | Behavior |
| --- | --- |
| Single value, wild card | <ul><li>Case-sensitive for AE, CS, LO, LT, SH, ST, UC, UR, UT</li><li>PN insensitive to case and accents; a key without <code>=</code> is tried on each component group; trailing <code>^</code> ignored</li><li>DS and IS by numeric value</li></ul> |
| Dates and times | <ul><li>By meaning: each bound covers its precision (<code>2230</code> matches <code>223000</code> to <code>223059</code>)</li><li>DT offsets honoured; retired <code>YYYY.MM.DD</code> and <code>HH:MM:SS</code> forms read</li><li>TM ranges crossing midnight do not match</li></ul> |
| Sequences | <ul><li>Item by Item, at any depth; matching Items returned with the requested attributes only</li><li>An empty key sequence or Item returns the whole sequence</li></ul> |
| Multiple values | <ul><li>A stored attribute matches when any of its values does; all are returned</li><li>A key with several values (other than UI) matches when any does</li></ul> |
| Unknown values | An absent or empty attribute does not match a key that is not universal |

### DIMSE-N services (PS3.7 10) and Storage Commitment (PS3.4 J)

| Service | SCU | SCP |
| --- | --- | --- |
| DIMSE-N | <ul><li><code>nGet</code>, <code>nSet</code>, <code>nAction</code>, <code>nCreate</code>, <code>nDelete</code></li><li><code>nEventReport</code> from the side that is SCP of the SOP class</li><li>Meta SOP Classes through the <code>abstractSyntax</code> parameter</li></ul> | <ul><li><code>DICOMNormalizedService</code> per SOP Class UID, on server and client associations</li><li>Errors become Processing Failure (0110H); unknown actions and events No Such Action/Event Type</li><li>N-EVENT-REPORT also accepted from a requestor that did not negotiate the SCP role</li></ul> |
| Storage Commitment Push Model | <ul><li><code>requestStorageCommitment</code> (N-ACTION, Action Type 1, well-known instance)</li><li><code>storageCommitmentResult</code> and <code>commit</code> wait for the result on the association</li><li><code>DICOMStorageCommitmentReceiver</code> for results on new associations</li></ul> | <ul><li><code>DICOMStorageCommitmentService</code></li><li>N-ACTION answered at once; result by N-EVENT-REPORT, Event Type 1 or 2 with Failure Reasons</li><li>Same association while open, else a new one under the same AE title proposing the SCP role (J.3.3.2)</li><li>Undelivered results kept and retried by <code>DICOMStorageCommitmentOutbox</code> (<code>DcmServer --commitment-retry-interval</code>)</li></ul> |

Statuses are modelled per service (`DICOMStatus` with categories), and a
service error answers with a failure status without ending the association.
`TransferSyntaxCapability.canNegotiateForDIMSE` is true for every transfer
syntax that encodes a data set.

### DICOMweb Studies Service (PS3.18 10)

DcmSwift is a user agent (`DICOMwebClient`) and a native origin server
(`DICOMwebOriginServer`, served over HTTP/1.1 or HTTPS by `DICOMwebServer`).

| Transaction | Origin server | User agent |
| --- | --- | --- |
| Search (QIDO-RS, 10.6) | <ul><li>All six search resources, hierarchical and relational</li><li><code>application/dicom+json</code> (default) and <code>multipart/related; type="application/dicom+xml"</code></li><li>Attribute matching through the C-FIND rules of PS3.4 C.2.2.2, UID lists, sequence attributes, <code>includefield</code></li><li><code>limit</code> and <code>offset</code>, at most 1000 matches per response by default, with the 299 Warning of further results</li><li>Fuzzy, empty-value, and multiple-value matching are not supported: the request is answered with the 299 Warnings of 8.3.4</li><li>Retrieve URL added to every match</li></ul> | <code>search(_:study:series:query:)</code> |
| Retrieve (WADO-RS, 10.4) | <ul><li>Study, series, and instance resources as <code>multipart/related; type="application/dicom"</code>, and <code>application/dicom</code> for one instance</li><li>Selected Transfer Syntax per part (8.7.8): as stored with <code>*</code> or its UID, otherwise Explicit VR Little Endian; lossless encapsulated syntaxes are decompressed, possibly lossy ones are returned as stored (8.7.3.4)</li><li>Metadata in JSON or XML, Pixel Data referenced by a Bulk Data URI to the Pixel Data resource</li><li>Frames and Pixel Data, uncompressed (<code>application/octet-stream</code>) or as the stored compressed frames (Table 8.7.3-5)</li><li>Rendered and thumbnail resources in <code>image/jpeg</code> and <code>image/png</code>, with the <code>window</code>, <code>viewport</code>, and <code>quality</code> parameters; Structured Reports in <code>text/html</code> and <code>text/plain</code></li></ul> | <code>instances</code>, <code>metadata</code>, <code>frames</code>, <code>rendered</code> |
| Store (STOW-RS, 10.5) | <ul><li><code>/studies</code> and <code>/studies/{study}</code> with <code>multipart/related; type="application/dicom"</code>, parts streamed to disk</li><li>The data set identifies each instance when its File Meta Information disagrees or lacks the Media Storage UIDs</li><li>Store Instances Response Module (Annex I) in JSON or XML; 200, 202, or 409</li><li>Implementation-specific Failure Reason C409H: Study Instance UID differs from the Target Resource</li></ul> | <code>store(files:study:)</code> streams files; <code>store(_:study:)</code> sends data sets |
| URI Service (WADO-URI, 9) | <ul><li>GET or HEAD on <code>{base}/wado</code>, or on the Base URI, with <code>requestType=WADO</code>, <code>studyUID</code>, <code>seriesUID</code>, and <code>objectUID</code></li><li><code>contentType</code>: <code>application/dicom</code>, <code>image/jpeg</code>, <code>image/png</code>, and for a Structured Report <code>text/html</code> and <code>text/plain</code>; the first acceptable one of the list is used. Without it: <code>image/jpeg</code> for a single-frame image or a named frame, <code>text/html</code> for a Structured Report, <code>application/dicom</code> otherwise, a multi-frame image included</li><li><code>transferSyntax</code> for <code>application/dicom</code>: the one asked for when it is the stored one, otherwise Explicit VR Little Endian; possibly lossy data is returned as stored; <code>*</code> asks for the stored one (extension)</li><li><code>frameNumber</code>, <code>rows</code>, <code>columns</code> (aspect ratio kept, at most 16384), <code>region</code>, <code>windowCenter</code> and <code>windowWidth</code> (linear), <code>imageQuality</code></li><li><code>anonymize=yes</code>, <code>presentationUID</code>, and <code>presentationSeriesUID</code> are refused with 501; <code>annotation</code> and <code>charset</code> are ignored</li><li>400 for a missing or invalid parameter, 404 for an unknown object or frame, 406 when no media type of <code>contentType</code> can be produced</li></ul> | <code>retrieveURI(_:)</code> with a <code>DICOMwebURIRequest</code>, on a client whose Base URI is the URL of the service |
| Retrieve Capabilities (8.9) | OPTIONS on the Base URI returns a WADL description of the supported resources (Annex H) | <code>capabilities()</code> |

| Common behavior | Support |
| --- | --- |
| Content negotiation (8.7) | <ul><li>Accept header and <code>accept</code> Query Parameter with qvalues, wildcards, and <code>transfer-syntax</code> parameters</li><li>406 without an Accept header or acceptable type; 400 when DICOM and rendered-only media types are mixed</li><li>Default Transfer Syntax per media type (Tables 8.7.3-2, 8.7.3-4, 8.7.3-5)</li></ul> |
| Errors (8.5, 8.6.3) | <ul><li>Status Reports in <code>text/html</code>; 404, 405 with Allow, 406, 413, 415, 501</li><li>Rendered, thumbnail, frames, and Pixel Data resources of an image over the <code>DICOMImageLimits</code>, or in a Transfer Syntax without an available decoder (HTJ2K while it is disabled), are answered with 406 Not Acceptable: no requested representation can be produced (Table 8.5-1). 413 concerns the request payload and 400 a malformed request, so neither fits; the Retrieve status codes of 10.4.3 were not checked for this choice</li><li><code>DICOMwebHTTPResponse.error</code> keeps the refusal as a public <code>DICOMwebHTTPError</code>, with the <code>DICOMPixelDataError</code> behind it, so that the application can tell these refusals from a missing resource</li></ul> |
| Transport | HTTP/1.1 with keep-alive; request payloads read as they are consumed; responses streamed with Content-Length or chunked coding; TLS with the configuration of the DIMSE profiles; a configurable public origin for Retrieve URLs behind a proxy |
| Trace | <ul><li><code>httpTrace</code> on the user agent and on the origin server: request and response heads, payloads as they pass, the end or the error of each exchange (<code>DICOMwebHTTPTraceRecord</code>)</li><li>The user agent traces the fields it sets, not Host nor the framing fields AsyncHTTPClient adds; the origin server traces what it received and sent</li><li>Payloads after decryption and before chunked coding; WebSocket notifications are not traced</li></ul> |

### Worklist Service (UPS-RS, PS3.18 11 and 8.10)

<code>DICOMUPSRESTService</code> shares the DIMSE UPS state machine and archive
with HTTP create, retrieve, update, state, cancel request, search, subscribe,
unsubscribe and suspend. HTTP representations are DICOM JSON arrays and
multipart Native DICOM XML. <code>DICOMUPSEventHub</code> delivers Event reports
over WebSocket text messages at <code>/subscribers/{ae}</code>; reconnecting
preserves subscriptions and locks, with no replay queue. Incoming frames are
limited to 64 KiB and event queues to 64 reports per connection. The built-in
WebSocket transport requires macOS 13/iOS 16 or Linux; older Apple targets
retain the HTTP transport. The host provides authorization and AE identity.
See <doc:UPSREST> for matching, retention, media and lifecycle behavior.

As a user agent, <code>DICOMwebClient</code> calls each transaction in DICOM
JSON: <code>searchWorkitems(query:)</code>, <code>workitem(_:)</code>,
<code>createWorkitem(_:uid:)</code> (the Workitem UID in the query),
<code>updateWorkitem(_:changes:transactionUID:)</code> (the Transaction UID as
the bare query), <code>changeWorkitemState(_:to:transactionUID:)</code>,
<code>requestWorkitemCancellation(_:reason:)</code>,
<code>subscribe(_:to:deletionLock:)</code> to one workitem, every workitem or
those matching a <code>filter</code>, <code>unsubscribe(_:from:)</code> and
<code>suspendGlobalSubscription(_:filtered:)</code>.
<code>openNotificationConnection(_:)</code> opens the notification connection
of a subscriber (<code>DICOMwebNotificationConnection</code>, macOS 13/iOS 16
or Linux): a WebSocket (RFC 6455) at <code>/subscribers/{ae}</code> under the
Base URI, ws or wss with the TLS configuration of the client, the « dicom »
subprotocol, an Origin and the header fields of the client; its event reports
arrive as <code>DICOMUPSEventReport</code> (workitem, Event Type ID, the
Event Information in DICOM JSON). Client frames are masked; ping is answered,
a close is echoed; a lost connection ends the stream with an error, and
reconnecting is the host's. Its frames are not traced.

Not supported yet: other PS3.18 services (Non-Patient
Instance, Storage Commitment, MWL, MPPS), metadata with Bulk Data in STOW-RS,
the generic Bulk Data resources, rendered GIF, MPR and 3D rendering,
annotations, ICC profiles, character set transcoding, HTTP Range, and access
control; see the limitations register.

### Tools

`DcmEcho`, `DcmStore`, `DcmFind`, and `DcmServer` use this stack; with
`--http-port`, `DcmServer` also serves its directory over DICOMweb. `DcmServer`
with a storage directory is a small archive: storage SCP, then C-FIND, C-MOVE,
C-GET, and Storage Commitment over the instances in that directory (README,
Network tools). It commits an instance whose file is present with the
referenced SOP class, and reports others as No Such SOP Instance (0112H) or
Class/Instance Conflict (0119H). `DcmStore --commit` waits for the result on
the association it stored on.

## Terminology (PS3.16)

`DICOMTerminology` holds the Content Mapping Resource of PS3.16 2026d,
generated from the DocBook by `Scripts/generate-dicom-terminology.py`.

| Content | Support |
| --- | --- |
| Coding Schemes (Table 8-1) | 66 schemes with their designator, UID, name, and organization |
| DICOM Controlled Terminology (Table D-1) | 5,164 DCM codes with their meaning and retirement |
| Context Groups (Annex B) | <ul><li>1,467 groups with keyword, extensibility, version, and UID</li><li>16,581 codes, with their Coding Scheme Version when PS3.16 gives one, and the included groups</li><li>Groups defined by a rule, such as all LOINC document names, keep their definition</li></ul> |
| Membership | A code belongs to a group when its scheme and value appear in the group or in a group it includes; extensible groups allow other codes; rule-based groups are undetermined |

PS3.16 2026d gives some codes several meanings within one group: synonyms
such as Buttock and Gluteal region, but also apparent errors, such as MDC
2:15880 for both Bazett and Framingham in CID 3227. Both rows are kept, and
the first is the group's meaning, as in NEMA's value sets.

## IOD validation (PS3.3)

`DICOMIODValidator` validates data sets against the IODs of PS3.3 2026d,
generated with the SOP Class to IOD mapping of PS3.4 by
`Scripts/generate-dicom-iods.py`. It is a layer separate from parsing.
Its findings, the encoding checks and the read failures carry a
`DICOMDiagnostic`, template and arguments, for an application to translate.

| Content | Support |
| --- | --- |
| Specification | <ul><li>183 SOP Classes, mapped to 171 IODs</li><li>678 module and macro tables: 7,672 attributes, 849 lists of Enumerated Values, 300 lists of Defined Terms that apply to every Value, 1,339 inclusions, 433 of them a code macro with its Context Group (392 said Baseline or Defined)</li><li>The Functional Group Macros of 32 enhanced multi-frame IODs</li></ul> |
| Checked | <ul><li>Mandatory modules always; user-optional and conditional modules when one of their own attributes is present, and conditional modules when their condition holds; an attribute that several optional modules share, such as Rows in Image Pixel and Floating Point Image Pixel, does not tell which one is present when they have attributes of their own</li><li>Type 1 present and not empty, Type 2 present, Type 1C not empty when present</li><li>Types 1C and 2C present when their condition holds</li><li>Sequence Items, at every depth, with the macros they include</li><li>Enumerated Values of single-valued attributes, hexadecimal ones such as 0001H included; lists under a condition ("Enumerated Values if Segmentation Type is BINARY") are joined, the value allowed under one of them accepted</li><li>Defined Terms (PS3.3 5.4), of every Value</li><li>The codes of a Code Sequence against the Baseline or Defined Context Group of its code macro (PS3.16 7.2.1), with the terminology of PS3.16 2026d; a group defined by a rule, such as the units of UCUM, or including one, is not checked</li><li>Standard attributes at the top level that no module of the IOD holds, whatever the module's usage; private attributes, Group Lengths, the File Meta Information and Data Set Trailing Padding are left out</li><li>Functional Group Macros in the Shared or every Per-Frame Functional Groups Sequence Item</li><li>Inclusions conditioned on a value, such as the Content Item macros of each Value Type</li></ul> |
| Severity | <ul><li>Error: a missing or empty attribute, a Value outside the Enumerated Values, a code outside a non-extensible Defined Context Group, an unknown IOD</li><li>Warning: a Value outside the Defined Terms, which may be extended; a code outside a Baseline group, or listed by no extensible Defined group</li><li>Information: an attribute outside every module of the IOD, which a Standard Extended SOP Class may add (PS3.4 B.1.3)</li><li>Each finding names its rule, its module, and the part of the Standard that states it: the PS3.3 table, the PS3.16 CID, or the PS3.3 section of the IOD; an instance is valid when no finding is an error</li></ul> |
| Conditions evaluated | <ul><li>Those that test attributes or modules: present or absent, empty or not, non-zero, equal or not to one of several Values, Value N, one of the Values, greater than a number, a code in a Code Sequence; a module, macro or Functional Group present or not ("if the Frame of Reference Module is present"); attribute names written without their tag, read with the names of PS3.6; terms joined by "and", "or", "and if", lists of Values ("is not A and not B"), and groups whose precedence the commas show ("A and B, or C")</li><li>Supplementary rules, written by hand in <code>dicom-iod-condition-rules-2026d.json</code> for frequent conditions in prose whose meaning the data set states, such as the Palette Color descriptors (PALETTE COLOR or Pixel Presentation COLOR), Frame Increment Pointer to Frame Time, and the Pixel Measures and Plane Functional Groups of multi-frame Secondary Capture; each rule names its table, tag and condition sentence, and applies only where that sentence has no test</li><li>An attribute is looked up in the Item being checked, then at the top level; a module also in the Shared and first Per-Frame Functional Groups Items</li><li>1,262 of the 1,894 conditions of Types 1C and 2C (1,121 before), 158 of the 499 conditions of modules and Functional Group Macros (98 before), and 10 of the 13 conditional inclusions: 1,430 of 2,406 conditions, 59% (1,229, 51%, before); 9 attribute and 16 module conditions come from the supplementary rules</li><li>The others are never guessed: an absent attribute whose condition is in prose is not reported, and is counted in <code>unevaluatedConditions</code></li></ul> |
| Not checked yet | <ul><li>Conditions in prose, such as "Required if contrast media was used", "Required if present and consistent in the contributing SOP Instances", or that depend on another instance or on the intent of the creator: the attribute is then checked only when present</li><li>"Shall not be present otherwise"</li><li>Enumerated Values and Defined Terms given for one Value ("Defined Terms for Value 3"), Defined Terms under a condition, and Defined Terms written in another section</li><li>A Context Group whose strength PS3.3 does not state plainly beside the inclusion of its code macro, or stated in the description of the Sequence</li><li>Attributes not allowed within Sequence Items</li></ul> |
| Receive policy | `DICOMIODValidationPolicy`: off, warn (B007H), or reject (A900H), for C-STORE and STOW-RS; instances of SOP Classes without an IOD are not judged |

On the pydicom test files and a private corpus, DcmValidate reports nothing
that dicom-validator 0.9.0 does not, but for one gap of that tool: 194 files,
1,354 findings in common. dicom-validator also reports 63 findings that
depend on conditions DcmValidate does not evaluate, mostly Patient Position
(0018,5100), Type 2C. It never reports a missing Pixel Data, Type 1C,
"Required if Pixel Data Provider URL (0028,7FE0) is not present", which
DcmValidate reports for the 50 pydicom DICOMDIR test files without one.

## Encapsulated documents (PS3.3 A.45, A.85, C.24)

| Content | Support |
| --- | --- |
| Reading | PDF, CDA, STL, OBJ, and MTL, with Encapsulated Document Length (0042,0015) to remove the padding |
| Checking | <ul><li>MIME Type of Encapsulated Document (0042,0012) against the IOD's</li><li>Encapsulated Document Length (0042,0015) against the Value: truncated, extra bytes, a padding byte other than 00H (PS3.5 6.2), an odd Value (PS3.5 7.1.1)</li><li>The content of its type: PDF header and trailer, CDA ClinicalDocument, binary STL and its triangle count, OBJ and MTL as UTF-8</li></ul> |
| Making | <ul><li>The modules of each IOD: Patient and General Study from a context instance or new, Encapsulated Document Series, General or Enhanced General Equipment, SC Equipment or Manufacturing 3D Model, Frame of Reference for STL and OBJ</li><li>HL7 Instance Identifier from the CDA's id; binary STL only</li></ul> |

DCMTK's pdf2dcm, cda2dcm, stl2dcm, and dcmencap documents are extracted
byte for byte, dcmdecap extracts DcmSwift's, and both DcmValidate and
dicom-validator accept DcmSwift's instances.

## Images from outside DICOM (PS3.3 A.8, A.32.4; PS3.5 8.2.1)

| Content | Support |
| --- | --- |
| IODs | <ul><li>Secondary Capture Image; Multi-frame Grayscale Byte, Grayscale Word, and True Color Secondary Capture Image, frames as pages (Page Number Vector)</li><li>VL Photographic Image, one 8-bit frame</li></ul> |
| Pixels | <ul><li>Native: 8- or 16-bit grayscale (MONOCHROME2), 8- or 16-bit RGB, Explicit VR Little Endian</li><li>JPEG kept as it is: Process 1 under JPEG Baseline, Processes 2 and 4 under JPEG Extended; MONOCHROME2, YBR_FULL_422 when the chrominance is subsampled, YBR_FULL otherwise, RGB with an Adobe transform 0</li><li>Lossy Image Compression and its method for a JPEG, and for samples decoded from a lossy format</li></ul> |
| Making | Patient and General Study from a context instance or new, a series shared or new, SC Equipment with Conversion Type WSD, Acquisition Context empty for a photograph |

Progressive, lossless, arithmetic coded, and hierarchical JPEG are decoded
and stored native. DCMTK's img2dcm gives the same Transfer Syntax and
Photometric Interpretation for the same JPEG files, dcmdjpeg decodes
DcmSwift's, and pydicom decodes the pixels of the source.

## Whole slide microscopy (PS3.3 A.32.8, C.8.12.4)

| Content | Support |
| --- | --- |
| Reading | <ul><li><code>DICOMSlideImage</code>: Image Type Value 3 (VOLUME, THUMBNAIL, LABEL, OVERVIEW), Total Pixel Matrix, tile size, Pyramid UID, Frame of Reference, Container Identifier, Pixel Spacing of the Pixel Measures macro or Imaged Volume Width and Height</li><li>TILED_FULL (C.7.6.17.3): columns, then rows, then Total Pixel Matrix Focal Planes, then optical paths; the focal planes at the shared Z Offset in Slide Coordinate System, Spacing Between Slices apart</li><li>TILED_SPARSE: each frame at the Column and Row Position In Total Image Pixel Matrix of its Plane Position (Slide), its focal plane by Z offset and its optical path by Optical Path Identification</li><li>Tiles of a region, at a focal plane and in an optical path</li><li><code>DICOMSlidePyramid</code>: the levels of a slide by Pyramid UID (else Frame of Reference, container and series), largest first, its labels and overviews; the level for a display scale; the spacing of each level</li><li><code>DICOMSlideTileReader</code>: a tile decoded on demand, its Fragments located by the Extended or Basic Offset Table, or its bytes in native Pixel Data, the rest of the Pixel Data left on disk</li></ul> |
| Tolerance | Without Dimension Organization Type and Plane Positions, frames are read as TILED_FULL; a frame count that does not match the matrix, a frame without position, or an optical path missing from the Optical Path Sequence is reported in <code>issues</code> and read as far as it goes |
| Not done | Making pyramids; concatenations; ICC Profiles of the optical paths applied to the tiles |

## Microscopy Bulk Simple Annotations (PS3.3 A.87, C.37.1.2)

| Content | Support |
| --- | --- |
| Reading | <ul><li><code>DICOMBulkAnnotations</code>: Annotation Coordinate Type (2D, 3D), Pixel Origin Interpretation (FRAME, VOLUME), Referenced Image Sequence with its frame, Frame of Reference, Content Label</li><li>Each item of the Annotation Group Sequence: number, UID, label, description, generation type, property category and type codes, Graphic Type (POINT, POLYLINE, POLYGON, ELLIPSE, RECTANGLE), Number of Annotations, optical paths and Z planes it applies to, Common ZCoordinate Value, Recommended Display CIELab Value</li><li>Point Coordinates Data (OF) or Double Point Coordinates Data (OD), two or three values a point, and the Long Primitive Point Index List (OL, from 1) decoded in one pass into flat arrays</li><li>Measurements Sequence: concept, units and Floating Point Values of every annotation, or of those of an Annotation Index List (from 1)</li><li>Bounding boxes of the annotations</li><li><code>DICOMSlidePyramid.placement(of:)</code>: 2D coordinates of any level or frame, and 3D coordinates through the Total Pixel Matrix Origin, Image Orientation (Slide) and Pixel Spacing, mapped to the pixels of the largest level</li></ul> |
| Tolerance | A missing coordinate type is read as 2D, a missing pixel origin as VOLUME, an unknown graphic type as points; coordinate values short of a point, an index list out of order or of range, a count that differs from Number of Annotations, measurement values that do not match their annotations, and a group without coordinates are reported in <code>issues</code> and read as far as they go |
| Not done | Making annotations; Z planes and optical paths are read, not used to filter |

## Waveforms (PS3.3 C.10.9)

| Content | Support |
| --- | --- |
| Reading | <ul><li>Every multiplex group: label, sampling frequency, originality, time offset</li><li>Channels: label, source, sensitivity and units, correction factor, baseline, skews, bits stored</li><li>Every Waveform Sample Interpretation: SB, UB, SS, US, SL, UL, SV, UV, and MB and AB decoded with ITU-T G.711; Little and Big Endian</li><li>Values: sample × sensitivity × correction + baseline (C.10.9.1.4)</li><li>Waveform Annotation (C.10.10): text, concept name and modifier, coded value, numeric values and units, Referenced Waveform Channels (channel 0 for the whole group), Temporal Range Type with sample positions, time offsets in seconds, or date-times (C.39.8), annotation group</li></ul> |
| Not done | Making waveform instances; placing Referenced DateTime annotations in time; the Waveform Presentation Group module beyond reading it as attributes |

Samples and values equal pydicom's multiplex_array on its 12-lead ECG and on
files of every interpretation, Big Endian included, where pydicom 3.0 reads
the samples as Little Endian and its values are corrected first.

## MR Spectroscopy (PS3.3 A.36.3, C.8.14)

| Content | Support |
| --- | --- |
| Reading | <ul><li><code>DICOMSpectroscopy</code>: Spectroscopy Data (5600,0020) as Float32 in the byte order of the element; Rows, Columns and Number of Frames as voxels, Data Point Rows and Columns, Data Representation (COMPLEX, REAL, IMAGINARY, MAGNITUDE), Signal Domain Columns and Rows, Spectroscopy Acquisition Data Columns, Transmitter Frequency, Spectral Width, Chemical Shift Reference and Resonant Nucleus of the sampling axis, Volume Localization Technique and Sequence (slabs), Referenced Image Sequence at the top level and in the functional groups, Frame of Reference UID</li><li>Points ordered as C.8.14.4.1: voxels left to right then top to bottom, frame after frame, each a whole spectrum; real then imaginary for COMPLEX</li><li>Frequency axis: frequency-domain points from high to low frequencies, point k of N at (⌊N/2⌋ − k) × Spectral Width / N Hz from the transmitter frequency, the middle of the spectrum; ppm = Chemical Shift Reference + Hz / Transmitter Frequency in MHz (the reference is the shift at the transmitter frequency, C.8.14.1), decreasing from the first point</li><li>Time domain: point k at k / Spectral Width s; transformed by X(f) = Σ x(t) e^(−2πift), positive frequencies turning from real to imaginary (C.8.14.4.1), into the order of a spectrum; radix 2 for a power of two, else a direct transform</li><li>Zero-order phase of a signal</li><li>Voxels as boxes in the patient (functional groups Plane Position, Plane Orientation, Pixel Measures with Slice Thickness), their section by the plane of another image (<code>DICOMImageGeometry.section(ofBox:)</code>), and the line where a plane, such as a face of a slab, crosses an image (<code>line(ofPlaneThrough:normal:)</code>)</li><li>Data shorter than its voxels: the voxels it holds whole are kept</li><li>Effective Echo Time of the MR Echo functional group, else Echo Time</li><li>Processing for display, nothing written (<code>Processing</code>, <code>processedSpectrum</code>): exponential apodization e^(−π LB t), zero filling of the free induction decay by a power of two up to 16, frequency-domain COMPLEX data brought back by the inverse transform first; zero-order phase and first-order phase φ1 (k − pivot) / n; a baseline offset taken from the real part; the axis of n points spanning the Spectral Width (<code>SpectralAxis</code>)</li><li>Peaks of a window of shifts on the real part (<code>measurePeak</code>): highest value, parabolic position, area as the sum times the hertz between points, FWHM by linear interpolation, signal-to-noise over the standard deviation of the outer sixteenth of the points at each end; ratios of areas; peak and ratio maps of the voxels of a frame (<code>peakMap</code>, <code>VoxelMap</code>), the voxels' sections and the slabs' faces on an image, the frame an image crosses. Relative values, no absolute quantification</li></ul> |
| Not done | First Order Phase Correction Angle and the other corrections are read as attributes, not applied; the evolution axis of two-dimensional spectra (values 2 of the multi-valued attributes) is not transformed; making spectroscopy instances |

The axis and the transform are checked on synthetic spectra: a Lorentzian line
at 2.01 ppm written in the frequency domain, and the free induction decay of
the same line in the time domain, with 1024 and 600 points, peak where 2.01
ppm lies to within one point. No vendor file nor independent tool has been
compared yet.

## Radiotherapy (PS3.3 A.18 to A.20, A.29, A.49, A.50)

| Object | Read |
| --- | --- |
| RT Structure Set | ROIs: number, name, description, Frame of Reference, generation algorithm, display color, interpreted type; contours: geometric type, points, referenced images |
| RT Dose | Units, type, summation, grid geometry, Grid Frame Offset Vector, dose values (stored values × Dose Grid Scaling) for native and compressed Pixel Data; DVHs with their ROIs, type, units, and bins |
| Functional Groups | `DICOMFunctionalGroups` (PS3.3 C.7.6.16): the Item of a macro that applies to a frame, from its Item of the Per-Frame Functional Groups Sequence, else from the Shared one, with where it is written; the numbers of one of its attributes; where an attribute is written when no Functional Group holds it (top level of the Data Set); Frame Content (Dimension Index Values, Stack ID, In-Stack Position Number, Temporal Position Index, Frame Acquisition DateTime). The count of Per-Frame Items is given, not checked against Number of Frames. |
| Multi-frame dimensions and phases | `DICOMFunctionalGroups.dimensions` (PS3.3 C.7.6.17): Dimension Index Pointer, Functional Group Pointer and Dimension Description Label of each dimension, spatial or not. `phases(frames:)`: the frames grouped by the Dimension Index Values of the dimensions other than space, else by Stack ID and Temporal Position Index (C.7.6.16.2.2); a position held twice in a group splits it in order. |
| NM frames by vectors | `DICOMNuclearMedicineFrames` (PS3.3 C.8.4.8 to C.8.4.14): Frame Increment Pointer and the vectors it points to (Energy Window, Detector, Phase, Rotation, R-R Interval, Time Slot, Slice, Angular View, Time Slice), the index of each frame in each; the kind of Image Type value 3 (STATIC, DYNAMIC, GATED, WHOLE BODY, TOMO, GATED TOMO, RECON TOMO, RECON GATED TOMO), inferred from the vectors when absent or unknown; Detector (Image Position and Orientation, Start Angle, view), Energy Window (name, ranges), Rotation (Start Angle, Angular Step, direction, frames, Scan Arc, Actual Frame Duration) and Phase (delay, frame duration, frames, Pause Between Frames) Information; Gated Information (C.8.4.13): each R-R interval's Trigger Time, Cardiac Framing Type and Data Information Items (Frame Time, Nominal Interval, Low and High R-R Value, Intervals Acquired and Rejected, Beat Rejection Flag, Skip Beats, Heart Rate, the Time Slot Time of each Time Slot Information Item). `gate(frame:)`: the R-R interval, time slot and Data Information Item of a gated frame (of its angular view for GATED TOMO with one Item a view). `timing(frame:)`, in ms: for DYNAMIC, each phase Phase Delay after the end of the previous one, its frames Actual Frame Duration long and Pause Between Frames apart, placed by Time Slice Vector else by rank in the phase; for a gated frame, (slot − 1) × Frame Time after the trigger, Frame Time long, accumulated over its Time Slot Time else Frame Time × Intervals Acquired; nil for other kinds or without what places the frame. `stacks()`: the frames that follow one another in time, angle or slice, told apart by the other vectors. `angle(frame:)`: the Start Angle of the detector, else of the rotation, plus the Angular Step per view, CW clockwise and CC counterclockwise. `plane(frame:)` of a reconstruction: the plane of the first Detector Information Item (else of the top level) for slice 1, each slice after it Spacing Between Slices (else Slice Thickness) further along row × column. Reported, not corrected: Image Type absent or unknown, a vector of the kind not pointed to, a pointer to another attribute, a vector of another length than Number of Frames, an index out of its count, two frames with the same indices. |
| NM quantitation | `DICOMNuclearMedicineQuantitation` (PS3.3 C.8.4.9, C.8.4.10, C.7.6.16.2.11): Units (0054,1001), counts when absent or CNTS; the activity in Bq/ml when Units is BQML (the Modality values) or when a Real World Value Mapping of the image has Measurement Units Bq/mL (UCUM, any case), applied to the stored value got back by undoing Rescale Slope and Intercept. `acquisitionTime(frame:)` from Actual Frame Duration (0018,1242), in ms: at the top level for STATIC and WHOLE BODY, of the Phase Information Item of the frame for DYNAMIC, of the Rotation Information Item of the frame for TOMO (each projection); for RECON TOMO, the counts of every projection: each rotation's Actual Frame Duration × Number of Frames in Rotation (0054,0053), summed; for GATED and RECON GATED TOMO, the time slot of the frame in the Data Information Item of its R-R interval (one for the sum of all angular views): Time Slot Time (0054,0073), else Frame Time × Intervals Acquired, marked approximate; for GATED TOMO, the Item of its angular view when there is one a view. Refused with the reason: an attribute absent or not positive; a time slot with neither Time Slot Time nor Frame Time and Intervals Acquired; GATED TOMO with one Data Information Item for all its views. Activity also from a Real World Value Mapping object of the study (A.46) naming the image, its first frame, after Units and the mappings of the image. `suv` / `suv(ofModality:)`: SUVbw of the activity by `DICOMPETSUV(nuclearMedicine:)`, refused when nothing gives Bq/ml. Read as written: Decay Correction (0054,1102), Corrected Image (0028,0051), the Radiopharmaceutical Information Items (Radiopharmaceutical, Radionuclide Code Meaning, Radionuclide Total Dose in MBq for NM, Half Life, Start DateTime else Start Time). |
| Planes of any orientation | `DICOMVolume.planes(row:column:through:spacing:)`: the parallel planes of an orientation that cover a volume, square pixels as far apart as the planes (the finest spacing of the volume by default), a pixel of one plane centered on a point; each is sampled by `values(on:)`, trilinear, nan outside the volume. `DICOMImagePlane.rotated(about:through:by:)` turns a plane about an axis through a point, `DICOMImagePlane.intersection` gives the point where three planes meet. No thick oblique section. |
| Curved planar reformation | `DICOMCurve`: the centripetal Catmull-Rom spline through points of the patient (the ends continued by mirrored points, two points a straight segment), its length, its points sampled evenly along it with their direction. `DICOMVolume.curvedReformation(along:up:spacing:)`: the surface a curve sweeps along a direction, unrolled (each column a point of the curve, each row a height along the direction, the highest first, square pixels, the finest spacing of the volume by default), as a dental panoramic is; `values(on:thickness:projection:)` samples it trilinearly, nan outside the volume, a thickness across the curve projected by maximum, minimum or mean; `CurvedReformation.place(of:)` gives the column, row and offset of a point of the patient. `crossSections(along:up:interval:width:start:spacing:)`: the planes perpendicular to the curve every so many millimeters, centered on it, as high as the volume; `values(on:thickness:projection:)` projects a plane over a thickness along its normal. `angularCenterline(along:slices:threshold:sectors:minimumVoxels:)`: the centers, sector by sector around their center, of the voxels at or above a threshold through the sections of an axis (the slices, or the rows or the columns of a stack acquired across the band), in order from the widest gap: a first arch to correct. Not defined by the standard; the planes follow PS3.3 C.7.6.2.1.1. |
| Frame on an axis | `DICOMAxisFrame(from:to:toward:)`: the orthonormal frame of an axis between two points of the patient (PS3.3 C.7.6.2.1.1 coordinates): the axis from the first point to the second, the part of a reference direction across it, and their cross product, right-handed; refused when the points meet or the reference lies within about half a degree of the axis. `point(along:first:second:)` and `coordinates(of:)` go between the patient and the frame, from the middle of the axis. `planes(row:column:from:to:count:size:pixelSpacing:frameOfReferenceUID:)`: square planes of square pixels, an odd number of them so that one is centered on the plane's center, that center being the middle of the axis moved along the normal (row × column) evenly from one distance to another: across the axis (a short axis) or holding it (a long axis). Not defined by the standard; no anatomy is recognized, the points are the caller's. |
| Spatial Registration | `DICOMSpatialRegistration` (PS3.3 A.39, C.20.2): the Registered Frame of Reference (that of the object), and for each Item of the Registration Sequence its Frame of Reference, its matrix to the Registered one (the matrices of its Matrix Sequence applied in the order of their Items), the most general of their types (RIGID, RIGID_SCALE, AFFINE; a type not written or unknown is taken as AFFINE), its comment and its referenced images. `relation(from:to:)` relates two registered Frames of Reference through the Registered one; `DICOMAffineTransform` applies to points, directions and image geometries, composes and inverts. An Item whose matrix is not sixteen finite numbers ending in 0 0 0 1 is left out. A Deformable Spatial Registration (A.39.2) is recognized by its SOP Class and relates nothing here: its grids are read by `DICOMDeformableSpatialRegistration`. Registrations by referenced images without a Frame of Reference are read, not resolved. |
| Deformable Spatial Registration | `DICOMDeformableSpatialRegistration` (PS3.3 A.39.2, C.20.3): each Item of the Deformable Registration Sequence with its Source Frame of Reference, its matrices before and after deformation and its grid (position, orientation, Grid Dimensions, Grid Resolution, Vector Grid Data). `Registration.sourcePoint(ofRegistered:)` applies Equation C.20.3-1: the matrix before, the offset of the grid interpolated between the eight voxels around the point (trilinear, the standard leaving the interpolation to the implementation), the matrix after; no point outside the grid or beside an undefined (NaN) voxel. `DICOMVolume.values(on:step:carry:)` samples a source volume on a registered plane through it. `Registration.registeredPoint(ofSource:)` inverts it, which the standard does not define: the matrix after undone, then a fixed-point iteration from the point the matrix before alone gives, the offset taken at the nearest point within the grid while a guess lies outside it; a point is returned only when it carries back to the point given within the tolerance (0.01 mm by default), so a grid that folds or a point no registered point reaches gives nil. A grid whose Vector Grid Data disagrees with its dimensions, or a matrix that is not valid, leaves its Item out and is reported in `issues`. Read only. |
| Stereometric Relationship | `DICOMStereometricRelationship` (PS3.3 A.43, C.8.18): Modality SMR (C.8.18.1), and each Item of the Stereo Pairs Sequence (0022,0020, C.8.18.2) with its Left and Right Image Sequences (the Image SOP Instance Reference Macro, Table 10-3: SOP Class, SOP Instance, Referenced Frame Number), Stereo Baseline Angle, Stereo Baseline Displacement, Stereo Horizontal and Vertical Pixel Offset and Stereo Rotation. `Pair.leftPoint(ofRightX:y:columns:rows:)` places a pixel of the right image over the left one: turned counterclockwise about the center of the image, then displaced right and down by the offsets. Deviations reported in `issues`: another modality, no pair, a pair without its left or right image (left out), several Items in an image sequence (the first read), the same instance on both sides, frame counts that differ, a frame number below 1, an offset that is not a number. Read only. |
| Spatial Fiducials | `DICOMSpatialFiducials` (PS3.3 A.40, C.21.2): each Item of the Fiducial Set Sequence with its Frame of Reference or its referenced images, and each fiducial with its identifier (or the meaning of its code), its UID, its description, its Shape Type, its Contour Data as points of the Frame of Reference, its Contour Uncertainty Radius and its Graphic Coordinates Data as pixel positions on the images and frames it names. A fiducial without a point, Contour Data that is not triplets, Graphic Data that is not pairs and a Number of Contour Points that disagrees are reported in `issues`. Read only. |
| Surface Segmentation | `DICOMSurfaceSegmentation` (PS3.3 A.57, C.8.23, C.27.1, C.27.4): each surface with its Point Coordinates Data, its primitives taken apart into triangles (triangles, strips, fans, facets), segments (edges, lines) and vertices over points counted from 0, in 16-bit or 32-bit indices, its normals, its Recommended Display CIELab Value as sRGB, its opacity, presentation type, Finite Volume and Manifold; each segment with its referenced surfaces. `Surface.intersection(with:)` gives where a surface cuts the plane of an image, in its pixel positions. Primitives that point outside the points, missing sequences and counts that disagree are reported in `issues`. Double Point Coordinates Data (0066,0022) is read when the single precision one is absent, and kept in single precision. The Segment Surface Source Instance Sequence and the algorithm identification are not read. Read only. |
| Tractography Results | `DICOMTractographyResults` (PS3.3 A.78, C.8.33): each track set with its label, description, anatomical type, Recommended Display CIELab Value, the points of its tracks and its Track Set Statistics (concept, modifier, value, units). `TrackSet.segments(on:tolerance:)` gives the parts of the tracks within a distance of the plane of an image. `trackColors` holds the color of each track that recommends its own (Recommended Display CIELab Value, or the first of its Recommended Display CIELab Value List), `pointColors` and `color(ofPoint:)` the color of each point of a track that gives a list, and `pieces(on:tolerance:)` says which track and which point each part belongs to. `trackStatistics` reads the Track Statistics Sequence (one value a track), `measurements` the Measurements Sequence (values along each track, with their Track Point Index List), with a summary of each; the meanings of the Diffusion Acquisition and Diffusion Model Code Sequences and the Tracking Algorithm Identification Sequence are kept. Values given track by track follow the tracks read: those of a track left out are dropped, and a count that disagrees is reported in `issues`. Read only. |
| Real World Value Mapping | `DICOMRealWorldValueMapping` (PS3.3 C.7.6.16.2.11): each Item of a Real World Value Mapping Sequence with its LUT Label and Explanation, its Measurement Units and the concept of its Quantity Definition, the stored values it maps (First and Last Value Mapped, integer or Double Float), and its slope and intercept or its Real World Value LUT Data; `value(ofStored:)` gives no value outside the range. `mappings(of:frame:)` reads an image: its frame in the Per-Frame Functional Groups, else the Shared ones, else its top level. `DICOMRealWorldValueMappingObject` (A.46, C.25.2) reads the Referenced Image Real World Value Mapping Sequence of a standalone object and gives the mappings of an image and a frame. An Item with neither a slope nor a table is left out. Read only. |
| Hanging Protocols | `DICOMHangingProtocol` (PS3.3 A.44, C.23.1 to C.23.4), read and written: name, description, level, creator and creation date-time; the studies it is for (modality, anatomic region and its modifiers, laterality, procedure and reason codes); Number of Priors Referenced; image sets with their selectors (attribute, VR, sequence and functional group pointers, private creators, value number, values of every VR but the binary bulk ones, code values) and their time based image sets, current or prior (relative time and units, abstract prior value or code); user identification codes, user group and source protocols; nominal screens; display sets with their image boxes (layout type, position in normalized coordinates, tiles, scroll direction, types and amounts, overlap, cine), filter and sorting operations, presentation group, blending, reformatting (MPR, 3D rendering, slab), patient orientation, justification, VOI type, pseudo-color type and palette, and the Show flags; Partial Data Display Handling, Synchronized Scrolling and Navigation Indicator Sequences. `makeDataSet()` and `write(to:)` make a Hanging Protocol Storage instance, ISO_IR 192 when a text is not ASCII. Reading keeps what deviates as far as it goes and reports it in `issues`: missing or invalid attributes, display sets naming undefined image sets, scrolling or navigation naming undefined display sets. Selector values of OB, OD, OF, OL, OW and UN are not read. Matching (`DICOMHangingProtocolMatching.swift`): a selector against an image, at its top level, through its Sequence Pointers or the Functional Group of a frame, private attributes by their creator, any value or the one numbered; an image set by its selectors and their Usage Flag for an absent attribute; a time based image set, current, relative time or abstract prior; Filter Operations by presence, operator (ranges, comparisons, member of) or IMAGE_PLANE; Sorting Operations by attribute, ALONG_AXIS or BY_ACQ_TIME; a Definition against a study (modality, anatomic region, laterality, procedure, reason) and the protocols ranked for it. Display (C.23.3): the standard palette of a display set, by its Pseudo-Color Palette Instance Reference or the Content Label its Pseudo-Color Type names (PS3.6 B.1); the tiles of a TILED image box, the order the images fill them by Image Box Scroll Direction, and the images an increment of scrolling moves by (PAGE, ROW_COLUMN, IMAGE, times the amount; IMAGE alone when the display set mixes tile dimensions). |
| Volumetric presentation states | `DICOMVolumetricPresentationState` (PS3.3 A.80.1, A.80.2), read and written for the five SOP Classes: Planar MPR (1.2.840.10008.5.1.4.1.1.11.6), Compositing Planar MPR (.11.7), Volume Rendering (.11.9), Segmented Volume Rendering (.11.10) and Multiple Volume Rendering (.11.11). Read: Volumetric Presentation State Identification (C.11.22: Content Identification, creation date and time, display and sequence collections), Relationship (C.11.23: input sets of VOLUME type and their images and spatial registrations, inputs with their window, VOI LUT table flagged, crop and slab Rendering Method, Global Crop), Volume Cropping (C.11.24: BOUNDING_BOX, OBLIQUE_PLANES, INCLUDE_SEG, EXCLUDE_SEG), Multi-Planar Reconstruction Geometry (C.11.26: corner, directions, width and height, THIN or SLAB thickness), MPR Display (C.11.27: Pixel Presentation, Presentation LUT Shape, classification and compositor components), Volume Render Geometry (C.11.30: projection, viewpoint, look-at point, up direction, field of view, rendering method, sampling step), Render Shading (C.11.31), Render Display (C.11.32: volume streams, classification components with their RGB and alpha transfer functions and palette tables, normal or segmented, compositors, ICC Profile), Presentation Animation (C.11.29: style, rate, step, swivel, curve), Common Instance Reference (C.12.2). `dataSet(context:seriesInstanceUID:seriesNumber:)` and `write(to:context:)` make a new instance of modality PR in the study of the context, with Patient, General Study, General Series, Presentation Series, Frame of Reference, General and Enhanced General Equipment, Presentation View Description (empty anatomy and view, Type 2) and SOP Common; what an IOD requires and is missing is refused with its reason. Reading keeps what deviates as far as it goes and reports it in `issues`: missing or invalid attributes, inputs or streams naming undefined input sets, croppings or inputs not defined, several inputs in a MONOCHROME MPR, a Pixel Presentation that does not suit the class. Volumetric Graphic Annotation (C.11.28) and the Graphic Annotation, Graphic Layer and Graphic Group modules are counted, not read nor written; applying the state is left to the caller. |
| Structured Display | `DICOMStructuredDisplay` (PS3.3 A.33.5, C.11.16 to C.11.18), read and written: Content Identification (instance number, label, description, creator), Presentation Creation Date and Time, Number of Screens and the nominal screens, background and empty box CIELab colors, the Hanging Protocol name and creator; image boxes (number, position in normalized coordinates, layout type, tiles, overlap priority, justification, cine playback, rate, run state and trims, Referenced First Frame Sequence, referenced images with their frames and the presentation states applied to them, referenced presentation states, instances and stereometric instances); Image Box Synchronization (boxes and type: FRAME, POSITION, TIME, PHASE); text boxes (text, position, justification, CIELab color). The series and study of each reference come from the Common Instance Reference Module. `makeDataSet(context:)` and `write(to:context:)` make a Basic Structured Display Storage instance in the study of a context instance, its Common Instance Reference Module listing every reference by series and study, ISO_IR 192 when a text is not ASCII. Reading keeps what deviates and reports it in `issues`: missing or invalid attributes, boxes numbered twice, synchronization naming undefined boxes, references not listed by series. Applying the display (layout, images, states) is left to the application. |
| Regions and statistics | `DICOMRegion`: the voxels of a segment on its frames (a pixel set, worth the segment number of a LABELMAP, or at least half the Maximum Fractional Value; thick as Spacing Between Slices, else the smallest distance between two frame positions, else Slice Thickness), and the voxels of a volume or of a dose grid inside an ROI, its CLOSED_PLANAR axial contours filled plane by plane (nearest contour plane within half their distance, a contour within another is a hole). Its volume is the voxels counted. `DICOMRegionStatistics`: mean, deviation of the population, minimum, maximum, median of the values of a `DICOMVolume` or of the dose under it, at the centers of its voxels, interpolated when they are not those of the grid read. Contours that are not axial and grids that are not axial are refused with the reason |
| Shape between two planes | `DICOMShapeInterpolation.masks(between:and:columns:rows:count:)`: the masks of a region on the planes between two planes where it is known, by shape-based interpolation (Raya and Udupa, 1990): the distance of each pixel to the edge of each mask (chamfer 3-4, positive inside), interpolated, positive where the mask between is; the two shapes brought on their centers first; in pixels, whatever their spacing |
| Mask of voxels cleaned | `DICOMVoxelMask`: grown or shrunk by a voxel through the six neighbors, holes filled slice by slice, largest connected part kept, edge smoothed by a closing then an opening |
| Voxels of an interval of values | `DICOMVolume.voxels(in:columns:rows:slices:)`: a threshold, the voxels whose value lies in an interval, both ends included, within a box of the volume |
| Voxels reached from a seed | `DICOMVolume.connected(from:tolerance:limit:columns:rows:slices:)`: the voxels reached through the six neighbors of each, within a tolerance of the value of the seed, the nearest first, up to a limit that is reported, within a box; `DICOMVolume.region(slices:)` makes of them a region of the voxels of the volume |
| RT Structure Set made | `DICOMRTStructureSet.make(sources:rois:label:)` (PS3.3 A.19, C.8.8.5, C.8.8.6, C.8.8.8): ROIs given as masks of source images of one series and Frame of Reference; on each image the CLOSED_PLANAR contours of the pixels of the ROI along their edges (`DICOMMaskContours`, a hole as a contour of its own), in the patient, with the image they lie on; the referenced study, series and images, ROI Generation Algorithm, ROI Display Color, RT ROI Interpreted Type, Approval Status UNAPPROVED |
| Objects made on frames of multi-frame images | `DICOMRTStructureSet.make(sources:sourceFrames:rois:)` and `DICOMSegmentation.binary(sources:sourceFrames:segments:masks:)`: each source may be a frame of a multi-frame image, placed by its functional groups (PS3.3 C.7.6.16) and referenced with its Referenced Frame Number (C.7.6.1.1.2, C.8.8.5.3); an instance is listed once in the Referenced Instance Sequence. |
| Dose at a point | `DICOMRTDoseGrid.dose(at:)`: the grid placed by Image Position and Orientation (Patient), Pixel Spacing, and Grid Frame Offset Vector, relative when its first value is 0, else the z of each frame (C.8.8.3.2); trilinear interpolation between the voxel centres, none outside them; a grid of one frame sampled within half a voxel of its plane |
| Dose on an image plane | `DICOMRTDoseGrid.doses(on:step:)`: the dose of `dose(at:)` at the centre of every pixel, or every `step` pixels, of a plane placed by its geometry; the grid coordinates stepped linearly across the plane, the frames found by binary search when their distances are in order, else point by point |
| Dose grid as a volume | `DICOMRTDoseGrid.volume()`: the frames in the order of their distances along the normal of the grid (C.8.8.3.2), evenly apart by their smallest gap, the dose interpolated linearly between frames further apart; none for a grid of one frame |
| Dose grid in another Frame of Reference | `DICOMRTDoseGrid.resampled(carried:back:)`: a grid along the axes of the patient that holds the corners of the grid where a Spatial Registration or Deformable Spatial Registration carries them (PS3.3 C.20.2, C.20.3), at the smallest spacing of the grid along each axis; each voxel holds the dose of `dose(at:)` at the point it comes from, 0 where that point is outside the grid or nowhere. |
| RT Plan | Label, geometry, prescription (Target Prescription Dose), fraction groups, beams with their control points (values carried over from the previous control point) and metersets; Frame of Reference, referenced RT Structure Set, Source-Axis Distance and the Patient Position of the Patient Setup each beam references; Brachy Treatment Type, which makes the plan one for `DICOMRTBrachyPlan` |
| RT Ion Plan | `DICOMRTIonPlan` (PS3.3 A.49, C.8.8.25 to C.8.8.27): label, geometry, Frame of Reference, referenced RT Structure Set, prescription, fraction groups with their Beam Meterset; each Item of the Ion Beam Sequence with Beam Type, Radiation Type (with mass number, atomic number and charge state of an ION beam), Scan Mode, treatment machine, Primary Dosimeter Unit, Virtual Source-Axis Distances, snouts, range shifters, lateral spreading devices and range modulators (ID and type), Number of Blocks and Compensators, Patient Position of its Patient Setup; each Ion Control Point with Nominal Beam Energy, gantry and patient support angles and isocenter carried over from the previous control point, Cumulative Meterset Weight, Scan Spot Tune ID, the spots of its Scan Spot Position Map and Scan Spot Meterset Weights, Scanning Spot Size and Number of Paintings carried over; `energyLayers` (consecutive control points of one energy, their spots of a weight above zero and the cumulative weight they add), `energyRange`, `spotCount`. Deviations reported in `issues`, the plan read as far as it goes: no Ion Beam Sequence or Ion Control Point Sequence, a beam without Beam Number (left out), device counts and Number of Control Points that disagree with their Items, a map that is not pairs or disagrees with its weights or Number of Scan Spot Positions, a Final Cumulative Meterset Weight other than the last control point's, a MODULATED Scan Mode without a map, an ION beam without atomic number, a fraction group naming a beam not in the plan. Read only. |
| Brachytherapy RT Plan | `DICOMRTBrachyPlan` (PS3.3 C.8.8.15): an RT Plan with Brachy Treatment Type or an Application Setup Sequence; technique, type, prescription, fractions planned; sources with type, isotope, half life, Reference Air Kerma Rate (else Source Strength with its units), Source Strength Reference Date and Time, decayed to a date by `airKermaRate(at:)` (A·2^(−Δt/T½)); application setups with their channels (applicator ID, Source Movement Type, referenced source, Channel Total Time, Channel Length, Final Cumulative Time Weight) and Brachy Control Points (relative and 3D position, Cumulative Time Weight); dwell positions: consecutive control points at one place (same relative position, else same 3D position within 0.01 mm), the time weight between them times Channel Total Time over Final Cumulative Time Weight. Dates are read without their offset from UTC. Deviations reported in `issues`: no Brachy Treatment Type, Source or Application Setup Sequence, Number of Control Points that disagrees, no Final Cumulative Time Weight (the last control point's taken), a decreasing time weight, a channel without total time (dwell times unknown) or naming a source not in the plan. Read only. |
| Beams treatment records | `DICOMRTBeamsTreatmentRecord` (PS3.3 A.29, A.50, C.8.8.21, C.8.8.26): RT Beams and RT Ion Beams Treatment Records; the referenced RT Plan; for each Item of the Treatment Session (Ion) Beam Sequence the referenced beam, name, radiation type, Specified and Delivered Primary Meterset and their ratio, Treatment Termination Status, Current Fraction Number, Treatment Delivery Type, the control points delivered and the date of the first (Treatment Control Point Date, else Treatment Date). `planned(_:)` pairs each beam with the Beam Meterset of the plan. Deviations reported in `issues`: no session beam sequence, a beam without Referenced Beam Number or Delivered Primary Meterset. Read only. |
| Beam axis | `DICOMRTBeamGeometry.direction(gantryAngle:patientSupportAngle:patientPosition:)`: the unit direction from the source to the isocenter in the patient (C.7.6.2.1.1) from the IEC 61217 gantry angle and patient support angle, for HFS, HFP, FFS and FFP; `point(before:along:distance:)` places the source. Table top pitch and roll, Gantry Pitch Angle and eccentric rotation are not applied; other positions give none. |
| Second generation RT (PS3.3 A.86 and following) | RT Physician Intent, RT Segment Annotation, RT Radiation Set, C-Arm Photon-Electron, Tomotherapeutic and Robotic-Arm Radiation, the radiation records, RT Radiation Set Delivery Instruction, RT Treatment Preparation, Enhanced (Continuous) RT Image and RT Patient Position Acquisition Instruction are recognized SOP Classes (stored, named, validated against their IOD); their content is read as a data set tree only, no semantic model. |

On the pydicom test files and a private corpus, ROIs, contour points, dose
grids and values, DVHs, prescriptions, and beam metersets equal those of
dicompyler-core. The RT Ion Plan, brachytherapy plan and RT Ion Beams Treatment Record
readers are checked on synthetic instances that pass the IOD validator without finding;
no vendor file nor independent tool has been compared yet. `Scripts/crosscheck/rt_dose_planes.py` compares the dose sampled at every voxel centre of the planes of each frame, and halfway between them, with dicompyler-core's `GetDoseGrid`, which interpolates linearly between frames: equal within 1e-6 Gy on the RT Doses of DicomiX's synthetic corpus. The older `DicomRT`, `Dose`, `Plan`, and `StructureSet`
helpers remain for existing code. Making RT objects is not done.

## Segmentations and Parametric Maps (PS3.3 A.51, A.75)

| Object | Support |
| --- | --- |
| Segmentation, reading | BINARY (bits packed across frames), FRACTIONAL with its maximum and type, LABELMAP; segments with their codes and algorithm; per frame, the segment, source images, and position, from the Per-Frame or Shared Functional Groups; native and compressed Pixel Data |
| Colors | Recommended Display CIELab Value (PS3.3 C.10.7.1.1) as `DICOMCIELab`, scaled values read and written, and in sRGB: CIELab D50 to XYZ, Bradford adaptation to D65, sRGB primaries and transfer function, clipped; and from sRGB to CIELab, the same steps reversed |
| Segmentation, making | BINARY, FRACTIONAL (PROBABILITY or OCCUPANCY on 8 bits, from values 0 to 1 and a Maximum Fractional Value), and LABELMAP (Label Map Segmentation Storage, one frame per source image with the number of the segment of each pixel, on 8 bits up to 255 segments and 16 beyond, Segments Overlap NO, MONOCHROME2 or PALETTE COLOR with a Palette Color Lookup Table from the display color of each segment and the ICC Profile given) Segmentations of source images of one series, single-frame or frames of multi-frame images: Segment Sequence, Derivation Image with spatial locations preserved, Plane Position and Orientation, Pixel Measures, Dimension Index by segment and position, Common Instance Reference; for each segment its Recommended Display CIELab Value when a color is given, and its Segmented Property Category and Type, of the short list `DICOMSegmentProperty.common` (PS3.16 CID 7150, CID 7151) or any other code. What the IOD requires and is missing is refused with its reason: a segment without a label, a Segment Algorithm Name for an algorithm other than MANUAL, a mask or a map per segment and source image, a fractional value outside 0 to 1, a label that is not a segment, a palette without the color of every segment |
| Parametric Map, making | `DICOMParametricMap.make`: one frame per source image, in Float Pixel Data, Double Float Pixel Data, or 16-bit Pixel Data mapped from the lowest to the highest value; Image Type and Frame Type DERIVED\\PRIMARY\\VOLUME\\QUANTITY, Pixel Presentation MONOCHROME, Content Qualification (RESEARCH by default), Real World Value Mapping with its LUT Label and Explanation, UCUM units and Quantity Definition (CID 7180), first and last values mapped, Identity Pixel Value Transformation, Frame VOI LUT over the values, Derivation Image with its code (CID 7203), Pixel Measures, Plane Orientation and Position, Dimension Index by position, Common Instance Reference, Acquisition Context empty; the Modality of the sources. Refused with its reason: sources without Frame of Reference, without a plane, values not finite or not one per pixel |
| Parametric Map, reading | Float and Double Float Pixel Data, or integer Pixel Data, through the Real World Value Mapping (slope, intercept, units) of each frame |
| Parametric Map, volume | `geometry(frame:)` from the functional groups and `volume()`: the real-world values of the frames as a `DICOMVolume` in the order of their positions; refused with its reason when the frames are not a regular stack (several values at one position, uneven spacing, a frame without a plane); a map of one frame is a volume of one slice |

On Segmentations highdicom makes (BINARY with two segments, FRACTIONAL, RLE
compressed) and a Parametric Map, masks, segments, and values equal pydicom's.
highdicom reads DcmSwift's Segmentations back with the masks on the right
source images; dicom-validator finds nothing in them it does not also report
in highdicom's (it finds the Functional Group Sequences unexpected). highdicom
0.29 reads the FRACTIONAL and LABELMAP Segmentations and the Parametric Maps
DcmSwift makes: stored and real-world values, labels, segments, volumes, the
palette entries, and the units are those written. dcmqi was not run.

## Structured Reports (PS3.3 C.17, PS3.16 templates)

| Content | Support |
| --- | --- |
| Reading | Every SR SOP Class: the document flags and template, and the content tree with every Value Type (CONTAINER, TEXT, CODE, NUM with units or qualifier, DATETIME, DATE, TIME, UIDREF, PNAME, COMPOSITE, IMAGE, WAVEFORM, SCOORD, SCOORD3D, TCOORD), by-reference relationships, observation date times and UIDs; TABLE read as attributes |
| Writing | The same tree, as a Comprehensive 3D SR by default, with the Patient and Study of a context instance and its Current Requested Procedure Evidence |
| Header | Completion, Verification and Preliminary Flags, Verifying Observer Sequence, Predecessor Documents Sequence, Current Requested Procedure Evidence grouped by study and series, equipment; Key Object Selection documents without the SR flags |
| Templates | <ul><li>TID 1500 Measurement Report with language, person observer, procedure reported, Image Library, and TID 1501 Measurement Groups (tracking identifier and UID, finding, finding site, finding site with its laterality, TID 300 measurements, each inferred from the coordinates of the group on an image, or in the patient as SCOORD3D in a Frame of Reference, TID 320, when it has some; coordinates in the patient the group contains for themselves, SCOORD3D of row 10e with their concept, such as the path of a curve drawn in a volume, in single precision) and TID 1410 Planar ROI Measurement Groups (Image Region as SCOORD selected from its image, measurements of the region); read back with their coordinates</li><li>TID 2000 Basic Diagnostic Imaging Report, written and read, and TID 2006 read (fixed sections, procedure description of TID 2007 with its dates, radiation exposure and protection information of TID 2008 with the authorising person): title (CID 7000), language (TID 1204), observers (TID 1002 to 1004), procedures reported, TID 2002 sections (CID 7001) with text and coded observations (CID 7002) and image references (CID 7003)</li><li>TID 2010 Key Object Selection (PS3.3 A.35.4, C.17.6), written and read: title among <code>DICOMKeyObjectSelection.documentTitles</code> (CID 7010), Document Title Modifiers, Key Object Description, images with their Referenced Frame Numbers, waveforms and other composite instances, Current Requested Procedure Evidence by study and series; the instance made is valid for the IOD validator. A selection over several studies is written without its Identical Documents Sequence</li><li>TID 10011 CT Radiation Dose written; TID 10011, 10001, 10021 and 10030 read: accumulated values, events with their numeric and coded values</li><li>TID 4000 and 4100 CAD read: processing summary, algorithms, the Image Library with laterality and view (TID 4020), the detections and analyses performed and whether they succeeded (TID 4015 to 4018), single image findings and composite features (TID 4004, 4006) with their properties as written (TID 4005, 4007 to 4014), the Original Source and observers of a finding restated from another report (TID 4022), their rendering intent (CID 6034, inherited from the Individual Impression/Recommendation when missing), certainty, probability of cancer, CAD operating point, tracking identifiers, algorithm, and geometry (TID 4021: center, outline and other SCOORD, the image found by value or by reference to the Image Library, with its frames), SCOORD3D in a Frame of Reference, as breast tomosynthesis CAD writes it, kept in the patient (<code>DICOMImageGeometry.nearestFrame(to:in:frameOfReferenceUID:)</code> finds the slice that holds a point), a category of each finding type (mass, calcification cluster, individual calcification, architectural distortion, density), by its SNOMED CT code or the SNOMED RT code of older files; deviations reported, the report read as far as it goes: SOP class, no Image Library, rendering intent missing or outside CID 6034, no center, a center that is not a POINT, Graphic Data that does not fit its type, coordinates without image, a reference not resolved, an image outside the Image Library, coordinates in the patient outside TID 4021</li><li>TID 5000, 5100 and 5200 read: measurements with their containers and modifiers</li><li>Other templates through the content tree</li></ul> |
| Template validation | Every template of PS3.16 2026d Annex A (425 tables), generated from the Standard's DocBook source by `Scripts/generate-dicom-sr-templates.py`: rows, nesting, relationships, value types, concept names (codes, defined terms, Context Groups, alternatives), multiplicity, requirement, included templates with their parameters, coded values and units, extensibility. Conditions on the presence of sibling rows (XOR, at least one of, required if absent, present iff: 252 of 742) are evaluated; conditions on values and prose are not. A code outside a baseline group (BCID) is accepted, outside an extensible defined group (DCID) is a warning, outside a non-extensible one an error. Value types of Basic Text SR, Enhanced SR and Key Object Selection; flags |
| HL7 CDA | TID 2000 to CDA R2 with LOINC sections and a DICOM Object Catalog; CDA sections read back as TID 2000. Template identifiers of PS3.20 not written |

highdicom reads the TID 1500 reports DcmSwift makes, with their Measurement
Groups and measurements; dicom-validator and DCMTK's dsrdump find no error
in them. On a highdicom report with a planar ROI and on the SR files of
pydicom and a private corpus (24 reports), the content trees equal pydicom's.
`Scripts/crosscheck/sr_templates.py` writes the TID 2000, TID 2010 and CT
dose documents of the builders and has DCMTK's dsrdump read them with
relationship content constraints checked: no error, and the declared
template is found; the documents pass DcmSwift's IOD and template
validation. DCMTK does not check template constraints itself. The two
TID 1500 documents of highdicom's test data validate without error
(`DCMSWIFT_SR_SAMPLES`); the only findings are two warnings on SRT codes of
2019 that the current Context Groups replace with SNOMED CT codes.

## Character sets

Text decoding follows Specific Character Set (0008,0005). Every Defined Term of
PS3.3 2026d C.12.1.1.2 is supported for reading and writing:

- single-byte repertoires ISO_IR 100, 101, 109, 110, 144, 127, 126, 138, 148,
  203, 13 (JIS X 0201 romaji and katakana), and 166 (TIS 620);
- ISO 2022 Code Extensions with the same single-byte sets and the multi-byte
  sets ISO-IR 87 (JIS X 0208), 159 (JIS X 0212), 149 (KS X 1001), and 58
  (GB 2312), following the PS3.5 6.1.2.5 restrictions: G0 in GL, G1 in GR, no
  shifts, and Value 1 active at the start of each value, line, page, and
  Person Name component;
- ISO_IR 192 (UTF-8, minimal encodings only), GB18030 (2022 edition), and GBK.

Only a single-byte 05/12 separates values, so multi-byte characters containing
5CH are never split; under ISO_IR 13 that byte is YEN SIGN inside ST, LT, and UT.
Decoding uses tables generated by `Scripts/generate-character-set-tables.py`
and bundled with the package, so macOS, iOS, and Linux behave identically. The
writer designates a character set just before its first use in each line,
value, or component and restores the Value 1 sets before every delimiter and
Control Character. The reader also accepts escape sequences for DICOM-defined
sets that the declaration does not list.

Unknown or invalid declarations (an unknown Defined Term, a multi-byte set as
Value 1, Code Extensions combined with ISO_IR 192, GB18030, or GBK) remain
observable as unsupported and are never decoded as UTF-8. Bytes that the
declared repertoire cannot represent make the value undecodable rather than
partially decoded. Nested Data Sets inherit the enclosing repertoire and may
override it locally without affecting sibling Items.

Qualification uses the PS3.5 Annex H, I, J, and K examples byte for byte and
the DCMTK character-set test files, whose decoding matches pydicom 3.0.2.

## Security

### Secure Transport Connection Profiles (PS3.15 B.12, B.13)

`DICOMTLSConfiguration.client` and `.server` apply the BCP 195 RFC 8996, 9325
TLS Secure Transport Connection Profile (B.12) with the algorithm restrictions
of the Modified profile (B.13). The retired B.9 to B.11 profiles are not
offered.

| Requirement | Behavior |
| --- | --- |
| Protocol versions | <ul><li>TLS 1.2 and TLS 1.3; clients offer 1.3 first and servers prefer it</li><li>SSL, TLS 1.0, and TLS 1.1 refused</li></ul> |
| TLS 1.2 cipher suites | <ul><li>TLS_ECDHE_ECDSA/RSA_WITH_AES_256_GCM_SHA384</li><li>TLS_ECDHE_ECDSA/RSA_WITH_CHACHA20_POLY1305_SHA256</li><li>TLS_ECDHE_ECDSA/RSA_WITH_AES_128_GCM_SHA256</li><li>No CBC, RC4, NULL, static RSA or DH key exchange, MD5, or SHA-1</li></ul> |
| TLS 1.3 cipher suites | TLS_AES_256_GCM_SHA384, TLS_CHACHA20_POLY1305_SHA256, TLS_AES_128_GCM_SHA256 |
| Authentication | <ul><li>Clients verify the server chain and host name (DNS or IP subject alternative name); relaxing either is explicit</li><li>Servers support mutual authentication with <code>pemClientTrustRootsFile</code>; the verified client certificate reaches services as <code>DICOMServiceContext.peerCertificate</code></li></ul> |
| Key management | PEM certificate chains, private keys, and trust roots from files, or any NIOSSL source through <code>DICOMTLSConfiguration(configuration:)</code>, which applies no profile |
| Session | Each PDU trace record of a TLS connection carries the version negotiated and the peer certificate, once the handshake is done (<code>DICOMTLSSession</code>); the cipher suite is not reported |
| Ports | Configured per server and remote node; 2762 (dicom-tls) is recommended. A TLS server accepts only TLS |
| Provider reasons | A handshake or integrity failure drops the connection and ends the association with <code>DICOMNetworkError.tls</code>, carrying the TLS error; TLS data received on a plain connection is reported the same way |

C-MOVE destinations and Storage Commitment SCUs are reached with
`DICOMServerConfiguration.clientTLS` when their node uses TLS, or with the
node's own configuration (`DICOMRemoteNode.tls`) when it has one.

### De-identification (PS3.15 Annex E)

`DICOMDeidentifier` and `DcmAnonymize` de-identify with the Basic Application
Level Confidentiality Profile, from Tables E.1-1 and E.3.10-1 of PS3.15 2026d
read by `Scripts/generate-dicom-deidentification.py`.

| Requirement | Behavior |
| --- | --- |
| Attributes | <ul><li>The 657 rows of Table E.1-1, wherever the attributes appear, in Sequence Items too</li><li>Repeating groups: curves (50xx), overlay data and comments (60xx)</li><li>Group 0004 and group lengths removed</li></ul> |
| Actions | <ul><li>D: dummy value of the VR; Z: empty; X: removed; K: kept; U: UID replaced</li><li>X/Z, X/D, Z/D, X/Z/D, X/Z/U*: D for Type 1, Z for Type 2, X otherwise, from the Type in the IOD of the SOP Class (PS3.3)</li><li>A Sequence given a dummy keeps its Items, whose attributes are de-identified</li></ul> |
| UIDs | 2.25 UIDs from 128 bits of HMAC-SHA-256 of the original under a key: consistent for every instance de-identified with the same key, File Meta Information included |
| Private attributes | <ul><li>Removed</li><li>Retain Safe Private: the 479 attributes of Table E.3.10-1 kept, by Private Creator, with their Private Creator</li></ul> |
| Options | <ul><li>Retain Safe Private, UIDs, Device Identity, Institution Identity, Patient Characteristics, Longitudinal Full Dates, Longitudinal Modified Dates (dates shifted by a number of days)</li><li>Clean Descriptors, Structured Content, Graphics: through a cleaner the application provides, or <code>DICOMTextCleaner</code>, which replaces the identifying values of the data set (patient's names, identifiers, birth date in common forms, accession number, persons, and the institution and device unless retained) found as whole words in text values; binary values such as Overlay Data are left to the Basic Profile's action, as is every attribute without a cleaner; the attributes of Table E.1-1 inside a cleaned Sequence keep their own action</li><li>A Clean option is declared only when its cleaning was applied to an attribute</li><li>When several selected options act on an attribute, K wins over C: PS3.15 does not order them</li></ul> |
| Overrides | <ul><li>An action per attribute, by tag or, for a private attribute, by group, Private Creator and element, before the profile and its options: keep, empty, remove, a value (with <code>{hash}</code>, a pseudonym of the original value from HMAC-SHA-256 under the key), dates shifted, UIDs replaced</li><li>A private attribute kept keeps its Private Creator</li><li><code>plannedAction(forTag:)</code> gives the action of an attribute and its origin, override, option or Basic Profile, without a data set</li></ul> |
| Records | Patient Identity Removed (0012,0062) YES; De-identification Method (0012,0063); De-identification Method Code Sequence (0012,0064) with the CID 7050 codes of the profile and options; Longitudinal Temporal Information Modified (0028,0303) |
| File Meta Information | Replaced with a description of DcmSwift, keeping the Transfer Syntax; the preamble is zeroed |
| Not claimed | <ul><li>Clean Pixel Data and Clean Recognizable Visual Features: Pixel Data is not inspected</li><li>The Encrypted Attributes Data Set</li></ul> |

The table matches the 2026c edition of Kitware's dicom-anonymizer except for
one attribute added in 2026d, (3004,007F). De-identified by both tools, the
pydicom test files and a private corpus (196 files, 3,908 attribute outcomes)
end the same, dicom-anonymizer resolving compound actions without the IOD.
De-identification adds no IOD finding on those files.

### Audit trail (PS3.15 A.5 to A.7)

`DICOMAuditMessage` builds the fifteen audit messages of A.5.3 as XML of the
DICOM Audit Message Schema (A.5.1); `DICOMAuditSyslogSender` sends them to a
syslog collector.

| Requirement | Behavior |
| --- | --- |
| Message format | <ul><li>Every message of A.5.3, with the event, participants, roles, and objects of its table; code meanings from PS3.16</li><li>No empty element or attribute; EventDateTime in UTC with fractional seconds</li><li>DICOM applications identified by process, with their AE titles as <code>AETITLES=</code> (A.5.2.1)</li></ul> |
| Events detected by DcmServer | <ul><li>Application Activity: start and stop, including on SIGINT and SIGTERM</li><li>DICOM Instances Transferred: each instance received by C-STORE or STOW-RS, created or read (already held), and instances sent by WADO-RS</li><li>Query: C-FIND, with the identifier in its Transfer Syntax, and QIDO-RS</li><li>Begin Transferring DICOM Instances: C-MOVE and C-GET</li><li>Security Alert, Node Authentication: rejected associations</li><li>User Authentication, Login: associations with a user identity</li></ul> |
| Transport | <ul><li>SYSLOG-TLS (RFC 5425, A.6), with the TLS profile of B.12, port 6514 by default</li><li>SYSLOG-UDP (RFC 5426, A.7), port 514 by default</li><li>RFC 5424 messages: PRI 85 (facility 10, severity 5), MSGID DICOM+RFC3881, no structured data, the XML in UTF-8 with its byte order mark</li></ul> |
| Configuration | <code>DcmServer --audit tls://host[:port] --audit udp://host[:port]</code>, <code>--audit-tls-ca</code>, <code>--audit-tls-certificate</code>, <code>--audit-tls-key</code>, <code>--audit-source-id</code>; in the library, <code>DICOMServerConfiguration.audit</code> and <code>DICOMArchiveServices(audit:)</code> |
| Extensions and size | No schema extension. TLS messages have no size limit; UDP messages longer than a datagram are truncated by the network |
| Not done | Receiving audit messages; buffering messages while a collector is unreachable (they are logged as errors) |

`Scripts/crosscheck/audit_syslog.py` runs DcmServer against a TLS and UDP
collector: every message it sends, from storage, query, retrieval, a
rejected association, start, and stop, is parsed by syslog-rfc5424-parser
and accepted by the schema of A.5.1 read from the DocBook.

### Digital Signatures (PS3.15 Annex C, PS3.3 C.12.1.1.3)

`DICOMDigitalSigner` creates, and `DICOMSignatureVerification` verifies,
Digital Signatures of the Base RSA Digital Signature Profile (C.1).

| Requirement | Behavior |
| --- | --- |
| Signing | <ul><li>RSA PKCS #1 v1.5 with SHA-1, SHA-256 (default), SHA-384, or SHA-512; an X.509 certificate, X509_1993_SIG</li><li>At the top level or in a Sequence Item, of chosen Data Elements or of all that may be signed</li><li>Explicit VR Little Endian MAC calculation, or the Transfer Syntax of encapsulated Pixel Data</li><li>Optional Digital Signature Purpose Code Sequence</li></ul> |
| Verification | <ul><li>Every signature, at any depth, with RIPEMD-160, MD5, SHA-1, SHA-256, SHA-384, or SHA-512, as C.1 requires of validators</li><li>Reports the signer, the signed Data Elements, the MAC ID, MAC Transfer Syntax, purpose, Digital Signature DateTime, Certified Timestamp Type, and valid, invalid, or unverifiable</li><li>Why a signature is invalid: MAC mismatch (the Signature opens with the key, the signed data changed), signature mismatch (it does not open with the key), signed Data Elements missing, no Signature; unverifiable: MAC Algorithm, MAC Transfer Syntax, certificate type, or key not supported</li><li>The Certificate of Signer: subject, issuer, serial number, validity dates, self-signed or not, RSA key size; on Apple platforms, optionally evaluated against the system trust settings (Security framework, no network fetch), an untrusted certificate leaving the signature valid</li></ul> |
| Profiles | Signing every Data Element that may be signed covers the minimum attributes of the Creator (C.2) and Authorization (C.3) profiles; the SR profile (C.4) is not enforced. Verification names the profiles a signature meets as far as the data set shows: Base RSA, and Creator and Authorization RSA when every Data Element of the top level that may be signed is signed |
| Not done | Verifying certified timestamps; certificate chains beyond the Certificate of Signer, revocation lists, and trust evaluation off Apple platforms; signing with RIPEMD-160 or MD5 |

On the pydicom test files and a private corpus (1,436 checks), signatures
are exchanged both ways with DCMTK 3.7.0's dcmsign, and both reject a changed
file. Where they disagree, on 8 files with large Sequences or Implicit VR,
an independent reading of the MAC rules over the raw bytes, with pydicom,
sides with DcmSwift. Before signing, DcmSwift trims the excess padding of
text values, which DCMTK drops when it reads them.

### Encrypted attributes (PS3.3 C.12.1.1.4, PS3.15 E.1.1)

`DICOMEncryptedAttributes` writes and reads the Encrypted Attributes
Sequence (0400,0500); `DICOMDeidentifier.encryptionRecipients` uses it to keep
the original values of de-identified attributes.

| Requirement | Behavior |
| --- | --- |
| Content | An Encrypted Attributes Data Set: the Modified Attributes Sequence (0400,0550) with one Item holding every top-level attribute removed or changed, wholly, in Explicit VR Little Endian |
| Envelope | CMS Enveloped-data (RFC 5652): AES-256-CBC content encryption (RFC 3565); RSA key transport, PKCS #1 v1.5 (RFC 3370) or RSAES-OAEP (RFC 3560), one recipient per certificate, identified by issuer and serial number |
| Reading | AES-128, AES-192, or AES-256-CBC; PKCS #1 v1.5 or OAEP key transport; DER or BER (indefinite lengths); several Items overlaid |
| Not done | Triple-DES content encryption, key agreement, and symmetric key-encryption keys |

`openssl cms` opens the envelopes DcmAnonymize writes, and DcmAnonymize opens
those `openssl cms` makes, with both key transports.

### Other security profiles

The Attribute Confidentiality Profiles other than the Basic Application
Level Confidentiality Profile are not claimed. User Identity negotiation is
passed to an application hook (`DICOMServerConfiguration.authenticate`), which
decides on acceptance. Applications embedding DcmSwift remain responsible for
access control, persistence, and audit.

## Validation boundaries

Dictionary lookup and binary parsing do not establish IOD conformance, which
`DICOMIODValidator` checks separately and partially: conditions in prose
and application profiles are not validated yet. A successfully parsed file
must therefore not be reported as clinically or semantically conformant solely
on that basis.

## Qualification policy

A capability moves from planned to supported only when it has normative test
vectors, malformed-input tests, round-trip tests where applicable, and an
interoperability result against an independent DICOM implementation. This
document and the executable capability registry must change together.
