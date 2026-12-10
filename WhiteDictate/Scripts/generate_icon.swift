import AppKit
import CoreGraphics
import Foundation

func renderIcon(size: Int) -> NSBitmapImageRep {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let scale = s / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 185

    // Outer drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 38,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
    )
    NSColor.black.setFill()
    NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    ctx.restoreGState()

    // Clip to squircle
    ctx.saveGState()
    let squircle = NSBezierPath(roundedRect: iconRect, xRadius: cornerRadius, yRadius: cornerRadius)
    squircle.addClip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Rich obsidian black background gradient
    let bgColors = [
        CGColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0),
        CGColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1.0),
        CGColor(red: 0.01, green: 0.02, blue: 0.03, alpha: 1.0),
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: 512, y: 924),
            end: CGPoint(x: 512, y: 100),
            options: []
        )
    }

    // Subtle white ambient glow behind waveform
    let glowCenter = CGPoint(x: 512, y: 512)
    let glowColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: glowCenter,
            startRadius: 20,
            endCenter: glowCenter,
            endRadius: 360,
            options: []
        )
    }

    // Subtle top dark-glass sheen
    let sheenRect = CGRect(x: 80, y: 540, width: 864, height: 400)
    let sheenColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ] as CFArray
    if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.saveGState()
        NSBezierPath(ovalIn: sheenRect).addClip()
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: 512, y: 924),
            end: CGPoint(x: 512, y: 540),
            options: []
        )
        ctx.restoreGState()
    }

    // Glowing white 9-bar symmetric waveform
    let barHeights: [CGFloat] = [96, 176, 280, 384, 460, 384, 280, 176, 96]
    let barWidth: CGFloat = 34
    let barSpacing: CGFloat = 26
    let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
    let startX: CGFloat = 512.0 - totalWidth / 2.0
    let centerY: CGFloat = 512.0

    for (idx, h) in barHeights.enumerated() {
        let bx = startX + CGFloat(idx) * (barWidth + barSpacing)
        let by = centerY - h / 2.0
        let bRect = CGRect(x: bx, y: by, width: barWidth, height: h)
        let bPath = NSBezierPath(roundedRect: bRect, xRadius: barWidth / 2.0, yRadius: barWidth / 2.0)

        // Crisp white outer glow
        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: 20,
            color: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.42)
        )
        NSColor(calibratedWhite: 0.98, alpha: 1.0).setFill()
        bPath.fill()
        ctx.restoreGState()

        // Pure white-to-silver gradient inside each bar
        ctx.saveGState()
        bPath.addClip()
        let barColors = [
            CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
            CGColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1.0),
            CGColor(red: 0.80, green: 0.82, blue: 0.86, alpha: 1.0),
        ] as CFArray
        if let barGrad = CGGradient(colorsSpace: colorSpace, colors: barColors, locations: [0.0, 0.5, 1.0]) {
            ctx.drawLinearGradient(
                barGrad,
                start: CGPoint(x: bx, y: by + h),
                end: CGPoint(x: bx, y: by),
                options: []
            )
        }
        ctx.restoreGState()
    }

    // Crisp white specular rim border
    let borderRect = iconRect.insetBy(dx: 2.5, dy: 2.5)
    let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: cornerRadius - 2.5, yRadius: cornerRadius - 2.5)
    NSColor(calibratedWhite: 1.0, alpha: 0.24).setStroke()
    borderPath.lineWidth = 4
    borderPath.stroke()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outDir = CommandLine.arguments[1]
let iconsetDir = (outDir as NSString).appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    let rep = renderIcon(size: px)
    let data = rep.representation(using: .png, properties: [:])!
    let dest = (iconsetDir as NSString).appendingPathComponent(name)
    try data.write(to: URL(fileURLWithPath: dest))
}
print("Generated iconset at \(iconsetDir)")
