import AppKit
import SwiftUI

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
guard let artwork = NSImage(contentsOfFile: "Resources/Aperture.png") else {
    fatalError("Missing icon artwork.")
}
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = points * scale
        let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        let inset = (bounds.width * 0.08).rounded()
        let tile = bounds.insetBy(dx: inset, dy: inset)
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { fatalError("Can’t allocate an icon bitmap.") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(bounds)
        let mask = RoundedRectangle(cornerRadius: tile.width * 0.225, style: .continuous)
        context.cgContext.addPath(mask.path(in: tile).cgPath)
        context.cgContext.clip()
        context.imageInterpolation = .high
        artwork.draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Can’t save app icon.") }
        try png.write(to: output.appendingPathComponent(name))
    }
}
