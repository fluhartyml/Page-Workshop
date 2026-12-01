// Page Workshop icon ART layers — original, drawn with Core Graphics (no SF Symbols, no brand art).
// Transparent background; Layerworks composites it over a white (light) or black (dark) layer.
// Design A: page + yellow pencil with a neon glow.  Design B: two pages side by side (like the
// iPhone Duo's two screens) + one plain white stylus, with a neon glow.
// Usage: swift make-art.swift <outdir>
import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let S: CGFloat = 1024
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255,
            blue: CGFloat(h & 255) / 255, alpha: a)
}

struct Look { var page, fold, line, title, glow: CGColor; var crease: CGColor? = nil; var edge: CGColor? = nil }
let lightLook = Look(page: rgb(0xFFFFFF), fold: rgb(0xD6E4F5), line: rgb(0xB9C8DB), title: rgb(0x0A84FF), glow: rgb(0x00B4FF), crease: rgb(0xCDD5DF),
                     // Grok 16:12 should-fix: a stronger edge so white pages hold up on white at small sizes.
                     edge: rgb(0x8FA3BA))
let darkLook = Look(page: rgb(0xF4F7FB), fold: rgb(0xC9D6E6), line: rgb(0xAFBFD3), title: rgb(0x0A84FF), glow: rgb(0x00E5FF))

func canvas() -> CGContext {
    let c = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                      space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: S); c.scaleBy(x: 1, y: -1)
    return c
}

/// Draws `shape` three times with widening glow, then once crisp.
func glowing(_ c: CGContext, _ glow: CGColor, _ shape: () -> Void) {
    for blur in [60.0, 30.0, 12.0] {
        c.saveGState(); c.setShadow(offset: .zero, blur: blur, color: glow); shape(); c.restoreGState()
    }
    shape()
}

func bar(_ c: CGContext, _ r: CGRect, _ col: CGColor) {
    let rad = min(r.width, r.height) / 2
    c.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
    c.setFillColor(col); c.fillPath()
}

func page(_ c: CGContext, _ pg: CGRect, _ L: Look, fold foldSize: CGFloat, lines: [CGFloat], lineH: CGFloat, gap: CGFloat, dockRight: Bool = false, foldLeft: Bool = false, glow useGlow: Bool = true,
          sheet: Bool = true, bars: Bool = true, text: Bool = true) {
    // His word 11-30: the left page folds on its LEFT corner (mirror the outline + fold only).
    c.saveGState()
    if foldLeft { c.translateBy(x: pg.midX * 2, y: 0); c.scaleBy(x: -1, y: 1) }
    let p = CGMutablePath()
    p.move(to: CGPoint(x: pg.minX, y: pg.minY))
    p.addLine(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY))
    p.addLine(to: CGPoint(x: pg.maxX, y: pg.minY + foldSize))
    p.addLine(to: CGPoint(x: pg.maxX, y: pg.maxY))
    p.addLine(to: CGPoint(x: pg.minX, y: pg.maxY))
    p.closeSubpath()
    if sheet {
    if useGlow { glowing(c, L.glow) { c.addPath(p); c.setFillColor(L.page); c.fillPath() } }
    else { c.addPath(p); c.setFillColor(L.page); c.fillPath() }
    let f = CGMutablePath()
    f.move(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY))
    f.addLine(to: CGPoint(x: pg.maxX - foldSize, y: pg.minY + foldSize))
    f.addLine(to: CGPoint(x: pg.maxX, y: pg.minY + foldSize))
    f.closeSubpath()
    c.addPath(f); c.setFillColor(L.fold); c.fillPath()
    if let edge = L.edge, !useGlow {
        c.addPath(p); c.setStrokeColor(edge); c.setLineWidth(8); c.setLineJoin(.round); c.strokePath()
    }
    }
    c.restoreGState()
    let inset = pg.width * 0.11
    var textW = pg.width - 2 * inset
    if dockRight {
        // His idea 11-30: the blue bar moves to the right side, like the Duo's navigation dock.
        // His word 11-30: dock bar 1/2 to 1/3 of its first length → 40%, centered in its span.
        let w = lineH * 1.5
        let top = pg.minY + foldSize + inset * 0.6, full = pg.maxY - top - inset * 0.9
        let len = full * 0.4
        if bars { bar(c, CGRect(x: pg.maxX - inset * 0.7 - w, y: top + (full - len) / 2, width: w, height: len), L.title) }
        textW -= w + inset * 0.4
    } else {
        let tw = pg.width * 0.49
        if bars { bar(c, CGRect(x: foldLeft ? pg.maxX - inset - tw : pg.minX + inset, y: pg.minY + pg.height * 0.11, width: tw, height: lineH * 1.5),
            // His word 11-30: lighter so it doesn't compete with the dock bar.
            L.title.copy(alpha: 0.38)!) }
    }
    if text { for (i, w) in lines.enumerated() {
        bar(c, CGRect(x: pg.minX + inset, y: pg.minY + pg.height * 0.27 + CGFloat(i) * gap,
                      width: textW * w, height: lineH), L.line)
    } }
}

func pencil(_ c: CGContext, at p: CGPoint, length bodyL: CGFloat, width bodyW: CGFloat, glow: CGColor) {
    c.saveGState()
    c.translateBy(x: p.x, y: p.y); c.rotate(by: .pi * 3 / 4)
    let tipL = bodyW * 1.4
    let whole = CGMutablePath()
    whole.addRect(CGRect(x: -bodyL / 2 - 110, y: -bodyW / 2, width: bodyL + 110, height: bodyW))
    whole.move(to: CGPoint(x: bodyL / 2, y: -bodyW / 2)); whole.addLine(to: CGPoint(x: bodyL / 2 + tipL, y: 0))
    whole.addLine(to: CGPoint(x: bodyL / 2, y: bodyW / 2)); whole.closeSubpath()
    for blur in [60.0, 30.0, 12.0] {
        c.saveGState(); c.setShadow(offset: .zero, blur: blur, color: glow)
        c.addPath(whole); c.setFillColor(glow); c.fillPath(); c.restoreGState()
    }
    c.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: -bodyW / 2, width: bodyL, height: bodyW), transform: nil))
    c.setFillColor(rgb(0xFFB020)); c.fillPath()
    c.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: -bodyW / 2, width: bodyL, height: bodyW / 3), transform: nil))
    c.setFillColor(rgb(0xFFC94D)); c.fillPath()
    c.addPath(CGPath(rect: CGRect(x: -bodyL / 2, y: bodyW / 6, width: bodyL, height: bodyW / 3), transform: nil))
    c.setFillColor(rgb(0xE8940A)); c.fillPath()
    c.addPath(CGPath(rect: CGRect(x: -bodyL / 2 - 46, y: -bodyW / 2, width: 46, height: bodyW), transform: nil))
    c.setFillColor(rgb(0xC9CED6)); c.fillPath()
    c.addPath(CGPath(roundedRect: CGRect(x: -bodyL / 2 - 110, y: -bodyW / 2, width: 74, height: bodyW),
                     cornerWidth: 22, cornerHeight: 22, transform: nil))
    c.setFillColor(rgb(0xF2788A)); c.fillPath()
    let wood = CGMutablePath()
    wood.move(to: CGPoint(x: bodyL / 2, y: -bodyW / 2)); wood.addLine(to: CGPoint(x: bodyL / 2 + tipL, y: 0))
    wood.addLine(to: CGPoint(x: bodyL / 2, y: bodyW / 2)); wood.closeSubpath()
    c.addPath(wood); c.setFillColor(rgb(0xF4D3A6)); c.fillPath()
    let f: CGFloat = 0.62
    let lead = CGMutablePath()
    lead.move(to: CGPoint(x: bodyL / 2 + tipL * f, y: -bodyW / 2 * (1 - f))); lead.addLine(to: CGPoint(x: bodyL / 2 + tipL, y: 0))
    lead.addLine(to: CGPoint(x: bodyL / 2 + tipL * f, y: bodyW / 2 * (1 - f))); lead.closeSubpath()
    c.addPath(lead); c.setFillColor(rgb(0x333A44)); c.fillPath()
    c.restoreGState()
}

/// A plain white stylus: rounded cap, white body, short gray cone tip. Generic, not any product's design.
func stylus(_ c: CGContext, at p: CGPoint, length L: CGFloat, width W: CGFloat, glow: CGColor) {
    c.saveGState()
    c.translateBy(x: p.x, y: p.y); c.rotate(by: .pi * 3 / 4)
    let tipL = W * 1.1
    let body = CGPath(roundedRect: CGRect(x: -L / 2, y: -W / 2, width: L, height: W), cornerWidth: W / 2, cornerHeight: W / 2, transform: nil)
    let cone = CGMutablePath()
    cone.move(to: CGPoint(x: L / 2 - W * 0.2, y: -W / 2)); cone.addLine(to: CGPoint(x: L / 2 + tipL, y: -W * 0.08))
    cone.addQuadCurve(to: CGPoint(x: L / 2 + tipL, y: W * 0.08), control: CGPoint(x: L / 2 + tipL + W * 0.12, y: 0))
    cone.addLine(to: CGPoint(x: L / 2 - W * 0.2, y: W / 2)); cone.closeSubpath()
    // His word 11-30: the stylus has no glow of its own. A thin gray outline keeps it readable on white.
    c.addPath(body); c.addPath(cone); c.setStrokeColor(rgb(0xB8C0CA)); c.setLineWidth(6); c.strokePath()
    c.addPath(cone); c.setFillColor(rgb(0xE6E9EE)); c.fillPath()
    // Tip: last bit of the cone in gray.
    let tip = CGMutablePath()
    tip.move(to: CGPoint(x: L / 2 + tipL * 0.6, y: -W * 0.22)); tip.addLine(to: CGPoint(x: L / 2 + tipL, y: -W * 0.08))
    tip.addQuadCurve(to: CGPoint(x: L / 2 + tipL, y: W * 0.08), control: CGPoint(x: L / 2 + tipL + W * 0.12, y: 0))
    tip.addLine(to: CGPoint(x: L / 2 + tipL * 0.6, y: W * 0.22)); tip.closeSubpath()
    c.addPath(tip); c.setFillColor(rgb(0x8A929C)); c.fillPath()
    c.addPath(body); c.setFillColor(rgb(0xFFFFFF)); c.fillPath()
    // Soft shading along one side so white reads on white.
    c.addPath(CGPath(roundedRect: CGRect(x: -L / 2, y: W * 0.18, width: L, height: W * 0.32), cornerWidth: W * 0.16, cornerHeight: W * 0.16, transform: nil))
    c.setFillColor(rgb(0xDDE2E8)); c.fillPath()
    c.restoreGState()
}

func designA(_ L: Look) -> CGImage {
    let c = canvas()
    page(c, CGRect(x: 262, y: 190, width: 470, height: 610), L, fold: 120,
         lines: [1, 0.88, 1, 0.68, 0.94, 0.8], lineH: 26, gap: 62)
    pencil(c, at: CGPoint(x: 690, y: 690), length: 400, width: 86, glow: L.glow)
    return c.makeImage()!
}

func designB(_ L: Look) -> CGImage {
    let c = canvas()
    let h: CGFloat = 600, w: CGFloat = 330, hinge: CGFloat = 26
    let top: CGFloat = 190, left = (S - (2 * w + hinge)) / 2
    let drawPages = { (g: Bool) in
        page(c, CGRect(x: left, y: top, width: w, height: h), L, fold: 90,
             lines: [1, 0.85, 1, 0.65, 0.92, 0.78], lineH: 22, gap: 58, foldLeft: true, glow: g)
        page(c, CGRect(x: left + w + hinge, y: top, width: w, height: h), L, fold: 90,
             lines: [0.9, 1, 0.7, 1, 0.82, 0.6], lineH: 22, gap: 58, dockRight: true, glow: g)
    }
    drawPages(true)
    // His word 11-30: no glow inside the crease. Cut it clear (dark shows black); in light mode a soft
    // gray so the two pages still read as two. Then redraw the pages crisp over any glow bleed.
    let crease = CGRect(x: left + w, y: top, width: hinge, height: h)
    c.saveGState(); c.setBlendMode(.clear); c.fill(crease); c.restoreGState()
    if let col = L.crease { c.setFillColor(col); c.fill(crease) }
    drawPages(false)
    stylus(c, at: CGPoint(x: 600, y: 730), length: 430, width: 58, glow: L.glow)
    return c.makeImage()!
}

func solid(_ hex: UInt32) -> CGImage {
    let c = canvas(); c.setFillColor(rgb(hex)); c.fill(CGRect(x: 0, y: 0, width: S, height: S)); return c.makeImage()!
}

func save(_ img: CGImage, _ name: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
        .write(to: out.appendingPathComponent(name))
    print("wrote \(name)")
}

save(designA(lightLook), "pw-art-A-light.png"); save(designA(darkLook), "pw-art-A-dark.png")
save(designB(lightLook), "pw-art-B-light.png"); save(designB(darkLook), "pw-art-B-dark.png")
save(solid(0xFFFFFF), "pw-bg-white.png"); save(solid(0x000000), "pw-bg-black.png")

// His word 11-30: "you should not have had a merged layer" — every piece is its own Layerworks layer.
func designBLayers(_ L: Look, _ mode: String) {
    let h: CGFloat = 600, w: CGFloat = 330, hinge: CGFloat = 26
    let top: CGFloat = 190, left = (S - (2 * w + hinge)) / 2
    let lr = CGRect(x: left, y: top, width: w, height: h), rr = CGRect(x: left + w + hinge, y: top, width: w, height: h)
    let crease = CGRect(x: left + w, y: top, width: hinge, height: h)
    let ll: [CGFloat] = [1, 0.85, 1, 0.65, 0.92, 0.78], rl: [CGFloat] = [0.9, 1, 0.7, 1, 0.82, 0.6]
    func one(_ name: String, _ draw: (CGContext) -> Void) { let c = canvas(); draw(c); save(c.makeImage()!, "\(name) (\(mode)).png") }
    one("Glow") { c in
        page(c, lr, L, fold: 90, lines: ll, lineH: 22, gap: 58, foldLeft: true, bars: false, text: false)
        page(c, rr, L, fold: 90, lines: rl, lineH: 22, gap: 58, dockRight: true, bars: false, text: false)
        c.saveGState(); c.setBlendMode(.clear); c.fill(crease); c.restoreGState()
    }
    if let col = L.crease { one("Crease") { c in c.setFillColor(col); c.fill(crease) } }
    one("Left Page") { c in page(c, lr, L, fold: 90, lines: ll, lineH: 22, gap: 58, foldLeft: true, glow: false, bars: false, text: false) }
    one("Right Page") { c in page(c, rr, L, fold: 90, lines: rl, lineH: 22, gap: 58, dockRight: true, glow: false, bars: false, text: false) }
    one("Left Lines") { c in page(c, lr, L, fold: 90, lines: ll, lineH: 22, gap: 58, foldLeft: true, glow: false, sheet: false, bars: false) }
    one("Right Lines") { c in page(c, rr, L, fold: 90, lines: rl, lineH: 22, gap: 58, dockRight: true, glow: false, sheet: false, bars: false) }
    one("Title Bar") { c in page(c, lr, L, fold: 90, lines: ll, lineH: 22, gap: 58, foldLeft: true, glow: false, sheet: false, text: false) }
    one("Dock Bar") { c in page(c, rr, L, fold: 90, lines: rl, lineH: 22, gap: 58, dockRight: true, glow: false, sheet: false, text: false) }
    one("Stylus") { c in stylus(c, at: CGPoint(x: 600, y: 730), length: 430, width: 58, glow: L.glow) }
    // His word 11-30: no Background layer of mine — Layerworks' own Light/Dark layers are the backgrounds.
}
designBLayers(lightLook, "light"); designBLayers(darkLook, "dark")
