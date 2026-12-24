// Draws the app icon: the two front seats seen from the back seat. The passenger seat, on the left in a
// right-hand-drive car, is the lit one. That is the shotgun seat.
// Run from the repo root: swift design/icon.swift Shotgun/Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit

let S: CGFloat = 1024
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func rgb(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
func poly(_ p: [(CGFloat, CGFloat)], _ c: CGColor, round: CGFloat = 0) {
    ctx.addLines(between: p.map { CGPoint(x: $0.0, y: $0.1) }); ctx.closePath()
    ctx.setFillColor(c); ctx.setStrokeColor(c); ctx.setLineWidth(round); ctx.setLineJoin(.round)
    ctx.drawPath(using: round > 0 ? .fillStroke : .fill)
}
let trip = rgb(0xD4167F), night = rgb(0x1C0716), lit = rgb(0xFFF1F8)

ctx.setFillColor(trip); ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))

// The road through the windscreen: dashes that grow as they come closer.
for (y0, y1, w0, w1) in [(250.0, 520.0, 74.0, 50.0), (600.0, 745.0, 42.0, 30.0), (795.0, 875.0, 26.0, 19.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
    poly([(512 - w0 / 2, y0), (512 + w0 / 2, y0), (512 + w1 / 2, y1), (512 - w1 / 2, y1)], lit)
}

func seat(_ x: CGFloat, _ c: CGColor) {
    // Backrest, wider at the shoulders and cut off by the bottom edge.
    poly([(x - 150, -80), (x + 150, -80), (x + 128, 505), (x - 128, 505)], c, round: 96)
    for dx in [-52, 52] as [CGFloat] { ctx.setFillColor(c); ctx.fill(CGRect(x: x + dx - 13, y: 520, width: 26, height: 90)) }
    poly([(x - 82, 640), (x + 82, 640), (x + 70, 750), (x - 70, 750)], c, round: 84)
}
seat(240, lit)
seat(784, night)

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
