#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_icns_path>\n", stderr)
    exit(1)
}

let outputIcnsPath = CommandLine.arguments[1]
let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OpenSpaceIcon_\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("OpenSpace.iconset")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

func renderIcon(pixelSize: Int) -> Data {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Outer squircle margin
    let margin = size * 0.08
    let rect = CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2)
    let radius = rect.width * 0.225

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.018), blur: size * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.14, green: 0.22, blue: 0.56, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill inside squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        CGColor(red: 0.16, green: 0.34, blue: 0.90, alpha: 1.0),
        CGColor(red: 0.07, green: 0.62, blue: 0.88, alpha: 1.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Inner 2x2 glass pane grid symbolizing QSpace / OpenSpace multi-pane workspace
    let inset = rect.width * 0.15
    let gap = rect.width * 0.06
    let gridRect = rect.insetBy(dx: inset, dy: inset)
    let tileW = (gridRect.width - gap) / 2.0
    let tileH = (gridRect.height - gap) / 2.0
    let tileRadius = tileW * 0.18

    let tiles: [(CGRect, CGFloat)] = [
        (CGRect(x: gridRect.minX, y: gridRect.minY + tileH + gap, width: tileW, height: tileH), 0.95),
        (CGRect(x: gridRect.minX + tileW + gap, y: gridRect.minY + tileH + gap, width: tileW, height: tileH), 0.78),
        (CGRect(x: gridRect.minX, y: gridRect.minY, width: tileW, height: tileH), 0.78),
        (CGRect(x: gridRect.minX + tileW + gap, y: gridRect.minY, width: tileW, height: tileH), 0.62)
    ]

    for (tileRect, alpha) in tiles {
        let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)
        ctx.addPath(tilePath)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
        ctx.fillPath()
    }

    // Gloss border
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
    ctx.setLineWidth(max(1, size * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to create CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let specs: [(name: String, size: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in specs {
    let data = renderIcon(pixelSize: spec.size)
    try data.write(to: iconsetDir.appendingPathComponent(spec.name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputIcnsPath]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    fputs("iconutil exited with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
print("Generated icon at \(outputIcnsPath)")
