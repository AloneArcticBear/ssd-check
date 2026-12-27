//claude
// Zeichnet das App-Symbol: swift icon.swift <Zielordner.iconset>
import AppKit

let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let size = CGFloat(pixels)
        let frame = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * 0.1, dy: size * 0.1)
        let shape = NSBezierPath(roundedRect: frame, xRadius: size * 0.18, yRadius: size * 0.18)
        NSGradient(starting: NSColor(red: 0.16, green: 0.72, blue: 0.62, alpha: 1),
                   ending: NSColor(red: 0.08, green: 0.38, blue: 0.62, alpha: 1))!.draw(in: shape, angle: -90)
        let style = NSImage.SymbolConfiguration(pointSize: size * 0.4, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        let symbol = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil)!
            .withSymbolConfiguration(style)!
        symbol.draw(in: NSRect(x: (size - symbol.size.width) / 2, y: (size - symbol.size.height) / 2,
                               width: symbol.size.width, height: symbol.size.height))
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: "\(folder)/icon_\(points)x\(points)\(suffix).png"))
    }
}
