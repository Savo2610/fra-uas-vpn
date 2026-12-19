import Cocoa

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = size * 0.09
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.20, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.16, green: 0.21, blue: 0.30, alpha: 1.0)
    )!
    gradient.draw(in: path, angle: 90)

    NSColor(calibratedWhite: 1.0, alpha: 0.12).setStroke()
    path.lineWidth = max(1.0, size * 0.01)
    path.stroke()

    let symSize = size * 0.48
    let cfg = NSImage.SymbolConfiguration(pointSize: symSize, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [
            NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.20, alpha: 1.0),
            NSColor.white
        ]))
    if let sym = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) {
        let s = sym.size
        let targetW = size * 0.50
        let scale = targetW / max(s.width, s.height)
        let drawW = s.width * scale
        let drawH = s.height * scale
        let drawRect = NSRect(
            x: (size - drawW) / 2.0,
            y: (size - drawH) / 2.0,
            width: drawW,
            height: drawH
        )
        sym.draw(in: drawRect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (px, name) in sizes {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    try renderIcon(px: px).write(to: url)
}
