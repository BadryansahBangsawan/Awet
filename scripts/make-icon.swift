#!/usr/bin/env swift
// Rebuilds Packaging/Awet.icns from Packaging/icon.svg. Usage: swift scripts/make-icon.swift
// macOS icon grid: on a 1024 canvas the rounded body is 824 wide with a soft drop shadow.
// Every size is drawn from the vectors, so nothing is scaled down from one big bitmap.
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let packaging = root.appendingPathComponent("Packaging")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("Awet-\(UUID().uuidString).iconset")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-icon: \(message)\n".utf8))
    exit(1)
}

guard let art = NSImage(contentsOf: packaging.appendingPathComponent("icon.svg")) else { fail("cannot read icon.svg") }

func png(pixels: Int) -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { fail("cannot create a \(pixels) px bitmap") }
    let unit = CGFloat(pixels) / 1024
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    if pixels > 32 {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
        shadow.shadowBlurRadius = 20 * unit
        shadow.set()
    }
    art.draw(in: NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit))
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { fail("cannot encode PNG") }
    return data
}

do {
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: iconset) }
    for points in [16, 32, 128, 256, 512] {
        try png(pixels: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
        try png(pixels: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
    }
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset.path, "-o", packaging.appendingPathComponent("Awet.icns").path]
    try iconutil.run()
    iconutil.waitUntilExit()
    guard iconutil.terminationStatus == 0 else { fail("iconutil failed") }
} catch {
    fail(error.localizedDescription)
}
