// Page Workshop icon — original art drawn with Core Graphics (no SF Symbols, no borrowed art).
// A sheet of paper with a folded corner and text lines, a pencil across it.
// Usage: swift make-icon.swift <outdir>
import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let S: CGFloat = 1024

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255,
            blue: CGFloat(h & 255) / 255, alpha: a)
}

struct Palette {
    var bgTop, bgBottom, page, fold, line, accentLine, shadow: CGColor
}
let light = Palette(bgTop: rgb(0x4FA3FF), bgBottom: rgb(0x0A5BD6), page: rgb(0xFFFFFF), fold: rgb(0xD6E4F5),
                    line: rgb(0xB9C8DB), accentLine: rgb(0x0A5BD6), shadow: rgb(0x002A66, 0.35))
let dark = Palette(bgTop: rgb(0x1C2733), bgBottom: rgb(0x070B10), page: rgb(0x2C3846), fold: rgb(0x1E2832),
                   line: rgb(0x52647A), accentLine: rgb(0x4FA3FF), shadow: rgb(0x000000, 0.6))

func draw(_ p: Palette, macShape: Bool) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Core Graphics is y-up; flip so coordinates read top-down.
    ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)

    // Canvas: full bleed for iOS (system masks it); Apple's 824-pt rounded square for Mac.
    var art = CGRect(x: 0, y: 0, width: S, height: S)
    if macShape {
        art = CGRect(x: 100, y: 100, width: 824, height: 824)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.35))
        ctx.addPath(CGPath(roundedRect: art, cornerWidth: 185, cornerHeight: 185, transform: nil))
        ctx.setFillColor(p.bgBottom); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: art, cornerWidth: 185, cornerHeight: 185, transform: nil))
        ctx.clip()
    }
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [p.bgTop, p.bgBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: art.midX, y: art.minY),
                           end: CGPoint(x: art.midX, y: art.maxY), options: [])

    // Everything below is laid out on a 1024 grid, then scaled into the art rect.
    ctx.translateBy(x: art.minX, y: art.minY)
    ctx.scaleBy(x: art.width / S, y: art.height / S)

    // Page with folded top-right corner.
    let pg = CGRect(x: 262, y: 190, width: 470, height: 610)
    let foldSize: CGFloat = 120
    let page = CGMutablePath()
    page.move(to: CGPoint(x: pg.minX, y: pg.minY))
    page.addLine(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY))
    page.addLine(to: CGPoint(x: pg.maxX, y: pg.minY + foldSize))
    page.addLine(to: CGPoint(x: pg.maxX, y: pg.maxY))
    page.addLine(to: CGPoint(x: pg.minX, y: pg.maxY))
    page.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 36, color: p.shadow)
    ctx.addPath(page); ctx.setFillColor(p.page); ctx.fillPath()
    ctx.restoreGState()

    let fold = CGMutablePath()
    fold.move(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY))
    fold.addLine(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY + foldSize))
    fold.addLine(to: CGPoint(x: pg.maxX, y: pg.minY + foldSize))
    fold.closeSubpath()
    ctx.addPath(fold); ctx.setFillColor(p.fold); ctx.fillPath()

    // Title bar + text lines.
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor) {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                           cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        ctx.setFillColor(c); ctx.fillPath()
    }
    bar(pg.minX + 50, pg.minY + 70, 230, 40, p.accentLine)
    let widths: [CGFloat] = [370, 330, 370, 250, 350, 300]
    for (i, w) in widths.enumerated() {
        bar(pg.minX + 50, pg.minY + 170 + CGFloat(i) * 62, w, 26, p.line)
    }

    // Pencil, drawn pointing down-left across the page's lower right.
    ctx.saveGState()
    ctx.translateBy(x: 690, y: 690)
    ctx.rotate(by: .pi / 4 + .pi / 2)       // point toward lower-left
    let bodyW: CGFloat = 86, bodyL: CGFloat = 400
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 26, color: p.shadow)
    // body
    ctx.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: -bodyW / 2, width: bodyL, height: bodyW), transform: nil))
    ctx.setFillColor(rgb(0xFFB020)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: -bodyW / 2, width: bodyL, height: bodyW / 3), transform: nil))
    ctx.setFillColor(rgb(0xFFC94D)); ctx.fillPath()
    ctx.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: bodyW / 6, width: bodyL, height: bodyW / 3), transform: nil))
    ctx.setFillColor(rgb(0xE8940A)); ctx.fillPath()
    // ferrule + eraser
    ctx.addPath(CGPath(rect: CGRect(x: -bodyL / 2 - 46, y: -bodyW / 2, width: 46, height: bodyW), transform: nil))
    ctx.setFillColor(rgb(0xC9CED6)); ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: -bodyL / 2 - 110, y: -bodyW / 2, width: 74, height: bodyW),
                       cornerWidth: 22, cornerHeight: 22, transform: nil))
    ctx.setFillColor(rgb(0xF2788A)); ctx.fillPath()
    // sharpened wood + graphite tip
    let tipL: CGFloat = 120
    let wood = CGMutablePath()
    wood.move(to: CGPoint(x: bodyL / 2, y: -bodyW / 2))
    wood.addLine(to: CGPoint(x: bodyL / 2 + tipL, y: 0))
    wood.addLine(to: CGPoint(x: bodyL / 2, y: bodyW / 2))
    wood.closeSubpath()
    ctx.addPath(wood); ctx.setFillColor(rgb(0xF4D3A6)); ctx.fillPath()
    let lead = CGMutablePath()
    let f: CGFloat = 0.62
    lead.move(to: CGPoint(x: bodyL / 2 + tipL * f, y: -bodyW / 2 * (1 - f)))
    lead.addLine(to: CGPoint(x: bodyL / 2 + tipL, y: 0))
    lead.addLine(to: CGPoint(x: bodyL / 2 + tipL * f, y: bodyW / 2 * (1 - f)))
    lead.closeSubpath()
    ctx.addPath(lead); ctx.setFillColor(rgb(0x333A44)); ctx.fillPath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

func save(_ img: CGImage, _ name: String, opaque: Bool) {
    var image = img
    if opaque {
        // iOS app icons must have no alpha channel.
        let c = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        image = c.makeImage()!
    }
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    print("wrote \(name)")
}

save(draw(light, macShape: false), "PageWorkshop-light-1024.png", opaque: true)
save(draw(dark, macShape: false), "PageWorkshop-dark-1024.png", opaque: true)
save(draw(light, macShape: true), "PageWorkshop-mac-1024.png", opaque: false)
