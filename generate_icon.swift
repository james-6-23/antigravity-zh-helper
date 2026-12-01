import AppKit
import CoreGraphics
import Foundation

let outIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let scriptDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let markPath = CommandLine.arguments.count > 2
    ? CommandLine.arguments[2]
    : "\(scriptDir)/Resources/antigravity_mark.png"

let fm = FileManager.default
try? fm.removeItem(atPath: outIconset)
try fm.createDirectory(atPath: outIconset, withIntermediateDirectories: true)

guard let markImage = NSImage(contentsOfFile: markPath),
      let markCG = markImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Error: Could not load Antigravity mark image at \(markPath)\n", stderr)
    exit(1)
}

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

func renderIcon(size: Int, mark: CGImage) -> Data? {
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
    ctx.interpolationQuality = .high

    // macOS concentric squircle geometry
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.23
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 1. Soft dimensional outer drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.022),
        blur: s * 0.052,
        color: CGColor(red: 0.01, green: 0.03, blue: 0.12, alpha: 0.42)
    )
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.05, green: 0.08, blue: 0.17, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // 2. Deep Obsidian-Sapphire Liquid Glass base (distinct from official white Antigravity.app in Dock)
    let baseColors = [
        CGColor(red: 0.045, green: 0.068, blue: 0.145, alpha: 1.0),
        CGColor(red: 0.075, green: 0.118, blue: 0.245, alpha: 1.0),
        CGColor(red: 0.105, green: 0.180, blue: 0.365, alpha: 1.0),
    ] as CFArray
    let baseGrad = CGGradient(colorsSpace: colorSpace, colors: baseColors, locations: [0.0, 0.54, 1.0])!
    ctx.drawLinearGradient(
        baseGrad,
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY),
        options: []
    )

    // 3. Subtle iridescent ambient light refraction behind the rainbow Antigravity A
    let topWarmGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 0.56, blue: 0.24, alpha: 0.20),
            CGColor(red: 1.0, green: 0.56, blue: 0.24, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        topWarmGlow,
        startCenter: CGPoint(x: rect.midX - rect.width * 0.04, y: rect.maxY - rect.height * 0.24),
        startRadius: 0,
        endCenter: CGPoint(x: rect.midX - rect.width * 0.04, y: rect.maxY - rect.height * 0.24),
        endRadius: rect.width * 0.45,
        options: []
    )

    let leftAquaGlow = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.18, green: 0.72, blue: 1.0, alpha: 0.24),
            CGColor(red: 0.18, green: 0.72, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(
        leftAquaGlow,
        startCenter: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.26),
        startRadius: 0,
        endCenter: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.minY + rect.height * 0.26),
        endRadius: rect.width * 0.50,
        options: []
    )

    // 4. Curved Liquid Glass top specular light sweep
    ctx.saveGState()
    let sheenRect = CGRect(
        x: rect.minX - rect.width * 0.18,
        y: rect.midY + rect.height * 0.06,
        width: rect.width * 1.36,
        height: rect.height * 0.68
    )
    ctx.addPath(CGPath(ellipseIn: sheenRect, transform: nil))
    ctx.clip()
    let sheenGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22),
            CGColor(red: 0.80, green: 0.92, blue: 1.0, alpha: 0.05),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: rect.midX, y: rect.maxY),
        end: CGPoint(x: rect.midX, y: rect.midY),
        options: []
    )
    ctx.restoreGState()

    // 5. Delicate concentric frosted inner glass chamber
    let innerInset = rect.width * 0.058
    let innerRect = rect.insetBy(dx: innerInset, dy: innerInset)
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRect.width * 0.205, cornerHeight: innerRect.width * 0.205, transform: nil)
    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.035))
    ctx.fillPath()
    ctx.addPath(innerPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.13))
    ctx.setLineWidth(max(0.8, s * 0.007))
    ctx.strokePath()
    ctx.restoreGState()

    // 6. Hero Antigravity Rainbow "A" Mark (centered, slightly lifted upper-left to balance "中" lens badge)
    let aspect = CGFloat(mark.width) / CGFloat(mark.height)
    let markW = rect.width * 0.66
    let markH = markW / aspect
    let markX = rect.midX - markW * 0.5 - rect.width * 0.035
    let markY = rect.midY - markH * 0.5 + rect.height * 0.035
    let markRect = CGRect(x: markX, y: markY, width: markW, height: markH)

    // Soft colored radiance + dimensional elevation shadow under Antigravity mark
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.045,
        color: CGColor(red: 0.12, green: 0.45, blue: 0.98, alpha: 0.48)
    )
    ctx.draw(mark, in: markRect)
    ctx.restoreGState()

    // Crisp main pass of Antigravity rainbow mark
    ctx.saveGState()
    ctx.draw(mark, in: markRect)
    ctx.restoreGState()

    // 7. Subtle 4-point star sparkle top-right for airy anti-gravity feel
    let spX = rect.maxX - rect.width * 0.19
    let spY = rect.maxY - rect.height * 0.19
    let spR = rect.width * 0.055
    let spPath = CGMutablePath()
    spPath.move(to: CGPoint(x: spX, y: spY + spR))
    spPath.addQuadCurve(to: CGPoint(x: spX + spR, y: spY), control: CGPoint(x: spX + spR * 0.18, y: spY + spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX, y: spY - spR), control: CGPoint(x: spX + spR * 0.18, y: spY - spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX - spR, y: spY), control: CGPoint(x: spX - spR * 0.18, y: spY - spR * 0.18))
    spPath.addQuadCurve(to: CGPoint(x: spX, y: spY + spR), control: CGPoint(x: spX - spR * 0.18, y: spY + spR * 0.18))
    spPath.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.02, color: CGColor(red: 0.72, green: 0.94, blue: 1.0, alpha: 0.85))
    ctx.addPath(spPath)
    ctx.setFillColor(CGColor(red: 0.94, green: 0.98, blue: 1.0, alpha: 0.88))
    ctx.fillPath()
    ctx.restoreGState()

    // 8. Floating Bottom-Right Liquid Glass "中" Jewel Badge
    let badgeD = rect.width * 0.375
    let badgeMargin = rect.width * 0.078
    let badgeRect = CGRect(
        x: rect.maxX - badgeMargin - badgeD,
        y: rect.minY + badgeMargin,
        width: badgeD,
        height: badgeD
    )
    let badgePath = CGPath(ellipseIn: badgeRect, transform: nil)

    // Badge elevation drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.016),
        blur: s * 0.042,
        color: CGColor(red: 0.01, green: 0.03, blue: 0.10, alpha: 0.65)
    )
    ctx.addPath(badgePath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.38, blue: 0.88, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to badge lens
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()

    // Translucent cyan-sapphire-indigo Liquid Glass fill
    let badgeGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.10, green: 0.72, blue: 0.92, alpha: 0.94),
            CGColor(red: 0.16, green: 0.44, blue: 0.96, alpha: 0.95),
            CGColor(red: 0.24, green: 0.26, blue: 0.82, alpha: 0.96),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        badgeGrad,
        start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
        options: []
    )

    // Top specular glass lens reflection inside badge
    let lensSheenRect = CGRect(
        x: badgeRect.minX + badgeD * 0.08,
        y: badgeRect.midY + badgeD * 0.04,
        width: badgeD * 0.84,
        height: badgeD * 0.44
    )
    ctx.saveGState()
    ctx.addPath(CGPath(ellipseIn: lensSheenRect, transform: nil))
    ctx.clip()
    let lensSheenGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.52),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        lensSheenGrad,
        start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.midX, y: badgeRect.midY),
        options: []
    )
    ctx.restoreGState()

    // Crisp white "中" glyph inside the Liquid Glass lens
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let zhFont = NSFont(name: "PingFangSC-Semibold", size: badgeD * 0.56)
        ?? NSFont.systemFont(ofSize: badgeD * 0.56, weight: .bold)
    let zhShadow = NSShadow()
    zhShadow.shadowColor = NSColor(calibratedRed: 0.02, green: 0.06, blue: 0.24, alpha: 0.50)
    zhShadow.shadowOffset = NSSize(width: 0, height: -s * 0.008)
    zhShadow.shadowBlurRadius = s * 0.018

    let zhAttrs: [NSAttributedString.Key: Any] = [
        .font: zhFont,
        .foregroundColor: NSColor.white,
        .shadow: zhShadow,
    ]
    let zhGlyph = NSAttributedString(string: "中", attributes: zhAttrs)
    let zhSize = zhGlyph.size()
    let zhPoint = NSPoint(
        x: badgeRect.midX - zhSize.width / 2.0,
        y: badgeRect.midY - zhSize.height / 2.0 - badgeD * 0.015
    )
    zhGlyph.draw(at: zhPoint)
    NSGraphicsContext.restoreGraphicsState()

    ctx.restoreGState()

    // Badge specular glass rim stroke
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.setLineWidth(max(1.2, s * 0.016))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let badgeRimGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85),
            CGColor(red: 0.65, green: 0.92, blue: 1.0, alpha: 0.35),
            CGColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 0.60),
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        badgeRimGrad,
        start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
        options: []
    )
    ctx.restoreGState()

    // 9. Outer Liquid Glass squircle specular rim highlight
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(max(1.2, s * 0.020))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let outerRimGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.56),
            CGColor(red: 0.62, green: 0.84, blue: 1.0, alpha: 0.16),
            CGColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 0.36),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        outerRimGrad,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )
    ctx.restoreGState()

    ctx.restoreGState()

    guard let cgImg = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    return rep.representation(using: .png, properties: [:])
}

for (name, px) in sizes {
    if let data = renderIcon(size: px, mark: markCG) {
        let url = URL(fileURLWithPath: outIconset).appendingPathComponent(name)
        try data.write(to: url)
    }
}
print("Generated Antigravity Liquid Glass iconset at \(outIconset)")
