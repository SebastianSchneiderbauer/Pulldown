// Renders the Pulldown app icon (1024 px) and writes an .iconset for iconutil.
// Usage: swift scripts/make_icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ size: Int) -> Data {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)
    func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    // macOS icon grid: 824 pt body, centred, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [rgb(0.13, 0.13, 0.15), rgb(0.04, 0.04, 0.05)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // Five bars: three pale ones are the stem of a down arrow, two orange ones its head.
    let pale = [rgb(0.98, 0.97, 0.95), rgb(0.80, 0.79, 0.77)]
    let warm = [rgb(1, 0.60, 0.20), rgb(1, 0.33, 0.25)]
    let height: CGFloat = 76, step: CGFloat = 114
    for (i, width) in [184.0, 184.0, 184.0, 540.0, 270.0].enumerated() {
        let bar = CGRect(x: 512 - width / 2, y: 512 + 2 * step - CGFloat(i) * step - height / 2, width: width, height: height)
        let shape = CGPath(roundedRect: bar, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
        // Each colour runs across its whole group, so the bars read as one shape.
        let gradient = CGGradient(colorsSpace: cs, colors: (i < 3 ? pale : warm) as CFArray, locations: [0, 1])!
        ctx.saveGState(); ctx.addPath(shape); ctx.clip()
        if i < 3 { ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 780), end: CGPoint(x: 512, y: 470), options: []) }
        else { ctx.drawLinearGradient(gradient, start: CGPoint(x: 242, y: 440), end: CGPoint(x: 782, y: 240), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
        ctx.restoreGState()
        // Thin highlight on the edges.
        ctx.setLineWidth(4); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.3))
        ctx.addPath(CGPath(roundedRect: bar.insetBy(dx: 2, dy: 2), cornerWidth: height / 2 - 2, cornerHeight: height / 2 - 2, transform: nil)); ctx.strokePath()
    }
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
