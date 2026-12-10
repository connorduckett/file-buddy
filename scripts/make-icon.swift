// Renders the File Buddy app icon to a 1024px PNG.  usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.black.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

// Palette: navy #002D62 → blue #0047AB, with a glassy top sheen and rim.
NSGradient(colors: [NSColor(red: 0x00/255, green: 0x47/255, blue: 0xAB/255, alpha: 1),
                    NSColor(red: 0x00/255, green: 0x2D/255, blue: 0x62/255, alpha: 1)])!.draw(in: shape, angle: -60)
NSGraphicsContext.saveGraphicsState()
shape.addClip()
let sheen = NSBezierPath(ovalIn: NSRect(x: rect.minX - 120, y: rect.midY + 40, width: rect.width + 240, height: rect.height))
NSGradient(colors: [NSColor.white.withAlphaComponent(0.32), NSColor.white.withAlphaComponent(0.04)])!.draw(in: sheen, angle: -90)
NSGraphicsContext.restoreGraphicsState()
let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 6, dy: 6), xRadius: 180, yRadius: 180)
rim.lineWidth = 10
NSColor(red: 0xE9/255, green: 0xEC/255, blue: 0xEF/255, alpha: 0.45).setStroke()
rim.stroke()

let config = NSImage.SymbolConfiguration(pointSize: 430, weight: .semibold)
    .applying(.init(paletteColors: [.white]))
if let symbol = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
    .withSymbolConfiguration(config) {
    let s = symbol.size
    symbol.draw(in: NSRect(x: (size - s.width) / 2, y: (size - s.height) / 2, width: s.width, height: s.height))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
