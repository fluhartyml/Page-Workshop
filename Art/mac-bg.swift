// Mac icon base: white rounded square (Apple's 824 grid) with a thin edge, transparent outside.
// The art layer is scaled to 824 and centered by a second file.
import AppKit
let S: CGFloat = 1024; let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func ctx() -> CGContext { CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)! }
func save(_ i: CGImage, _ n: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: n)) }
let r = CGRect(x: 100, y: 100, width: 824, height: 824)
let a = CommandLine.arguments
for (bgHex, name) in [(CGFloat(1), "pw-mac-bg-white.png")] {
  // Grok 16:12 should-fixes: no baked shadow (macOS draws its own); a thin gray edge so the white
  // square holds up against white at small sizes (Settings, a small Dock).
  let c = ctx()
  let shape = CGPath(roundedRect: r, cornerWidth: 185, cornerHeight: 185, transform: nil)
  c.addPath(shape); c.setFillColor(CGColor(gray: bgHex, alpha: 1)); c.fillPath()
  c.addPath(CGPath(roundedRect: r.insetBy(dx: 3, dy: 3), cornerWidth: 182, cornerHeight: 182, transform: nil))
  c.setStrokeColor(CGColor(srgbRed: 0x8F/255, green: 0xA3/255, blue: 0xBA/255, alpha: 0.9)); c.setLineWidth(6); c.strokePath()
  save(c.makeImage()!, name)
}
// Art scaled into the rounded square, clipped to it.
let art = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let c = ctx(); c.addPath(CGPath(roundedRect: r, cornerWidth: 185, cornerHeight: 185, transform: nil)); c.clip()
c.draw(art, in: r); save(c.makeImage()!, "pw-mac-art-B.png")
