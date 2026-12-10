# DcmValidate

Validate DICOM files against the IODs of PS3.3.

```sh
DcmValidate image.dcm
DcmValidate study/ --recursive --quiet
```

For each file, DcmValidate finds the IOD of its SOP Class UID, then reports,
each with its severity, its module, and the part of the Standard that states
the rule:

- errors: the attributes that are missing or empty, the values outside the
  Enumerated Values, the codes outside a non-extensible Defined Context Group;
- warnings: the values outside the Defined Terms, the codes outside a
  Baseline or an extensible Defined Context Group;
- information: the standard attributes no module of the IOD holds.

```text
image.dcm: 2 error, 1 warning, 1 information against CT Image IOD Module Table
  error: Patient: (0010,0020) is missing (Type 2) [PS3.3 Table C.7-1]
  error: Image Pixel: (0028,0103) has the value "2", not one of the Enumerated Values 0000H, 0001H [PS3.3 Table C.7-11c]
  warning: NM/PET Patient Orientation: (0054,0414) has the code (F-10470, SRT, "headfirst"), not in the Baseline Context Group CID 21 "Patient Equipment Relationship" [PS3.3 Table C.8-5, PS3.16 CID 21]
  information: CT Image IOD Module Table: (0018,1623) is in no module of the IOD; a Standard Extended SOP Class may add it [PS3.3 Section A.3.3]
```

Then the Pixel Data is checked against the attributes that describe it
(``DICOMPixelDataCheck``): its length and padding, samples with bits set
outside Bits Stored, Smallest and Largest Image Pixel Value, Pixel Padding
Value, and the Overlay Planes. Nothing is corrected:

```text
  error: pixel data (7FE0,0010): Pixel Data holds 48 bytes; Rows 4, Columns 4, Samples per Pixel 1, Bits Allocated 16 and Number of Frames 2 require 64: 16 bytes are missing [PS3.5 8.1.1]
  warning: pixel data (0028,0107): Largest Image Pixel Value is 4095; the largest stored value is 900 [PS3.3 C.7.6.3]
```

| Option | Effect |
| --- | --- |
| `--recursive` | Also validates the files of subdirectories |
| `--quiet` | Prints only the files with findings |
| `--lossless` | Verifies lossless compression: each frame is decoded, encoded again in the same Transfer Syntax, decoded and compared |
| `--summary` | Prints the number of findings of each kind and severity, and of the absent attributes whose condition, in prose, was not evaluated |

A file without errors is valid, its warnings and information listed after
it, as `image.dcm: valid CT Image IOD Module Table, 1 warning, 0 information`.
The exit status is 1 when a file has errors or cannot be read; warnings and
information do not change it. The rules checked, and those not checked yet,
are in <doc:Conformance>.
