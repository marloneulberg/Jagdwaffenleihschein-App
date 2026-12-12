// Generates the app icon (1024 x 1024 PNG) and all sizes used by the asset catalog.
//
// Usage (from the repository root):
//   swift Scripts/generate_app_icon.swift
//
// Requires macOS (AppKit for PNG encoding, `sips` for resizing).
import AppKit
import Foundation

let outputFolder = "Leihschein/Assets.xcassets/AppIcon.appiconset"
let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// macOS icon grid: 824pt rounded square centered
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(path); ctx.setFillColor(CGColor(red: 0.17, green: 0.37, blue: 0.27, alpha: 1)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState(); ctx.addPath(path); ctx.clip()
let grad = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.36, green: 0.62, blue: 0.48, alpha: 1), CGColor(red: 0.20, green: 0.43, blue: 0.32, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()
ctx.addPath(path)
ctx.setStrokeColor(CGColor(red: 0.08, green: 0.22, blue: 0.15, alpha: 0.55)); ctx.setLineWidth(6); ctx.strokePath()
// paper
let paper = CGRect(x: 312, y: 230, width: 400, height: 540)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(gray: 0, alpha: 0.45))
ctx.addPath(CGPath(roundedRect: paper, cornerWidth: 28, cornerHeight: 28, transform: nil))
ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(CGPath(roundedRect: paper.insetBy(dx: 2, dy: 2), cornerWidth: 26, cornerHeight: 26, transform: nil))
ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.18)); ctx.setLineWidth(4); ctx.strokePath()
// header band: inset into the paper so the sheet's white outline stays visible,
// and darker than the background so it reads as part of the document
let band = CGRect(x: paper.minX + 26, y: paper.maxY - 26 - 74, width: paper.width - 52, height: 74)
ctx.addPath(CGPath(roundedRect: band, cornerWidth: 14, cornerHeight: 14, transform: nil))
ctx.setFillColor(CGColor(red: 0.07, green: 0.20, blue: 0.13, alpha: 1)); ctx.fillPath()
ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); ctx.setLineWidth(10); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: band.minX + 26, y: band.midY)); ctx.addLine(to: CGPoint(x: band.minX + 170, y: band.midY)); ctx.strokePath()
// form lines
ctx.setStrokeColor(CGColor(gray: 0.62, alpha: 1)); ctx.setLineWidth(10); ctx.setLineCap(.round)
for i in 0..<5 { let y = paper.maxY - 160 - CGFloat(i) * 60; ctx.move(to: CGPoint(x: paper.minX + 50, y: y)); ctx.addLine(to: CGPoint(x: paper.maxX - 50, y: y)) }
ctx.strokePath()
// signature squiggle
ctx.setStrokeColor(CGColor(red: 0.10, green: 0.22, blue: 0.55, alpha: 1)); ctx.setLineWidth(12)
ctx.move(to: CGPoint(x: paper.minX + 60, y: paper.minY + 70))
ctx.addCurve(to: CGPoint(x: paper.minX + 170, y: paper.minY + 80), control1: CGPoint(x: paper.minX + 90, y: paper.minY + 150), control2: CGPoint(x: paper.minX + 130, y: paper.minY + 20))
ctx.addCurve(to: CGPoint(x: paper.maxX - 70, y: paper.minY + 85), control1: CGPoint(x: paper.minX + 210, y: paper.minY + 140), control2: CGPoint(x: paper.maxX - 140, y: paper.minY + 40))
ctx.strokePath()
let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputFolder + "/icon_1024.png"))

// Downscale to every size referenced by the asset catalog's Contents.json.
for size in [16, 32, 64, 128, 256, 512] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
    process.arguments = ["-z", "\(size)", "\(size)", outputFolder + "/icon_1024.png", "--out", outputFolder + "/icon_\(size).png"]
    process.standardOutput = FileHandle.nullDevice
    try! process.run()
    process.waitUntilExit()
}
