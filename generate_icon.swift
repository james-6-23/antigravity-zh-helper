import AppKit
import CoreGraphics
import Foundation

let outIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outIconset)
try fm.createDirectory(atPath: outIconset, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS icon padding & squircle-like rounded rect
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.05, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.32))
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.1, blue: 0.22, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // Rich deep-space indigo -> royal violet -> electric blue gradient
    let gradColors = [
        CGColor(red: 0.07, green: 0.09, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.22, green: 0.20, blue: 0.62, alpha: 1.0),
        CGColor(red: 0.14, green: 0.48, blue: 0.88, alpha: 1.0),
    ] as CFArray
    let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY),
        options: []
    )

    // Subtle glowing radial aura in top-right
    let glowColors = [
        CGColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.38),
        CGColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.maxY - rect.height * 0.22),
        startRadius: 0,
        endCenter: CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.maxY - rect.height * 0.22),
        endRadius: rect.width * 0.58,
        options: []
    )

    // Tilted anti-gravity orbital ring
    ctx.saveGState()
    ctx.translateBy(x: s * 0.5, y: s * 0.5)
    ctx.rotate(by: -0.36)
    let orbitRect = CGRect(x: -rect.width * 0.41, y: -rect.height * 0.18, width: rect.width * 0.82, height: rect.height * 0.36)
    ctx.setStrokeColor(CGColor(red: 0.68, green: 0.88, blue: 1.0, alpha: 0.35))
    ctx.setLineWidth(max(1.0, s * 0.022))
    ctx.strokeEllipse(in: orbitRect)
    ctx.restoreGState()

    // Small 4-point sparkle top-right
    let spX = rect.maxX - rect.width * 0.21
    let spY = rect.maxY - rect.height * 0.21
    let spR = rect.width * 0.085
    let spPath = CGMutablePath()
    spPath.move(to: CGPoint(x: spX, y: spY + spR))
    spPath.addQuadCurve(to: CGPoint(x: spX + spR, y: spY), control: CGPoint(x: spX + spR * 0.18, y: spY + spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX, y: spY - spR), control: CGPoint(x: spX + spR * 0.18, y: spY - spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX - spR, y: spY), control: CGPoint(x: spX - spR * 0.18, y: spY - spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX, y: spY + spR), control: CGPoint(x: spX - spR * 0.18, y: spY + spR * 0.18))
    spPath.closeSubpath()
    ctx.addPath(spPath)
    ctx.setFillColor(CGColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 0.95))
    ctx.fillPath()

    // Subtle inner rim highlight
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()

    // Draw bold "中" glyph centered using NSGraphicsContext
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let font = NSFont(name: "PingFangSC-Semibold", size: rect.width * 0.54)
        ?? NSFont.systemFont(ofSize: rect.width * 0.54, weight: .semibold)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.16, alpha: 0.55)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.022)
    shadow.shadowBlurRadius = s * 0.04

    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
        .shadow: shadow,
    ]
    let glyph = NSAttributedString(string: "中", attributes: attrs)
    let glyphSize = glyph.size()
    let drawPoint = NSPoint(
        x: (s - glyphSize.width) / 2.0,
        y: (s - glyphSize.height) / 2.0 - s * 0.015
    )
    glyph.draw(at: drawPoint)
    NSGraphicsContext.restoreGraphicsState()

    ctx.restoreGState()

    guard let cgImg = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    return rep.representation(using: .png, properties: [:])
}

for (name, px) in sizes {
    if let data = renderIcon(size: px) {
        let url = URL(fileURLWithPath: outIconset).appendingPathComponent(name)
        try data.write(to: url)
    }
}
print("Generated iconset at \(outIconset)")
