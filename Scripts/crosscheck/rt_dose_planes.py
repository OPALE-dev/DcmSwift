"""Cross-check DcmSwift's dose sampling with dicompyler-core.

  rt_dose_planes.py BUILD_DIR RTDOSE...

Run with a Python that has dicompyler-core and pydicom 2. BUILD_DIR holds
DcmRT. For each RT Dose, at the z of every frame and halfway between two
frames, the dose DcmRT --dose-plane gives at the voxel centres
(DICOMRTDoseGrid.dose(at:)) is compared with dicompyler-core's
GetDoseGrid(z), which interpolates linearly between frames, times Dose Grid
Scaling; and a z outside the grid must give no dose in either. Exits 1 on
any difference above 1e-6 Gy.
"""
import json
import subprocess
import sys

import numpy as np
from dicompylercore import dicomparser


def ours(build, path, z):
    out = subprocess.run([f"{build}/DcmRT", path, f"--dose-plane={z!r}"], check=True, capture_output=True, text=True)
    return json.loads(out.stdout)["dose"]


def main():
    build, paths = sys.argv[1], sys.argv[2:]
    failures = 0
    for path in paths:
        parser = dicomparser.DicomParser(path)
        scaling = float(parser.ds.DoseGridScaling)
        offsets = [float(v) for v in parser.ds.GridFrameOffsetVector]
        origin = float(parser.ds.ImagePositionPatient[2])
        planes = sorted(origin + v if offsets[0] == 0 else v for v in offsets)
        checked = 0
        for z in planes + [(a + b) / 2 for a, b in zip(planes, planes[1:])]:
            theirs = np.asarray(parser.GetDoseGrid(z)) * scaling
            mine = np.asarray(ours(build, path, z), dtype=float)
            if theirs.shape != mine.shape or not np.allclose(theirs, mine, atol=1e-6):
                print(f"{path} z={z}: largest difference {np.nanmax(np.abs(theirs - mine)) if theirs.shape == mine.shape else 'shape'}")
                failures += 1
            checked += mine.size
        outside = planes[-1] + 50
        if len(parser.GetDoseGrid(outside)) or any(v is not None for row in ours(build, path, outside) for v in row):
            print(f"{path}: a dose outside the grid at z={outside}")
            failures += 1
        print(f"{path}: {checked} doses on {2 * len(planes) - 1} planes")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
