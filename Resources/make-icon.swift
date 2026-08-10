#!/usr/bin/swift
//
// make-icon.swift — standalone icon generator for SleepToggle.app.
// NOT compiled into the app; run at build time only:
//
//   swift Resources/make-icon.swift <output-dir>
//
// Renders a rounded-square coffee-cup icon on a warm gradient at every size
// iconutil needs, into <output-dir>/AppIcon.iconset/.

import AppKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count > 1 else {
    FileHandle.standardError.write("usage: swift make-icon.swift <output-dir>\n".data(using: .utf8)!)
    exit(1)
}

let outputDir = URL(fileURLWithPath: arguments[1], isDirectory: true)
let iconsetDir = outputDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

/// (base point size, iconset filename suffix, pixel scale)
/// Covers every size `iconutil` expects in a standard .iconset.
let specs: [(size: Int, name: String, scale: Int)] = [
    (16, "icon_16x16.png", 1),
    (16, "icon_16x16@2x.png", 2),
    (32, "icon_32x32.png", 1),
    (32, "icon_32x32@2x.png", 2),
    (128, "icon_128x128.png", 1),
    (128, "icon_128x128@2x.png", 2),
    (256, "icon_256x256.png", 1),
    (256, "icon_256x256@2x.png", 2),
    (512, "icon_512x512.png", 1),
    (512, "icon_512x512@2x.png", 2),
]

/// Renders one PNG at `pixels` x `pixels` (device pixels) into `url`.
func renderIcon(pixels: Int, to url: URL) {
    let size = CGSize(width: pixels, height: pixels)
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Could not allocate bitmap for \(url.lastPathComponent)")
    }

    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        fatalError("Could not create graphics context for \(url.lastPathComponent)")
    }
    NSGraphicsContext.current = context
    let cg = context.cgContext

    let rect = CGRect(origin: .zero, size: size)
    let cornerRadius = size.width * 0.22

    // Rounded-square clip.
    let clipPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    cg.addPath(clipPath)
    cg.clip()

    // Warm gradient background (amber -> deep coffee brown).
    let colors: [CGColor] = [
        NSColor(calibratedRed: 0.98, green: 0.75, blue: 0.35, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.62, green: 0.36, blue: 0.15, alpha: 1.0).cgColor,
    ]
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Coffee-cup glyph (SF Symbol), rendered solid white via a palette-color
    // symbol configuration, centered at ~62% of the frame.
    let sizeConfig = NSImage.SymbolConfiguration(pointSize: size.width * 0.5, weight: .regular)
    let colorConfig = NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
    let symbolConfig = sizeConfig.applying(colorConfig)
    if let symbol = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig) {
        let glyphSize = symbol.size
        let scale = (size.width * 0.62) / max(glyphSize.width, glyphSize.height)
        let drawSize = CGSize(width: glyphSize.width * scale, height: glyphSize.height * scale)
        let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
        symbol.isTemplate = false
        symbol.draw(in: CGRect(origin: origin, size: drawSize), from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode PNG for \(url.lastPathComponent)")
    }
    try? pngData.write(to: url)
}

for spec in specs {
    let pixels = spec.size * spec.scale
    let url = iconsetDir.appendingPathComponent(spec.name)
    renderIcon(pixels: pixels, to: url)
}

// 1024x1024 is required as the "master" size for a complete iconset
// (mapped to icon_512x512@2x.png, already produced above with the correct
// pixel dimensions — no separate file needed since iconutil keys off name,
// not a literal 1024 filename).

print("Wrote \(specs.count) PNGs to \(iconsetDir.path)")
