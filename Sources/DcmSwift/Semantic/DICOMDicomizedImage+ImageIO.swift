#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import Foundation
import ImageIO

extension DICOMDicomizedImage {
    /// The images of a file that ImageIO reads (PNG, TIFF, JPEG, HEIC, BMP,
    /// GIF…): one per page, or a single one for the frames of a multi-page
    /// TIFF when asked.
    ///
    /// A JPEG file DICOM holds as it is (``DICOMJPEGHeader``) is kept so;
    /// anything else is decoded. Grayscale stays grayscale, its samples as
    /// stored, 8 or 16 bits; color is converted to sRGB, 8 or 16 bits; a
    /// transparent image is laid over white.
    ///
    /// - Parameters:
    ///   - url: The image file.
    ///   - kind: The IOD of the instances.
    ///   - pagesAsFrames: Whether the pages of a multi-page file make the
    ///     frames of one instance rather than one instance each; pages of
    ///     different sizes or kinds stay apart.
    /// - Returns: The images, in page order.
    /// - Throws: ``Failure`` when the file cannot be read as an image.
    public static func images(contentsOf url: URL, kind: Kind, pagesAsFrames: Bool = true) throws -> [DICOMDicomizedImage] {
        let data = try Data(contentsOf: url)
        let origin = url.lastPathComponent
        if let header = try? DICOMJPEGHeader(data), kind == .secondaryCapture || header.precision == 8 {
            return [DICOMDicomizedImage(kind: kind, pixels: .jpeg(data), origin: origin)]
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unsupportedSamples("\(origin) is not an image ImageIO reads")
        }
        // Lossy formats leave their mark on the samples (PS3.3 C.7.6.1.1.5).
        let type = CGImageSourceGetType(source) as String? ?? ""
        let lossy: String? = ["public.jpeg": "ISO_10918_1", "public.heic": "ISO_23008_2", "public.heif": "ISO_23008_2",
                              "public.jpeg-2000": "ISO_15444_1"][type]
        var pages: [Samples] = []
        for index in 0..<CGImageSourceGetCount(source) {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                throw Failure.unsupportedSamples("page \(index + 1) of \(origin) cannot be decoded")
            }
            pages.append(try samples(of: image, eightBits: kind == .photograph))
        }
        // Pages of the same geometry and kind become the frames of one instance.
        var groups: [Samples] = []
        for page in pages {
            if pagesAsFrames, kind == .secondaryCapture, var last = groups.last, last.rows == page.rows,
               last.columns == page.columns, last.samplesPerPixel == page.samplesPerPixel,
               last.bitsAllocated == page.bitsAllocated, !(page.samplesPerPixel == 3 && page.bitsAllocated == 16) {
                last.frames += page.frames
                groups[groups.count - 1] = last
            } else {
                groups.append(page)
            }
        }
        return groups.map { DICOMDicomizedImage(kind: kind, pixels: .samples($0), origin: origin, lossyMethod: lossy) }
    }

    /// The samples of a decoded image.
    ///
    /// - Parameters:
    ///   - image: The image.
    ///   - eightBits: Whether 16-bit images are reduced to 8 bits.
    public static func samples(of image: CGImage, eightBits: Bool = false) throws -> Samples {
        let gray = image.colorSpace?.model == .monochrome
        let bits = image.bitsPerComponent > 8 && !eightBits ? 16 : 8
        let rows = image.height, columns = image.width
        // Grayscale is drawn in its own color space: its samples stay as
        // stored. Color goes to sRGB, a fourth byte left unused.
        guard let space = gray ? (image.colorSpace ?? CGColorSpaceCreateDeviceGray())
                : CGColorSpace(name: CGColorSpace.sRGB) else {
            throw Failure.unsupportedSamples("no color space")
        }
        let channels = gray ? 1 : 4
        let bytesPerRow = columns * channels * bits / 8
        var info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        if bits == 16 { info |= CGBitmapInfo.byteOrder16Little.rawValue }
        var buffer = Data(count: rows * bytesPerRow)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: bits,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return false }
            let frame = CGRect(x: 0, y: 0, width: columns, height: rows)
            if image.alphaInfo != .none, image.alphaInfo != .noneSkipLast, image.alphaInfo != .noneSkipFirst {
                context.setFillColor(gray ? CGColor(gray: 1, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(frame)
            }
            context.interpolationQuality = .none
            context.draw(image, in: frame)
            return true
        }
        guard drawn else { throw Failure.unsupportedSamples("\(bits)-bit \(gray ? "grayscale" : "color") cannot be drawn") }
        if gray {
            return Samples(rows: rows, columns: columns, samplesPerPixel: 1, bitsAllocated: bits, frames: [buffer])
        }
        // R, G, B of each pixel, without the unused fourth sample.
        let sample = bits / 8
        var rgb = Data(capacity: rows * columns * 3 * sample)
        buffer.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for pixel in 0..<(rows * columns) {
                let start = pixel * 4 * sample
                rgb.append(contentsOf: bytes[start..<start + 3 * sample])
            }
        }
        return Samples(rows: rows, columns: columns, samplesPerPixel: 3, bitsAllocated: bits, frames: [rgb])
    }
}
#endif
