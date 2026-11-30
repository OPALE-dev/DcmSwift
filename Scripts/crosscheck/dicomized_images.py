"""Cross-check DcmIzer's images with pydicom and DCMTK.

  dicomized_images.py BUILD_DIR

BUILD_DIR holds DcmIzer and DcmValidate. Needs Pillow, NumPy, and pydicom
(with pylibjpeg or Pillow to decode JPEG), and DCMTK (dcmdjpeg, img2dcm).

For images made here with Pillow (16-bit grayscale PNG, RGBA PNG, a TIFF of
three pages, baseline JPEG in 4:2:0, 4:2:2 and grayscale, progressive JPEG):
1. DcmIzer converts each; DcmValidate finds no error;
2. pydicom decodes the same pixels as Pillow from the source (transparency
   over white; a JPEG within one level, the rounding of two decoders; a
   progressive JPEG, decoded by ImageIO, close to Pillow's decoding);
3. a JPEG kept as it is is the one Fragment, byte for byte, and dcmdjpeg
   decodes it; DCMTK's img2dcm makes the same Transfer Syntax and
   Photometric Interpretation from the same file.
Exits 1 on any failure.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np
import pydicom
from PIL import Image
from pydicom.encaps import generate_fragments

failures = []


def check(condition, message):
    print(("ok   " if condition else "FAIL ") + message)
    if not condition:
        failures.append(message)


def run(*arguments):
    return subprocess.run(arguments, capture_output=True, text=True)


def main(build):
    folder = tempfile.mkdtemp(prefix="dicomized-")
    y, x = np.mgrid[0:300, 0:400]
    rgba = np.zeros((300, 400, 4), np.uint8)
    rgba[..., 0], rgba[..., 1], rgba[..., 2], rgba[..., 3] = x % 256, y % 256, 128, np.where(x < 200, 255, 0)
    rgb = Image.fromarray(np.ascontiguousarray(rgba[..., :3]))
    sources = {}

    def save(name, image, **options):
        path = os.path.join(folder, name)
        image.save(path, **options)
        sources[name] = path

    save("gray16.png", Image.fromarray(((x * 163 + y * 37) % 65536).astype(np.uint16)))
    save("rgba.png", Image.fromarray(rgba))
    pages = [Image.fromarray(((x + 30 * page) % 256).astype(np.uint8)) for page in range(3)]
    save("pages.tif", pages[0], save_all=True, append_images=pages[1:])
    save("s422.jpg", rgb, quality=90, subsampling=1)
    save("s420.jpg", rgb, quality=90, subsampling=2)
    save("gray.jpg", Image.fromarray((x % 256).astype(np.uint8)), quality=95)
    save("progressive.jpg", rgb, quality=90, progressive=True)

    for name, path in sources.items():
        out = path + ".dcm"
        result = run(os.path.join(build, "DcmIzer"), path, out)
        check(result.returncode == 0, f"{name}: DcmIzer {result.stderr.strip()}")
        if result.returncode:
            continue
        valid = run(os.path.join(build, "DcmValidate"), out)
        check(valid.returncode == 0 and ": valid " in valid.stdout, f"{name}: DcmValidate {valid.stdout.strip()[-120:]}")
        ds = pydicom.dcmread(out)
        source = Image.open(path)
        kept = name.endswith(".jpg") and name != "progressive.jpg"
        if name == "pages.tif":
            check(int(ds.NumberOfFrames) == 3 and all(np.array_equal(ds.pixel_array[k], np.array(pages[k])) for k in range(3)),
                  f"{name}: three frames, as the pages")
            continue
        if name == "rgba.png":
            expected = rgba[..., :3].copy()
            expected[rgba[..., 3] == 0] = 255
        else:
            expected = np.array(source.convert("RGB") if ds.SamplesPerPixel == 3 else source)
        error = np.abs(ds.pixel_array.astype(int) - expected.astype(int))
        if name == "progressive.jpg":
            # Decoded by ImageIO here, by Pillow there: chroma upsampling
            # differs at sharp edges, nowhere else.
            check(error.mean() < 1 and np.percentile(error, 95) <= 2,
                  f"{name}: decoded as Pillow does, mean error {error.mean():.2f}")
        else:
            check(error.max() <= (1 if kept else 0), f"{name}: pydicom decodes the source pixels, within {error.max()}")
        if name.endswith(".jpg"):
            check(ds.get("LossyImageCompression") == "01", f"{name}: Lossy Image Compression 01")
        if not kept:
            continue
        # The empty Basic Offset Table, then the one Fragment.
        fragments = list(generate_fragments(ds.PixelData))[1:]
        original = open(path, "rb").read()
        check(len(fragments) == 1 and fragments[0][:len(original)] == original, f"{name}: the file is the one Fragment")
        decoded = run("dcmdjpeg", out, out + ".raw.dcm")
        check(decoded.returncode == 0, f"{name}: dcmdjpeg {decoded.stderr.strip()}")
        reference = out + ".img2dcm.dcm"
        made = run("img2dcm", "-i", "JPEG", path, reference)
        check(made.returncode == 0, f"{name}: img2dcm {made.stderr.strip()}")
        if made.returncode == 0:
            theirs = pydicom.dcmread(reference)
            check(theirs.file_meta.TransferSyntaxUID == ds.file_meta.TransferSyntaxUID
                  and theirs.PhotometricInterpretation == ds.PhotometricInterpretation,
                  f"{name}: as img2dcm, {ds.file_meta.TransferSyntaxUID} {ds.PhotometricInterpretation}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
