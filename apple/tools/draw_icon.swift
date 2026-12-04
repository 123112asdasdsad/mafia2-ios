// The app icon, drawn in code (no game art): a black ink stroke across a dark red ground with MAFIA above a large
// II, in the launcher's serif. Usage: swift draw_icon.swift <out.png>
import AppKit
import CoreGraphics

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let S = CGFloat(size)

// ground: deep red at the centre to near black at the edges
let ground = CGGradient(colorsSpace: cs, colors: [CGColor(red: 0.42, green: 0.06, blue: 0.05, alpha: 1),
                                                  CGColor(red: 0.16, green: 0.03, blue: 0.03, alpha: 1),
                                                  CGColor(red: 0.04, green: 0.02, blue: 0.02, alpha: 1)] as CFArray,
                        locations: [0, 0.55, 1])!
ctx.drawRadialGradient(ground, startCenter: CGPoint(x: S / 2, y: S * 0.55), startRadius: 0,
                       endCenter: CGPoint(x: S / 2, y: S / 2), endRadius: S * 0.75, options: [.drawsAfterEndLocation])

// the ink stroke, drawn with y going down (the stroke's top first)
ctx.saveGState()
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)
// the ink stroke: ragged ends, a wavy body, a few drips (fixed seed: the same shape every build)
var seed: UInt64 = 0x1945
func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 100000) / 100000 }
let top = S * 0.30, bottom = S * 0.60, left = S * 0.04, right = S * 0.96
let p = CGMutablePath()
p.move(to: CGPoint(x: left + 20, y: top + 10))
var x = left + 20
while x < right - 20 { x += 14 + rnd() * 26; p.addLine(to: CGPoint(x: min(x, right - 20), y: top + rnd() * 12 + sin(x / 90) * 6)) }
for k in 0...16 { let y = top + (bottom - top) * CGFloat(k) / 16; p.addLine(to: CGPoint(x: right - rnd() * 16 - sin(CGFloat(k) * 0.8) * 6, y: y)) }
x = right - 20
while x > left + 20 {
    x -= 14 + rnd() * 26
    let drip = rnd() > 0.93 ? 12 + rnd() * 26 : 0
    p.addLine(to: CGPoint(x: max(x, left + 20), y: bottom + rnd() * 12 - 6 + drip + sin(x / 70) * 5))
}
for k in 0...16 { let y = bottom - (bottom - top) * CGFloat(k) / 16; p.addLine(to: CGPoint(x: left + rnd() * 16 + sin(CGFloat(k) * 0.9) * 6, y: y)) }
p.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.8))
ctx.setFillColor(CGColor(red: 0.02, green: 0.015, blue: 0.015, alpha: 0.96))
ctx.addPath(p)
ctx.fillPath()
ctx.restoreGState()
// a thin dry trail under the stroke
ctx.setFillColor(CGColor(red: 0.02, green: 0.015, blue: 0.015, alpha: 0.9))
let t = CGMutablePath()
t.move(to: CGPoint(x: S * 0.12, y: bottom + 70))
t.addCurve(to: CGPoint(x: S * 0.9, y: bottom + 58), control1: CGPoint(x: S * 0.4, y: bottom + 52), control2: CGPoint(x: S * 0.65, y: bottom + 80))
t.addLine(to: CGPoint(x: S * 0.86, y: bottom + 66))
t.addCurve(to: CGPoint(x: S * 0.12, y: bottom + 76), control1: CGPoint(x: S * 0.6, y: bottom + 86), control2: CGPoint(x: S * 0.4, y: bottom + 60))
t.closeSubpath()
ctx.addPath(t)
ctx.fillPath()
ctx.restoreGState()

// the title in a serif (New York, the launcher's), bone white
let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.current = ns
func serif(_ s: CGFloat, _ w: NSFont.Weight) -> NSFont {
    let f = NSFont.systemFont(ofSize: s, weight: w)
    return NSFont(descriptor: f.fontDescriptor.withDesign(.serif) ?? f.fontDescriptor, size: s) ?? f
}
let bone = NSColor(red: 0.95, green: 0.92, blue: 0.86, alpha: 1)
func draw(_ s: String, _ font: NSFont, kern: CGFloat, centerY: CGFloat, color: NSColor) {
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    let b = a.size()
    a.draw(at: CGPoint(x: (S - b.width + kern) / 2, y: centerY - b.height / 2))
}
// CoreGraphics' y goes up: the stroke spans 0.36..0.66 from the bottom
draw("MAFIA", serif(150, .regular), kern: 34, centerY: S * 0.55, color: bone)
draw("II", serif(240, .semibold), kern: 10, centerY: S * 0.21, color: NSColor(red: 0.86, green: 0.16, blue: 0.12, alpha: 1))
NSGraphicsContext.current = nil

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
