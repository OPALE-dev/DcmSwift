This tracked directory is reserved for small synthetic fixtures required by the
unit-test suite. Synthetic RT fixtures are currently assembled deterministically
by the test fixture builders so that their intent remains reviewable in source.

jpeg-*.jpg are synthetic JPEG streams encoded by libjpeg-turbo (imagecodecs
2026.8.16 and Pillow 12.3.0). Each jpeg-*.ref holds the raw samples that
libjpeg-turbo 3.2.0 decodes from it with default settings (8-bit bytes, or
16-bit little endian words for 12-bit streams, RGB interleaved for color), and
jpeg-baseline-cases.json lists their dimensions. DcmSwift must decode them
identically.

jpeg-hier-*.jpg are 45x37 hierarchical streams encoded by the ISO reference
implementation (Thomas Richter's libjpeg, jpeg -y); each jpeg-hier-*.ref holds
that implementation's decoding, and jpeg-hierarchical-cases.json lists the
Transfer Syntax and the tolerance of each case. jpeg-sof11-rgb.jpg is a SOF11
RGB stream from the same encoder (-p -a -c, with a local fix for its missing
quantization table in predictive mode); jpeg-sof11-rgb.ref holds the original,
losslessly coded samples.

jpegls-*.jls are JPEG-LS streams listed in jpegls-cases.json. The "charls"
cases were encoded by CharLS 2.4 (with encoding options none) from the
matching .raw samples; "charls-hp" cases add its HP color transforms; the
"dcmswift" cases, which use restart intervals, were encoded by DcmSwift and
their .raw files hold CharLS's decoding. jpegls-conformance-* come from the
ITU-T T.87 Annex E conformance suite (t8nde0/t8nde3 and their source image).

jpeg2000-*.j2k are listed in jpeg2000-cases.json. The ht_* codestreams were
encoded by OpenJPH 0.31 (through imagecodecs 2026.8.16), independently of the
OpenJPEG decoder under test; jp2_rgb8_padded is an OpenJPEG JP2 file followed
by one padding byte, as in an even-length DICOM fragment. Lossless .raw files
hold the source samples; the lossy one holds OpenJPH's own decoding.

codestream-tiles.j2k was encoded by OpenJPEG 2.5 (opj_compress -t 16,16 -TP R
-n 3 -TLM) from a synthetic 40 × 30 12-bit ramp; codestream-restart.jpg by
libjpeg-turbo 3.2 (cjpeg -restart 1 -quality 80) from the decoding of
jpeg-gray_23x17_q50.jpg. Their expected structure comes from opj_dump, the TLM
marker and djpeg -verbose.

jpegxl-*.jxl are listed in jpegxl-cases.json. They were encoded and decoded by
imagecodecs 2026.8.16 with libjxl 0.12.0; matching .raw files contain the
independently decoded native pixels. The set covers lossless raw codestreams,
a lossless container, lossy coding, and reversible JPEG recompression.

The synthetic DICOM corpus of ../Corpus is not a SwiftPM resource: the corpus
tests read it by path. Scripts/generate-synthetic-corpus.py writes it; another
collection can be named with the DCMSWIFT_INTEROP_CORPUS environment variable.

palettes-pydicom.json gives the 256 red, green and blue entries of each
well-known color palette of PS3.6 annex B, by SOP Instance UID, as pydicom
3.0.2 expands the palette files it distributes
(pydicom.pixels.apply_color_lut on the inputs 0 to 255).

grayscale-*.dcm are synthetic 64 x 1 grayscale images written by pydicom
3.0.2 (Scripts/crosscheck/grayscale_pipeline.py): rescale and window, Modality
and VOI LUTs, MONOCHROME1 with a SIGMOID window, LINEAR_EXACT with an INVERSE
Presentation LUT Shape, and a Presentation LUT Sequence. grayscale-pydicom.json
holds, per pixel, the output of each stage as pydicom computes it
(apply_modality_lut, apply_voi_lut, apply_presentation_lut).

color-*.dcm are synthetic 16 x 2 color images written by pydicom 3.0.2
(Scripts/crosscheck/color_pipeline.py): YBR_FULL with Planar Configuration 1,
YBR_FULL_422, and PALETTE COLOR with segmented 16-bit palettes.
color-pydicom.json holds, per pixel, the stored samples and the RGB that
pydicom's convert_color_space or apply_color_lut returns.

deflated-dcmtk.dcm is grayscale-rescale-window.dcm written in Deflated
Explicit VR Little Endian by DCMTK 3.7.0 (dcmconv +td), an independent
encoder of PS3.5 A.5.
