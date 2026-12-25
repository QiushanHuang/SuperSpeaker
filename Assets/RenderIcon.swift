import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let files: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

for (name, pixels) in files {
    let image = NSImage(size: NSSize(width: pixels, height: pixels), flipped: false) { bounds in
        let unit = bounds.width / 1024
        let transform = AffineTransform(scale: unit)
        NSGraphicsContext.saveGraphicsState()
        (transform as NSAffineTransform).concat()
        let silhouette = NSBezierPath(roundedRect: CGRect(x: 96, y: 96, width: 832, height: 832),
                                       xRadius: 186, yRadius: 186)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 35 * unit
        shadow.shadowOffset = NSSize(width: 0, height: -21 * unit)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.set()
        NSColor(srgbRed: 0.045, green: 0.20, blue: 0.25, alpha: 1).setFill()
        silhouette.fill()
        NSGraphicsContext.restoreGraphicsState()

        (transform as NSAffineTransform).concat()
        NSGradient(starting: NSColor(srgbRed: 0.21, green: 0.43, blue: 0.52, alpha: 1),
                   ending: NSColor(srgbRed: 0.035, green: 0.23, blue: 0.31, alpha: 1))?
            .draw(in: silhouette, angle: -62)
        NSColor.white.withAlphaComponent(0.19).setStroke()
        silhouette.lineWidth = 3.5
        silhouette.stroke()

        let bars: [CGFloat] = [208, 319, 430, 319, 208]
        for (index, height) in bars.enumerated() {
            let x = 512 + (CGFloat(index) - 2) * 102 - 27
            let bar = NSBezierPath(roundedRect: CGRect(x: x, y: 512 - height / 2, width: 54, height: height),
                                   xRadius: 27, yRadius: 27)
            NSColor(srgbRed: 0.84, green: 0.98, blue: 1, alpha: index == 2 ? 1 : 0.88).setFill()
            bar.fill()
        }
        return true
    }
    guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Could not render an app icon")
    }
    try png.write(to: directory.appendingPathComponent(name + ".png"))
}
