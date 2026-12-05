"""Cross-check the FRACTIONAL and LABELMAP Segmentations and the Parametric
Maps DcmSwift makes with highdicom.

  seg_made_highdicom.py

Runs the round-trip tests of DcmSwiftSegmentationTests with DCMSWIFT_SEG_EXPORT
set to a new temporary folder, where they write what they make, then reads
each file with highdicom (highdicom.seg.segread,
highdicom.pm.ParametricMap.from_dataset) and checks:

1. FRACTIONAL: type, Maximum Fractional Value, stored values, source images,
   and the volume highdicom rescales to 0 to 1;
2. LABELMAP on 8 and 16 bits, with and without a palette: the labels of each
   frame, the segments, the volume highdicom makes, and the Palette Color
   Lookup Table entries as highdicom applies them;
3. Parametric Maps in float, double, and integer with a Real World Value
   Mapping: the real-world values, the volume, and the units.
Exits 1 on any failure. Needs highdicom (pip install highdicom); run
swift build --build-tests first.
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import highdicom as hd
import numpy as np
import pydicom

TESTS = ["testFractionalRoundTrip", "testLabelMapRoundTrip", "testParametricMapFloatRoundTrip",
         "testParametricMapIntegerRoundTrip"]
failures = 0


def check(name, condition, detail=""):
    global failures
    print(("ok   " if condition else "FAIL ") + name + (" " + detail if detail else ""))
    if not condition:
        failures += 1


def main():
    root = Path(__file__).resolve().parents[2]
    folder = Path(tempfile.mkdtemp(prefix="dcmswift-seg-made-"))
    try:
        env = dict(os.environ, DCMSWIFT_SEG_EXPORT=str(folder))
        for test in TESTS:
            run = subprocess.run(["swift", "test", "--skip-build", "--filter", f"DcmSwiftSegmentationTests/{test}"],
                                 cwd=root, env=env, capture_output=True, text=True)
            if run.returncode != 0:
                print(run.stdout[-3000:], run.stderr[-3000:])
                return 1
        compare(folder)
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    print("failures:", failures)
    return 1 if failures else 0


def compare(folder):
    def seg(name):
        path = folder / f"{name}.dcm"
        if not path.exists():
            check(f"{name} written", False)
            return None
        try:
            s = hd.seg.segread(path)
        except Exception as error:
            check(f"{name} read by highdicom", False, repr(error))
            return None
        check(f"{name} read by highdicom", True, f"{s.SegmentationType} {s.SOPClassUID}")
        return s

    ramp = np.round(np.arange(9) / 8 * 200).astype(int).reshape(3, 3)
    s = seg("fractional")
    if s is not None:
        check("fractional type", s.segmentation_type.value == "FRACTIONAL" and s.segmentation_fractional_type.value == "OCCUPANCY")
        check("fractional maximum", int(s.MaximumFractionalValue) == 200)
        pixels = s.pixel_array  # frames as stored
        check("fractional frame 0", np.array_equal(pixels[0], ramp), str(pixels[0].tolist()))
        check("fractional frame 2", np.all(pixels[2] == 100))
        check("fractional sources", len(s.get_source_image_uids()) == 3)
        volume = s.get_volume(combine_segments=False, rescale_fractional=True)
        check("fractional as a volume, rescaled", abs(float(volume.array.max()) - 1.0) < 1e-6, str(volume.array.shape))

    labels = [[0, 1, 0, 1, 1, 1, 0, 1, 0], [2, 0, 0, 0, 0, 0, 0, 0, 2], [0] * 9]
    for name in ["labelmap", "labelmap-palette"]:
        s = seg(name)
        if s is None:
            continue
        check(f"{name} type", s.segmentation_type.value == "LABELMAP")
        pixels = s.pixel_array
        check(f"{name} labels", np.array_equal(pixels.reshape(3, 9), np.array(labels)), str(pixels.reshape(3, 9).tolist()))
        check(f"{name} segments", [x.SegmentLabel for x in s.SegmentSequence] == ["cross", "corner"])
        try:
            volume = s.get_volume(combine_segments=True)
            # highdicom stacks the frames along its own slice axis: from z = 4 down to z = 0 here (affine).
            check(f"{name} as a volume", np.array_equal(volume.array.reshape(3, 9)[::-1], np.array(labels)) and volume.affine[2][0] < 0,
                  str(volume.array.shape))
        except Exception as error:
            check(f"{name} as a volume", False, repr(error))
        if name == "labelmap-palette":
            check("palette photometric", s.PhotometricInterpretation == "PALETTE COLOR")
            red = np.frombuffer(s.RedPaletteColorLookupTableData, dtype="<u2").tolist()
            blue = np.frombuffer(s.BluePaletteColorLookupTableData, dtype="<u2").tolist()
            check("palette entries", red == [0, 65535, 0] and blue == [0, 0, 65535], f"{red} {blue}")
            lut = hd.PaletteColorLUTTransformation(
                red_lut=hd.PaletteColorLUT(0, np.array(red, dtype=np.uint16), "red"),
                green_lut=hd.PaletteColorLUT(0, np.frombuffer(s.GreenPaletteColorLookupTableData, dtype="<u2"), "green"),
                blue_lut=hd.PaletteColorLUT(0, np.array(blue, dtype=np.uint16), "blue"))
            check("palette applied by highdicom", lut.apply(np.array([[1, 2]], dtype=np.uint8)).tolist() == [[[65535, 0, 0], [0, 0, 65535]]])

    s = seg("labelmap-16")
    if s is not None:
        check("labelmap-16 labels", s.pixel_array.reshape(3, 9)[0].tolist() == [0, 1, 2, 255, 256, 299, 300, 0, 0])

    def pm(name, expected, tolerance):
        path = folder / f"{name}.dcm"
        if not path.exists():
            check(f"{name} written", False)
            return
        dataset = pydicom.dcmread(path)
        try:
            m = hd.pm.ParametricMap.from_dataset(dataset)
        except Exception as error:
            check(f"{name} read by highdicom", False, repr(error))
            return
        check(f"{name} read by highdicom", True)
        mapping = m.SharedFunctionalGroupsSequence[0].RealWorldValueMappingSequence[0]
        slope, intercept = float(mapping.RealWorldValueSlope), float(mapping.RealWorldValueIntercept)
        stored = m.pixel_array.astype(float)
        values = stored * slope + intercept
        check(f"{name} values", np.allclose(values.reshape(len(expected), 9), np.array(expected), atol=tolerance),
              f"max error {np.abs(values.reshape(len(expected), 9) - np.array(expected)).max():.3g}")
        try:
            volume = m.get_volume()
            check(f"{name} as a volume", volume.array.shape[0] == len(expected), str(volume.array.shape))
        except Exception as error:
            check(f"{name} as a volume", False, repr(error))
        units = mapping.MeasurementUnitsCodeSequence[0].CodeValue
        check(f"{name} units", units in ("g/ml{SUVbw}", "Bq/ml"), units)

    suv = [[slice * 10 + i * 0.25 - 1 for i in range(9)] for slice in range(3)]
    pm("map-float", suv, 1e-5)
    pm("map-double", suv, 1e-12)
    pm("map-integer", [[i * 0.5 for i in range(9)], [2 - i * 0.125 for i in range(9)]], 4 / 65535)


if __name__ == "__main__":
    sys.exit(main())
