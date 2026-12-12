import CoreGraphics
import Foundation
import Testing
@testable import Leihschein

struct SignatureImageTests {
    /// Draws dark "ink" in the middle of light grey "paper".
    private func makeScannedSignature(width: Int = 400, height: Int = 200) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.05, green: 0.1, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: width / 4, y: height / 2 - 10, width: width / 2, height: 20))
        return try #require(context.makeImage())
    }

    /// Reads the alpha value of one pixel.
    private func alpha(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        return pixel[3]
    }

    @Test func lightBackgroundBecomesTransparentAndInkStaysOpaque() throws {
        let source = try makeScannedSignature()
        let png = try #require(SignatureImage.pngData(from: source))
        let normalized = try #require(SignatureImage.normalizedPNG(from: png))
        let image = try #require(SignatureImage.cgImage(from: normalized))

        #expect(try alpha(of: image, x: 0, y: 0) == 0)
        #expect(try alpha(of: image, x: image.width / 2, y: image.height / 2) == 255)
    }

    @Test func emptyMarginsAreCroppedWithSmallPadding() throws {
        // Ink is 200 x 20 px inside a 400 x 200 px image; padding is 200 / 50 = 4 px.
        let source = try makeScannedSignature()
        let png = try #require(SignatureImage.pngData(from: source))
        let image = try #require(SignatureImage.normalizedPNG(from: png).flatMap(SignatureImage.cgImage(from:)))

        #expect(image.width == 208)
        #expect(image.height == 28)
    }

    @Test func largeImagesAreDownsized() throws {
        let source = try makeScannedSignature(width: 3000, height: 1000)
        let png = try #require(SignatureImage.pngData(from: source))
        let image = try #require(SignatureImage.normalizedPNG(from: png).flatMap(SignatureImage.cgImage(from:)))

        // Downsized to 1200 x 400 first, then cropped to the ink.
        #expect(image.width <= SignatureImage.maxPixelSize / 2 + 20)
        #expect(image.height < 400)
    }

    @Test func nonImageDataIsRejected() {
        #expect(SignatureImage.normalizedPNG(from: Data("kein Bild".utf8)) == nil)
    }
}
