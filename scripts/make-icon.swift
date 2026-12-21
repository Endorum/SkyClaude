// Renders the SkyClaude app icon (a parachute carrying a pointer on a warm gradient tile) into an .iconset folder.
// usage: make-icon <output.iconset>
import AppKit
import CoreGraphics

func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)                                   // draw on a 1024 grid, y up

    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r, g, b, a])!
    }

    // Tile: macOS icon grid (824 pt body, 100 pt margin), continuous-looking corners.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.30))
    ctx.addPath(tile)
    ctx.setFillColor(color(0.93, 0.40, 0.24))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(1.00, 0.66, 0.42), color(0.97, 0.45, 0.27), color(0.84, 0.27, 0.20)] as CFArray,
                              locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Soft sky glow behind the canopy.
    let glow = CGGradient(colorsSpace: space, colors: [color(1, 1, 1, 0.30), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 640), startRadius: 0, endCenter: CGPoint(x: 512, y: 640),
                           endRadius: 420, options: [])
    ctx.restoreGState()

    // Hairline highlight along the top edge.
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
    ctx.setStrokeColor(color(1, 1, 1, 0.22))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // Parachute canopy.
    let cx: CGFloat = 512, baseY: CGFloat = 560, radius: CGFloat = 250
    let hang = CGPoint(x: 512, y: 352)                         // where the lines meet: the pointer's tip
    let joints: [CGFloat] = [cx - radius, cx - radius / 3, cx + radius / 3, cx + radius]

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0.45, 0.10, 0.05, 0.35))

    // Suspension lines.
    ctx.setStrokeColor(color(1, 1, 1, 0.92))
    ctx.setLineWidth(11)
    ctx.setLineCap(.round)
    for x in joints {
        ctx.move(to: CGPoint(x: x, y: baseY - 4))
        ctx.addLine(to: hang)
    }
    ctx.strokePath()

    let canopy = CGMutablePath()
    canopy.move(to: CGPoint(x: cx - radius, y: baseY))
    canopy.addArc(center: CGPoint(x: cx, y: baseY), radius: radius, startAngle: .pi, endAngle: 0, clockwise: true)
    for i in stride(from: joints.count - 1, to: 0, by: -1) {    // scalloped hem
        let a = joints[i], b = joints[i - 1]
        canopy.addQuadCurve(to: CGPoint(x: b, y: baseY), control: CGPoint(x: (a + b) / 2, y: baseY + 58))
    }
    canopy.closeSubpath()
    ctx.addPath(canopy)
    ctx.setFillColor(color(1, 1, 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Canopy panels: two soft seams.
    ctx.saveGState()
    ctx.addPath(canopy)
    ctx.clip()
    ctx.setStrokeColor(color(0.95, 0.45, 0.28, 0.55))
    ctx.setLineWidth(9)
    for x in [joints[1], joints[2]] {
        ctx.move(to: CGPoint(x: x, y: baseY + 20))
        ctx.addQuadCurve(to: CGPoint(x: cx, y: baseY + radius + 6), control: CGPoint(x: x + (x < cx ? -34 : 34), y: baseY + radius * 0.72))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // The pointer hanging from the lines.
    let unit: [(CGFloat, CGFloat)] = [(0, 0), (0, 1.0), (0.26, 0.77), (0.43, 1.17), (0.60, 1.10), (0.43, 0.71), (0.77, 0.71)]
    let scale: CGFloat = 215
    let tip = CGPoint(x: hang.x - 0.20 * scale, y: hang.y + 8)
    let pointer = CGMutablePath()
    for (i, p) in unit.enumerated() {
        let point = CGPoint(x: tip.x + p.0 * scale, y: tip.y - p.1 * scale)
        if i == 0 { pointer.move(to: point) } else { pointer.addLine(to: point) }
    }
    pointer.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0.40, 0.08, 0.04, 0.40))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)           // one shadow for fill and outline together
    ctx.addPath(pointer)
    ctx.setFillColor(color(1, 1, 1))
    ctx.setStrokeColor(color(1, 1, 1))
    ctx.setLineWidth(16)
    ctx.setLineJoin(.round)
    ctx.drawPath(using: .fillStroke)
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon <output.iconset>\n".utf8))
    exit(64)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try render(pixels: points * scale).write(to: out.appendingPathComponent(name))
}
