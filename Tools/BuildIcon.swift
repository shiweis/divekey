import AppKit

/// Draw the Dock and app switcher artwork at each native iconset size.
@main
enum BuildIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels,
                    pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                let factor = CGFloat(pixels) / 1024
                NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
                draw()
                NSGraphicsContext.restoreGraphicsState()
                let suffix = scale == 1 ? "" : "@2x"
                let name = "icon_\(size)x\(size)\(suffix).png"
                try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
            }
        }
    }

    static func draw() {
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 184, yRadius: 184)
        let ocean = NSGradient(colors: [
            NSColor(srgbRed: 0.06, green: 0.80, blue: 0.85, alpha: 1),
            NSColor(srgbRed: 0.02, green: 0.40, blue: 0.89, alpha: 1),
            NSColor(srgbRed: 0.13, green: 0.10, blue: 0.56, alpha: 1)
        ])!
        ocean.draw(in: tile, angle: -65)
        tile.addClip()
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 90, y: 360))
        wave.curve(to: NSPoint(x: 934, y: 560), controlPoint1: NSPoint(x: 440, y: 160),
                   controlPoint2: NSPoint(x: 610, y: 670))
        wave.line(to: NSPoint(x: 934, y: 90))
        wave.line(to: NSPoint(x: 90, y: 90))
        wave.close()
        NSGradient(starting: NSColor(srgbRed: 0, green: 0.96, blue: 1, alpha: 0.52),
                   ending: .clear)!.draw(in: wave, angle: -140)
        NSColor.white.withAlphaComponent(0.32).setStroke()
        tile.lineWidth = 10
        tile.stroke()

        let centered = DiveKeyIcon.mark(filled: true)
        centered.transform(using: AffineTransform(scale: 30))
        centered.transform(using: AffineTransform(translationByX: 242, byY: 242))
        NSColor.white.setFill()
        centered.fill()
    }
}
