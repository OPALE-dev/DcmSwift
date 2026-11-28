"""Synthetic grayscale fixtures of DcmSwift and what pydicom 3.0.2
computes at each stage of the grayscale pipeline (PS3.3 C.11, PS3.4 N.2.1).

python -I Scripts/crosscheck/grayscale_pipeline.py Tests/DcmSwiftTests/CIResources

Each file is a 64 x 1 MONOCHROME image whose pixels span the stored range.
The JSON gives, per file and per pixel: the stored value, the Modality value
(apply_modality_lut), the VOI output as a fraction of its range
(apply_voi_lut, or apply_windowing), and the Presentation output as a
fraction (apply_presentation_lut when the file has one)."""
import hashlib
import json
import os
import sys

import numpy
from pydicom.dataset import Dataset, FileMetaDataset
from pydicom.pixels import apply_modality_lut, apply_voi_lut, apply_presentation_lut
from pydicom.uid import ExplicitVRLittleEndian, SecondaryCaptureImageStorage

out = sys.argv[1]
os.makedirs(out, exist_ok=True)


def image(name, values, *, signed=False, bits=12, photometric="MONOCHROME2", **attributes):
    ds = Dataset()
    ds.file_meta = FileMetaDataset()
    ds.file_meta.TransferSyntaxUID = ExplicitVRLittleEndian
    ds.file_meta.MediaStorageSOPClassUID = SecondaryCaptureImageStorage
    ds.file_meta.MediaStorageSOPInstanceUID = "2.25.%d" % int(hashlib.sha256(name.encode()).hexdigest()[:24], 16)
    ds.SOPClassUID = SecondaryCaptureImageStorage
    ds.SOPInstanceUID = ds.file_meta.MediaStorageSOPInstanceUID
    ds.Modality = "OT"
    ds.PatientName = "SYNTHETIC^GRAYSCALE"
    ds.Rows, ds.Columns = 1, len(values)
    ds.SamplesPerPixel = 1
    ds.PhotometricInterpretation = photometric
    ds.BitsAllocated, ds.BitsStored, ds.HighBit = 16, bits, bits - 1
    ds.PixelRepresentation = 1 if signed else 0
    for keyword, value in attributes.items():
        setattr(ds, keyword, value)
    array = numpy.array(values, dtype=numpy.int16 if signed else numpy.uint16).reshape(1, -1)
    ds.PixelData = array.tobytes()
    ds.save_as(os.path.join(out, name + ".dcm"), enforce_file_format=True)
    return ds, array


def lut(first, bits, entries, *, sequence_keyword=None):
    item = Dataset()
    item.LUTDescriptor = [len(entries) if len(entries) < 65536 else 0, first, bits]
    item.add_new(0x00283006, "US", [int(e) for e in entries])
    return item


def fraction(values, low, high):
    return [float((v - low) / (high - low)) for v in numpy.ravel(values)]


reference = {}
ramp12 = list(numpy.linspace(0, 4095, 64).astype(int))

# 1. Rescale and a LINEAR window.
ds, a = image("grayscale-rescale-window", ramp12, RescaleSlope="2", RescaleIntercept="-1024",
              RescaleType="HU", WindowCenter="40", WindowWidth="400")
m = apply_modality_lut(a, ds)
v = apply_voi_lut(m.astype(float), ds)
reference["grayscale-rescale-window"] = {"stored": ramp12, "modality": numpy.ravel(m).tolist(),
                                                 "voi": fraction(v, -1024, 4095 * 2 - 1024)}

# 2. A Modality LUT, then a VOI LUT.
mod_entries = [min(65535, int(i * i / 4095)) for i in range(4096)]  # a curve on 16 bits
# 16-bit entries: with 8-bit entries, pydicom 3.0.2 apply_voi indexes the
# table through a uint8 array, so an input above 255 wraps (264 reads entry 8).
voi_entries = [int(65535 * (i / 4095) ** 0.5) for i in range(4096)]
modality_item = lut(0, 16, mod_entries)
modality_item.ModalityLUTType = "OD"
voi_item = lut(0, 16, voi_entries)
voi_item.LUTExplanation = "SQRT"
ds, a = image("grayscale-luts", ramp12, ModalityLUTSequence=[modality_item], VOILUTSequence=[voi_item])
m = apply_modality_lut(a, ds)
v = apply_voi_lut(m, ds, index=0)
reference["grayscale-luts"] = {"stored": ramp12, "modality": numpy.ravel(m).tolist(), "voi": fraction(v, 0, 65535)}

# 3. MONOCHROME1, a signed image and a SIGMOID window.
signed = list(numpy.linspace(-2048, 2047, 64).astype(int))
ds, a = image("grayscale-monochrome1-sigmoid", signed, signed=True, photometric="MONOCHROME1",
              RescaleSlope="1", RescaleIntercept="0", WindowCenter="0", WindowWidth="1000", VOILUTFunction="SIGMOID")
m = apply_modality_lut(a, ds)
v = apply_voi_lut(m.astype(float), ds)
low, high = -2048, 2047
reference["grayscale-monochrome1-sigmoid"] = {"stored": signed, "modality": numpy.ravel(m).tolist(),
                                              "voi": fraction(v, low, high)}

# 4. A LINEAR_EXACT window and Presentation LUT Shape INVERSE.
ds, a = image("grayscale-shape-inverse", ramp12, WindowCenter="2048", WindowWidth="2048",
              VOILUTFunction="LINEAR_EXACT", PresentationLUTShape="INVERSE")
m = apply_modality_lut(a, ds)
v = apply_voi_lut(m.astype(float), ds)
reference["grayscale-shape-inverse"] = {"stored": ramp12, "modality": numpy.ravel(m).tolist(),
                                        "voi": fraction(v, 0, 4095), "presentation": [1 - f for f in fraction(v, 0, 4095)]}

# 5. A Presentation LUT Sequence after a window.
presentation_entries = [int(65535 * (i / 255) ** 2) for i in range(256)]
ds, a = image("grayscale-presentation-lut", ramp12, WindowCenter="2048", WindowWidth="4096",
              PresentationLUTSequence=[lut(0, 16, presentation_entries)])
m = apply_modality_lut(a, ds)
v = apply_voi_lut(m.astype(float), ds)
# The Presentation LUT takes the VOI output on its 256 entries (PS3.3 C.11.6.1).
voi = fraction(v, 0, 4095)
p = apply_presentation_lut(numpy.round(numpy.array(voi) * 255).astype(int).reshape(1, -1), ds)
reference["grayscale-presentation-lut"] = {"stored": ramp12, "modality": numpy.ravel(m).tolist(), "voi": voi,
                                           "presentation": fraction(p, 0, 65535)}

with open(os.path.join(out, "grayscale-pydicom.json"), "w") as f:
    json.dump(reference, f, indent=1, default=lambda o: o.item())
print(sorted(reference))
