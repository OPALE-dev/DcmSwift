# DcmIzer

Convert an image to DICOM: a Secondary Capture Image, single-frame or
multi-frame, or a VL Photographic Image.

```sh
DcmIzer scan.png scan.dcm
DcmIzer --photograph photo.jpg photo.dcm
DcmIzer --context image-of-the-study.dcm pages.tif pages.dcm
DcmIzer --pages-apart pages.tif pages/
```

A baseline or extended sequential JPEG file is kept as it is, the one
Fragment of encapsulated Pixel Data under JPEG Baseline or JPEG Extended;
any other image that ImageIO reads (PNG, TIFF, progressive JPEG, HEIC, …) is
decoded and stored native, grayscale in 8 or 16 bits, color in sRGB, a
transparent image laid over white. The pages of a multi-page TIFF make the
frames of one multi-frame Secondary Capture, or one instance each with
`--pages-apart`.

`--context` copies the patient and the study of a DICOM file; without it,
a new study is made with empty patient attributes. Image decoding needs
ImageIO, on Apple platforms. See ``DICOMDicomizedImage``.
