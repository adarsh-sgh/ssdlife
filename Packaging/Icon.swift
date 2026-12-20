// Reproducible vector artwork in a 1024-point, bottom-left coordinate space.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat,
         _ tones: [Int], angle: CGFloat = -90) {
    let path = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h),
                            xRadius: radius, yRadius: radius)
    if tones.count == 1 {
        color(tones[0]).setFill()
        path.fill()
    } else {
        NSGradient(colors: tones.map { color($0) })!.draw(in: path, angle: angle)
    }
}

func draw(_ size: Int, to url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    defer { NSGraphicsContext.restoreGraphicsState() }
    let scale = CGFloat(size) / 1024
    let cg = ctx.cgContext
    cg.scaleBy(x: scale, y: scale)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 26 * scale, color: color(0x000000, 0.36).cgColor)
    box(100, 100, 824, 824, 186, [0x171B20])
    cg.restoreGState()
    box(100, 100, 824, 824, 186, [0xCED8DB, 0x71777F, 0x373C43, 0x787E85], angle: -56)
    box(107, 108, 810, 809, 180, [0x5D666F, 0x252C34, 0x14191D], angle: -67)
    box(115, 121, 794, 790, 174, [0x47525C, 0x232A30, 0x151C21], angle: -69)

    // Recessed controller window and graduated scale.
    box(186, 270, 652, 492, 90, [0x161A1F, 0x6B747B])
    box(186, 275, 652, 484, 90, [0x090E12, 0x172026])
    box(196, 285, 632, 458, 80, [0x10161A, 0x202B30])
    if size >= 32 {
        for i in 0...24 where size > 64 || i % 3 == 0 {
            let major = i % 6 == 0
            box(257 + CGFloat(i) * 21, 647, major ? 8 : 5, major ? 41 : 19, 2,
                [major ? 0xB5CACF : 0x657B82])
        }
    }
    // A steady trace with a single write burst.
    let trace = NSBezierPath()
    trace.move(to: NSPoint(x: 250, y: 481))
    for (x, y) in [(378, 481), (433, 575), (514, 369), (602, 595), (653, 481), (774, 481)] {
        trace.line(to: NSPoint(x: x, y: y))
    }
    trace.lineWidth = size <= 32 ? 58 : 40
    trace.lineJoinStyle = .round
    trace.lineCapStyle = .round
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: 34 * scale, color: color(0x20FAC0, 0.66).cgColor)
    color(0x5DE7CD).setStroke()
    trace.stroke()
    cg.restoreGState()
    // Edge connector and milled fasteners.
    box(298, 112, 428, 102, 22, [0x0B1014])
    for i in 0..<10 where i != 7 {
        box(316 + CGFloat(i) * 40, 118, 31, 79, 5, [0xDAA058, 0xF9DBA6, 0xB0854C])
    }
    if size > 32 {
        for x: CGFloat in [225, 799] {
            for y: CGFloat in [207, 835] {
                box(x-24, y-24, 48, 48, 24, [0x0E161D, 0x7C868D])
                box(x-19, y-19, 38, 38, 19, [0x879198, 0x363D43])
                box(x-14, y-4, 28, 8, 4, [0x151D24])
            }
        }
    }
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let suffix = factor == 2 ? "@2x" : ""
        try draw(size * factor, to: output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
