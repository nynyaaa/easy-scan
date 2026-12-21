// Loading, converting, shrinking, rotating and JPEG-encoding page images.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum Imaging {
    /// Reads and decodes the whole image now. ImageIO otherwise decodes lazily from the file,
    /// and the scan's page files are deleted right after loading: the page would come out gray.
    public static func load(_ url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }

    /// The image as plain 8-bit sRGB, so gray scans and odd formats encode the same way.
    public static func rgb(_ image: CGImage) -> CGImage {
        draw(image, width: image.width, height: image.height) ?? image
    }

    /// The image shrunk so its longer side is at most `maxSide` pixels (never enlarged).
    public static func scaled(_ image: CGImage, maxSide: Int) -> CGImage {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        return draw(image, width: w, height: h) ?? image
    }

    /// The image turned a quarter turn to the right.
    public static func rotatedClockwise(_ image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = context(width: h, height: w) else { return image }
        ctx.translateBy(x: 0, y: CGFloat(w))
        ctx.rotate(by: -.pi / 2)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    /// JPEG data. `quality` is 0...1.
    public static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func draw(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let ctx = context(width: width, height: height) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
}
