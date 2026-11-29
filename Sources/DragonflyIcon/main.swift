// Renders the Dragonfly app icon into an .iconset (macOS) or 1024px opaque PNG (--ios) from
// docs/icon.png (falling back to site/icon.png or a clean vector mark).
// Usage: `DragonflyIcon [--dev] [--ios <out.png>] [<out.iconset>]`
import AppKit

let ink = NSColor(srgbRed: 0.082, green: 0.09, blue: 0.11, alpha: 1) // #15171C

enum DragonflyLogo {
    static let accent = rgb(0x0D9488)
    static let deep = rgb(0x0F766E)
    static let ink = rgb(0x15171C)
    static let white = CGColor(gray: 1, alpha: 1)

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    static func gradient(_ stops: [(UInt32, CGFloat)], at locations: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { rgb($0.0, $0.1) } as CFArray,
                   locations: locations)!
    }

    static func loadSourceImage() -> CGImage? {
        let fm = FileManager.default
        let candidates = ["docs/icon.png", "site/icon.png"]
        for rel in candidates {
            let url = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(rel)
            if let img = NSImage(contentsOf: url),
               let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                return cg
            }
        }
        return nil
    }

    static func drawFallback(_ c: CGContext, rect: CGRect) {
        c.saveGState()
        c.drawLinearGradient(gradient([(0x14B8A6, 1), (0x0F766E, 1)], at: [0, 1]),
                             start: CGPoint(x: rect.minX, y: rect.maxY),
                             end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        let w = rect.width, h = rect.height
        c.setFillColor(white)
        // Stylized dragonfly wings + body in fallback vector mode.
        let body = CGRect(x: rect.midX - w * 0.04, y: rect.minY + h * 0.20, width: w * 0.08, height: h * 0.60)
        c.addPath(CGPath(roundedRect: body, cornerWidth: w * 0.04, cornerHeight: w * 0.04, transform: nil))
        c.fillPath()
        for (dx, dy, rw, rh) in [(-0.24, 0.56, 0.36, 0.14), (0.24, 0.56, 0.36, 0.14),
                                 (-0.20, 0.40, 0.28, 0.11), (0.20, 0.40, 0.28, 0.11)] {
            c.addEllipse(in: CGRect(x: rect.midX + w * dx - w * rw / 2, y: rect.minY + h * dy - h * rh / 2,
                                    width: w * rw, height: h * rh))
        }
        c.fillPath()
        c.restoreGState()
    }
}

let sourceImage = DragonflyLogo.loadSourceImage()

/// `ios`: the iPhone and iPad icon, a full-bleed opaque square (the system draws the corners and
/// App Store Connect refuses an alpha channel); otherwise the macOS grid with its margin and shadow.
func render(_ px: Int, dev: Bool, ios: Bool = false) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    // macOS icon grid: an 824 pt body inset 100 pt, corner ≈ 185 pt.
    let body = ios ? NSRect(x: 0, y: 0, width: 1024 * s, height: 1024 * s)
        : NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let squircle = ios ? NSBezierPath(rect: body)
        : NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    if !ios {
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 20 * s
        shadow.shadowOffset = NSSize(width: 0, height: -8 * s)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.set()
        NSColor.white.setFill()
        squircle.fill()
        NSShadow().set()
    }

    let c = NSGraphicsContext.current!.cgContext
    c.saveGState()
    squircle.addClip()
    c.interpolationQuality = .high
    if let img = sourceImage {
        c.draw(img, in: body)
    } else {
        DragonflyLogo.drawFallback(c, rect: body)
    }
    c.restoreGState()

    if dev {
        // Dev builds: a dark "DEV" band across the bottom, so the Dock, Finder and
        // Spotlight tell them apart from the installed app.
        NSGraphicsContext.saveGraphicsState()
        squircle.addClip()
        ink.setFill()
        let band = ios ? NSRect(x: 0, y: 0, width: 1024 * s, height: 190 * s)
            : NSRect(x: body.minX, y: body.minY, width: body.width, height: 170 * s)
        band.fill()
        let font = NSFont.systemFont(ofSize: 110 * s, weight: .heavy)
        let text = NSAttributedString(string: "DEV", attributes: [
            .font: font, .foregroundColor: NSColor.white, .kern: 14 * s,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: band.midX - size.width / 2 + 7 * s, y: band.minY + (band.height - size.height) / 2 + 6 * s))
        NSGraphicsContext.restoreGraphicsState()
    }
    NSGraphicsContext.restoreGraphicsState()
    if ios, let image = rep.cgImage,
       let opaque = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
        // Drawn again without an alpha channel: a fully opaque RGBA PNG is still refused.
        opaque.draw(image, in: CGRect(x: 0, y: 0, width: px, height: px))
        if let flat = opaque.makeImage() { return NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:])! }
    }
    return rep.representation(using: .png, properties: [:])!
}

let args = Array(CommandLine.arguments.dropFirst())
let dev = args.contains("--dev")
// --ios <file.png>: the 1024 px iOS icon only (ios/scripts/build.sh).
if let i = args.firstIndex(of: "--ios"), i + 1 < args.count {
    try render(1024, dev: dev, ios: true).write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
let out = URL(fileURLWithPath: args.first { $0 != "--dev" } ?? "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(size, dev: dev).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2, dev: dev).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
