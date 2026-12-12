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
    /// Estimates the writing line of a signature as a fraction of the image height (0 = top).
    ///
    /// The main body of handwriting (the x-height band) is the densest part of the row
    /// profile, and ink density drops sharply at its baseline. Starting at the densest row,
    /// the band is followed downwards while it stays dense, bridging short gaps; the baseline
    /// is where it ends. Denser spots further down, such as the bottom stroke of a "g" loop,
    /// are not connected to the band and therefore end up below the line.
    static func detectBaseline(in image: CGImage) -> Double {
        let width = image.width
        let height = image.height
        guard width > 0, height > 1,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let pixels = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4)
        else { return 1 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Ink per row (memory rows run top to bottom).
        var density = [Double](repeating: 0, count: height)
        for row in 0..<height {
            var sum = 0
            let base = row * width * 4
            for column in 0..<width {
                sum += Int(pixels[base + column * 4 + 3])
            }
            density[row] = Double(sum)
        }

        // Smooth over a few rows so single gaps between strokes do not matter.
        let radius = max(1, height / 40)
        var smoothed = [Double](repeating: 0, count: height)
        for row in 0..<height {
            let lower = max(0, row - radius), upper = min(height - 1, row + radius)
            smoothed[row] = density[lower...upper].reduce(0, +) / Double(upper - lower + 1)
        }

        guard let maximum = smoothed.max(), maximum > 0,
              let densestRow = smoothed.firstIndex(of: maximum) else { return 1 }
        let threshold = maximum * 0.5
        let maximumGap = max(2, height / 15)

        var lowestBandRow = densestRow
        for row in densestRow..<height {
            if smoothed[row] >= threshold {
                lowestBandRow = row
            } else if row - lowestBandRow > maximumGap {
                break
            }
        }
        return min(1, Double(lowestBandRow + 1) / Double(height))
    }
}

/// Shows a stored signature with its baseline, or a placeholder if there is none.
///
/// When `onBaselineChange` is set, the baseline can be dragged to a new position.
struct SignatureView: View {
    let pngData: Data?
    var baseline: Double?
    var maxHeight: CGFloat = 90
    var onBaselineChange: ((Double) -> Void)?

    var body: some View {
        if let pngData, let image = SignatureImage.cgImage(from: pngData) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .overlay { baselineOverlay }
                // Room below the image so a baseline at the very bottom stays visible and draggable.
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: 320, maxHeight: maxHeight)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
        } else {
            Text("Keine Unterschrift hinterlegt")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var baselineOverlay: some View {
        if let baseline {
            GeometryReader { geometry in
                let y = geometry.size.height * baseline
                let isEditable = onBaselineChange != nil
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(isEditable ? Color.accentColor : Color.gray.opacity(0.6))
                        .frame(width: geometry.size.width + 20, height: isEditable ? 2 : 1)
                        .offset(x: -10, y: y - (isEditable ? 1 : 0.5))
                    if isEditable {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                            .offset(x: -15, y: y - 5)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { value in
                        guard let onBaselineChange, geometry.size.height > 0 else { return }
                        onBaselineChange(min(1, max(0, value.location.y / geometry.size.height)))
                    },
                    including: isEditable ? .all : .none
                )
            }
        }
    }
}
