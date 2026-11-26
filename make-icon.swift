// Renders the Helix Sidechain app icon: dark squircle + glowing amber double helix.
// Usage: ./make-icon  (writes icon-source.png, 1024x1024, in the current directory)

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let s: CGFloat = 1024

guard let ctx = CGContext(data: nil, width: Int(s), height: Int(s), bitsPerComponent: 8,
                          bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("cannot create context")
}

// MARK: background (clipped to macOS-style squircle)

let radius = s * 0.2250
let rect = CGRect(x: 0, y: 0, width: s, height: s)
ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()

let bgColors = [CGColor(red: 0.17, green: 0.17, blue: 0.20, alpha: 1),
                CGColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1)] as CFArray
let bgGrad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: bgColors, locations: [0, 1])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])

// subtle top highlight
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.045))
ctx.fill(CGRect(x: 0, y: s * 0.86, width: s, height: s * 0.14))

// MARK: helix geometry

let x0 = s * 0.235
let x1 = s * 0.765
let midY = s * 0.5
let amp = s * 0.135
let cycles = 2.0

func yAt(_ t: Double, phase: Double) -> CGFloat {
    midY + amp * CGFloat(sin(2 * Double.pi * cycles * t + phase))
}
func xAt(_ t: Double) -> CGFloat {
    x0 + (x1 - x0) * CGFloat(t)
}
func strandPath(phase: Double) -> CGPath {
    let p = CGMutablePath()
    var t = 0.0
    var first = true
    while t <= 1.0001 {
        let pt = CGPoint(x: xAt(t), y: yAt(t, phase: phase))
        if first { p.move(to: pt); first = false } else { p.addLine(to: pt) }
        t += 0.002
    }
    return p
}

func strokeStrand(_ path: CGPath, width: CGFloat, color: CGColor, glowBlur: CGFloat, glowColor: CGColor) {
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(color)
    ctx.setShadow(offset: .zero, blur: glowBlur, color: glowColor)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
}

let violet = CGColor(red: 0.70, green: 0.45, blue: 1.00, alpha: 1)
let core = CGColor(red: 0.88, green: 0.78, blue: 1.00, alpha: 1)
let glow = CGColor(red: 0.70, green: 0.45, blue: 1.00, alpha: 0.85)

// rungs (behind the strands)
ctx.saveGState()
ctx.setLineCap(.round)
ctx.setLineWidth(s * 0.011)
ctx.setStrokeColor(CGColor(red: 0.80, green: 0.62, blue: 1.00, alpha: 0.50))
ctx.setShadow(offset: .zero, blur: s * 0.02, color: CGColor(red: 0.70, green: 0.45, blue: 1.00, alpha: 0.4))
var rungs = 0
var rt = 0.035
while rt < 1.0 {
    let x = xAt(rt)
    let ya = yAt(rt, phase: 0)
    let yb = yAt(rt, phase: Double.pi)
    ctx.move(to: CGPoint(x: x, y: ya))
    ctx.addLine(to: CGPoint(x: x, y: yb))
    ctx.strokePath()
    rungs += 1
    rt += 1.0 / 13.0
}
ctx.restoreGState()

// strand B (slightly dimmer, feels behind)
let strandB = strandPath(phase: Double.pi)
strokeStrand(strandB, width: s * 0.026, color: CGColor(red: 0.58, green: 0.34, blue: 0.96, alpha: 0.9),
             glowBlur: s * 0.045, glowColor: glow)
strokeStrand(strandB, width: s * 0.010, color: CGColor(red: 0.82, green: 0.70, blue: 1.00, alpha: 0.9),
             glowBlur: s * 0.02, glowColor: glow)

// strand A (bright, in front)
let strandA = strandPath(phase: 0)
strokeStrand(strandA, width: s * 0.028, color: violet, glowBlur: s * 0.05, glowColor: glow)
strokeStrand(strandA, width: s * 0.011, color: core, glowBlur: s * 0.025, glowColor: glow)

// MARK: export

guard let image = ctx.makeImage() else { fatalError("render failed") }
let outURL = URL(fileURLWithPath: "icon-source.png")
guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("cannot create destination")
}
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote icon-source.png (\(Int(s))x\(Int(s))), \(rungs) rungs")
