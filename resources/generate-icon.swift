#!/usr/bin/swift
// Regenerate AppIcon.png and AppIcon.icns: swift resources/generate-icon.swift
// Uses only macOS AppKit and iconutil; AppIcon.svg is the editable source.
import AppKit
import Foundation

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let source = resources.appendingPathComponent("AppIcon.svg")
guard let image = NSImage(contentsOf: source) else {
    fatalError("Cannot load \(source.path)")
}
image.cacheMode = .never
let files = FileManager.default
let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = temporary.appendingPathComponent("AppIcon.iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? files.removeItem(at: temporary) }

func png(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        fatalError("Cannot create \(pixels)-pixel icon bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
               from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Cannot encode \(pixels)-pixel icon PNG")
    }
    return data
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let filename = "icon_\(points)x\(points)\(suffix).png"
        let data = try png(pixels: points * scale)
        try data.write(to: iconset.appendingPathComponent(filename))
        if points == 512 && scale == 2 {
            try data.write(to: resources.appendingPathComponent("AppIcon.png"))
        }
    }
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["--convert", "icns", "--output",
                      resources.appendingPathComponent("AppIcon.icns").path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(iconutil.terminationStatus)")
}
print("Generated AppIcon.png (1024×1024) and AppIcon.icns from AppIcon.svg")
