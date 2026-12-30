import AppKit

// Build-time drawing only. Keep Finder artwork independent of the user's display scale.
@main
enum AppIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let side = points * scale
                let suffix = scale == 2 ? "@2x" : ""
                let name = "icon_\(points)x\(points)\(suffix).png"
                let data = try draw(side: side)
                try data.write(to: folder.appendingPathComponent(name))
            }
        }
    }

    private static func draw(side: Int) throws -> Data {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw CocoaError(.fileWriteUnknown)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = graphics
        let ctx = graphics.cgContext
        ctx.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 184, yRadius: 184)
        let top = NSColor(srgbRed: 0.32, green: 0.49, blue: 1, alpha: 1)
        let bottom = NSColor(srgbRed: 0.20, green: 0.14, blue: 0.64, alpha: 1)
        NSGradient(starting: top, ending: bottom)?.draw(in: tile, angle: -80)
        NSColor.white.set()
        let bezel = NSBezierPath(roundedRect: NSRect(x: 244, y: 365, width: 536, height: 354),
                                 xRadius: 44, yRadius: 44)
        bezel.lineWidth = 50
        bezel.stroke()
        NSBezierPath(roundedRect: NSRect(x: 368, y: 234, width: 288, height: 52),
                     xRadius: 26, yRadius: 26).fill()
        NSBezierPath(rect: NSRect(x: 484, y: 265, width: 56, height: 87)).fill()
        NSColor(srgbRed: 0.39, green: 1, blue: 0.85, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 580, y: 435, width: 110, height: 110)).fill()
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
}
