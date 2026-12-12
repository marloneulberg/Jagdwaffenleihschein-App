import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Platform-independent helpers for signature images (ImageIO only, no AppKit/UIKit).
nonisolated enum SignatureImage {
    /// Longest edge of stored signatures. Large enough for print, small enough for the database.
    static let maxPixelSize = 1200

    /// Decodes any supported image format, downsizes it and re-encodes it as PNG.
    /// Returns nil if the data is not a readable image.
    static func normalizedPNG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return pngData(from: removingLightBackground(from: image) ?? image)
    }

    /// Makes light pixels transparent so a photographed or scanned signature does not
    /// cover the form with a grey paper rectangle. Dark ink stays fully opaque, with a
    /// soft ramp in between to keep the strokes' edges smooth.
    static func removingLightBackground(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let pixels = context.data?.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        else { return nil }

        // Composite onto white first so existing transparency is treated as background.
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let opaqueBelow = 0.55   // luminance at and below which ink is fully opaque
        let clearAbove = 0.85    // luminance at and above which pixels become transparent

        // Bounding box of visible ink, used to crop away empty margins.
        // Note: bitmap rows run top to bottom in memory.
        var minX = width, minY = height, maxX = -1, maxY = -1

        for offset in stride(from: 0, to: bytesPerRow * height, by: 4) {
            let red = Double(pixels[offset]) / 255
            let green = Double(pixels[offset + 1]) / 255
            let blue = Double(pixels[offset + 2]) / 255
            let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            let alpha = min(1, max(0, (clearAbove - luminance) / (clearAbove - opaqueBelow)))

            // Darken partially transparent pixels slightly so edges do not look washed out,
            // then store premultiplied values.
            let scale = alpha
            pixels[offset] = UInt8(red * 0.6 * scale * 255)
            pixels[offset + 1] = UInt8(green * 0.6 * scale * 255)
            pixels[offset + 2] = UInt8(blue * 0.6 * scale * 255)
            pixels[offset + 3] = UInt8(alpha * 255)

            if alpha > 0.1 {
                let pixelIndex = offset / 4
                let x = pixelIndex % width
                let y = pixelIndex / width
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }

        guard let processed = context.makeImage() else { return nil }
        // Nothing visible: keep the full (transparent) image rather than failing.
        guard maxX >= minX, maxY >= minY else { return processed }

        let padding = max(2, min(width, height) / 50)
        let cropRect = CGRect(
            x: max(0, minX - padding),
            y: max(0, minY - padding),
            width: min(width, maxX + padding + 1) - max(0, minX - padding),
            height: min(height, maxY + padding + 1) - max(0, minY - padding)
        )
        return processed.cropping(to: cropRect) ?? processed
    }

    static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func pngData(from image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Shows a stored signature, or a placeholder if there is none.
struct SignatureView: View {
    let pngData: Data?

    var body: some View {
        if let pngData, let image = SignatureImage.cgImage(from: pngData) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .padding(6)
                .frame(maxWidth: 260, maxHeight: 90)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
        } else {
            Text("Keine Unterschrift hinterlegt")
                .foregroundStyle(.secondary)
        }
    }
}
