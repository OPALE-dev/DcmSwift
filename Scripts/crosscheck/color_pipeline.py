"""Synthetic color fixtures of DcmSwift and what pydicom 3.0.2 computes at
each stage of the color pipeline (PS3.3 C.7.6.3.1.2, C.7.6.3.1.5, C.7.9).

python -I Scripts/crosscheck/color_pipeline.py Tests/DcmSwiftTests/CIResources

color-ybr-full.dcm is a 16 x 2 YBR_FULL image, Planar Configuration 1;
color-ybr-full-422.dcm a 16 x 2 YBR_FULL_422 one; color-palette-segmented.dcm a
16 x 2 PALETTE COLOR image whose 16-bit palettes are segmented. The JSON
gives, per file and per pixel: the stored samples (pixel_array, chroma
shared by each pair for 4:2:2), and the RGB that convert_color_space or
apply_color_lut returns."""
import hashlib
import json
import os
import sys

import numpy
from pydicom.dataset import Dataset, FileMetaDataset
from pydicom.pixels import apply_color_lut, convert_color_space
from pydicom.uid import ExplicitVRLittleEndian, SecondaryCaptureImageStorage

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
rows, columns = 2, 16
pixels = rows * columns


def image(name, photometric, samples, data, **attributes):
    ds = Dataset()
    ds.file_meta = FileMetaDataset()
    ds.file_meta.TransferSyntaxUID = ExplicitVRLittleEndian
    ds.file_meta.MediaStorageSOPClassUID = SecondaryCaptureImageStorage
    ds.file_meta.MediaStorageSOPInstanceUID = "2.25.%d" % int(hashlib.sha256(name.encode()).hexdigest()[:24], 16)
    ds.SOPClassUID = SecondaryCaptureImageStorage
    ds.SOPInstanceUID = ds.file_meta.MediaStorageSOPInstanceUID
    ds.Modality = "OT"
    ds.PatientName = "SYNTHETIC^COLOR"
    ds.Rows, ds.Columns = rows, columns
    ds.SamplesPerPixel = samples
    ds.PhotometricInterpretation = photometric
    ds.BitsAllocated, ds.BitsStored, ds.HighBit, ds.PixelRepresentation = 8, 8, 7, 0
    if samples > 1:
        ds.PlanarConfiguration = attributes.pop("PlanarConfiguration", 0)
    for keyword, value in attributes.items():
        setattr(ds, keyword, value)
    ds.PixelData = bytes(data)
    ds.save_as(os.path.join(out, name + ".dcm"), enforce_file_format=True)
    # The samples as stored: pydicom converts YBR to RGB by default.
    ds.pixel_array_options(as_rgb=False)
    return ds


reference = {}
# A sweep of Y, Cb and Cr: dark to light, every hue.
y = numpy.linspace(16, 235, pixels).astype(numpy.uint8)
cb = (128 + 100 * numpy.sin(numpy.linspace(0, 6.28, pixels))).astype(numpy.uint8)
cr = (128 + 100 * numpy.cos(numpy.linspace(0, 6.28, pixels))).astype(numpy.uint8)

# 1. YBR_FULL, planes one after the other.
ds = image("color-ybr-full", "YBR_FULL", 3, numpy.concatenate([y, cb, cr]), PlanarConfiguration=1)
stored = ds.pixel_array.reshape(-1, 3)
rgb = convert_color_space(ds.pixel_array, "YBR_FULL", "RGB").reshape(-1, 3)
reference["color-ybr-full"] = {"stored": stored.tolist(), "rgb": rgb.tolist()}

# 2. YBR_FULL_422: Y1 Y2 Cb Cr for each horizontal pair.
data = []
for pair in range(pixels // 2):
    data += [y[2 * pair], y[2 * pair + 1], cb[2 * pair], cr[2 * pair]]
ds = image("color-ybr-full-422", "YBR_FULL_422", 3, data)
stored = ds.pixel_array.reshape(-1, 3)
rgb = convert_color_space(ds.pixel_array, "YBR_FULL", "RGB").reshape(-1, 3)
reference["color-ybr-full-422"] = {"stored": stored.tolist(), "rgb": rgb.tolist()}

# 3. PALETTE COLOR with segmented 16-bit palettes: discrete and linear
# segments (PS3.3 C.7.9.2).
red = [0, 1, 0, 1, 255, 65535]
green = [0, 1, 0, 1, 127, 32768, 1, 128, 0]
blue = [0, 1, 65535, 1, 255, 0]
indices = numpy.linspace(0, 255, pixels).astype(numpy.uint8)
attributes = {}
for color, words in (("Red", red), ("Green", green), ("Blue", blue)):
    attributes[f"{color}PaletteColorLookupTableDescriptor"] = [256, 0, 16]
ds = image("color-palette-segmented", "PALETTE COLOR", 1, indices, **attributes)
for color, words, tag in (("Red", red, 0x00281221), ("Green", green, 0x00281222), ("Blue", blue, 0x00281223)):
    ds.add_new(tag, "OW", numpy.array(words, dtype="<u2").tobytes())
ds.save_as(os.path.join(out, "color-palette-segmented.dcm"), enforce_file_format=True)
ds.pixel_array_options(as_rgb=False)
entries = apply_color_lut(ds.pixel_array, ds).reshape(-1, 3)
reference["color-palette-segmented"] = {"stored": [[int(i)] for i in ds.pixel_array.ravel()], "entries": entries.tolist()}

with open(os.path.join(out, "color-pydicom.json"), "w") as f:
    json.dump(reference, f, indent=1, default=lambda o: o.item())
print(sorted(reference))
