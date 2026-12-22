import CoreGraphics
import Foundation
import ImageIO

// Render the original vector artwork independently for each Finder icon size.
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

// Draw in a 1024-unit, top-left coordinate space, at each requested resolution.
extension CGMutablePath {
    func start(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    func line(_ x: CGFloat, _ y: CGFloat) { addLine(to: CGPoint(x: x, y: y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
    }
}

func path(_ build: (CGMutablePath) -> Void) -> CGPath {
    let p = CGMutablePath()
    build(p)
    p.closeSubpath()
    return p
}

let tile = path { p in
    p.start(370, 100)
    for corner in 0..<4 {
        let t = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(corner) * .pi / 2)
            .translatedBy(x: -512, y: -512)
        p.addLine(to: CGPoint(x: 654, y: 100), transform: t)
        p.addCurve(to: CGPoint(x: 924, y: 370), control1: CGPoint(x: 862, y: 100),
                   control2: CGPoint(x: 924, y: 162), transform: t)
    }
}

// One continuous breaking crest and the hollow it curls around.
func drawCrest(_ p: CGMutablePath) {
    p.start(86, 628)
    p.curve(292, 611, 266, 239, 573, 239)
    p.curve(695, 239, 796, 319, 806, 436)
    p.curve(807, 447, 797, 451, 790, 442)
    p.curve(718, 352, 589, 402, 589, 510)
    p.curve(589, 638, 745, 694, 941, 523)
}

let wave = path { p in
    drawCrest(p)
    p.line(941, 941)
    p.line(86, 941)
}

func render(pixels: Int) -> CGImage {
    let scale = CGFloat(pixels) / 1024
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                        bytesPerRow: pixels * 4, space: rgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: scale, y: -scale)
    func fill(_ p: CGPath, _ colors: [CGColor], _ start: CGPoint, _ end: CGPoint) {
        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hue: Int, _ opacity: CGFloat) {
        let center = CGPoint(x: x, y: y)
        let colors = [color(hue, opacity), color(hue, 0)] as CFArray
        let gradient = CGGradient(colorsSpace: rgb, colors: colors, locations: nil)!
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
    }

    func edge(_ p: CGPath, strength: CGFloat) {
        guard pixels >= 64 else { return }
        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        ctx.addPath(p)
        ctx.setLineWidth(6)
        ctx.setStrokeColor(color(0xffffff, strength))
        ctx.strokePath()
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 24 * scale,
                  color: color(0x080929, 0.38))
    ctx.addPath(tile)
    ctx.setFillColor(color(0x0b143d))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(tile)
    ctx.clip()

    fill(tile, [color(0x253ba2), color(0x0b1949), color(0x080529)],
         CGPoint(x: 210, y: 78), CGPoint(x: 690, y: 718))
    glow(140, 245, 530, 0x089aff, 0.44)
    glow(835, 180, 440, 0x915afe, 0.54)
    glow(668, 491, 206, 0x385eff, 0.35)

    glow(437, 381, 315, 0x4edcff, 0.34)
    ctx.saveGState()
    ctx.addPath(wave)
    ctx.clip()
    fill(tile, [color(0xc9ffff), color(0x01ffed), color(0x0274fb), color(0x3b35f2), color(0x200b75)],
         CGPoint(x: 482, y: 266), CGPoint(x: 600, y: 946))
    glow(590, 516, 206, 0x111daa, 0.76)

    let outer = path { p in
        p.start(77, 657)
        p.curve(292, 633, 368, 376, 539, 316)
        p.curve(666, 272, 781, 358, 811, 462)
        p.line(848, 203)
        p.line(83, 185)
    }
    fill(outer, [color(0x14ceff), color(0xabfffa), color(0xffffff)],
         CGPoint(x: 287, y: 586), CGPoint(x: 513, y: 244))

    let curl = path { p in
        p.start(809, 474)
        p.curve(674, 187, 337, 445, 522, 647)
        p.curve(622, 756, 865, 656, 981, 482)
        p.line(944, 245)
    }
    fill(curl, [color(0x70fff9), color(0x029bf6), color(0x1622b9)],
         CGPoint(x: 677, y: 334), CGPoint(x: 517, y: 617))

    glow(730, 578, 257, 0x02ffed, 0.72)
    edge(curl, strength: 0.30)

    let current = path { p in
        p.start(60, 723)
        p.curve(246, 680, 341, 463, 465, 391)
        p.curve(310, 564, 442, 742, 666, 769)
        p.curve(811, 777, 895, 679, 977, 619)
        p.line(972, 980)
        p.line(63, 980)
    }
    fill(current, [color(0x66ffff), color(0x2d7efe), color(0x4b28dd), color(0x1a0773)],
         CGPoint(x: 289, y: 503), CGPoint(x: 501, y: 815))

    edge(current, strength: 0.32)

    let foam = path { p in
        p.start(305, 845)
        p.curve(477, 637, 625, 875, 974, 487)
        p.line(983, 972)
        p.line(151, 960)
    }
    fill(foam, [color(0x3317bd), color(0x139fff), color(0x82fff3)],
         CGPoint(x: 446, y: 778), CGPoint(x: 852, y: 551))
    edge(foam, strength: 0.48)

    let trough = path { p in
        p.start(69, 804)
        p.curve(405, 518, 513, 1050, 949, 645)
        p.line(964, 976)
        p.line(52, 974)
    }
    fill(trough, [color(0x6b86ff), color(0x3623e3), color(0x180890)],
         CGPoint(x: 522, y: 705), CGPoint(x: 532, y: 931))
    ctx.saveGState()
    ctx.addPath(trough)
    ctx.clip()
    glow(260, 856, 303, 0xb34aff, 0.78)
    glow(931, 592, 431, 0x009fff, 1)
    ctx.restoreGState()
    edge(trough, strength: 0.45)
    ctx.restoreGState()
    edge(wave, strength: 0.44)
    ctx.addPath(tile)
    ctx.setLineWidth(10)
    ctx.setStrokeColor(color(0xffffff, 0.23))
    ctx.strokePath()
    return ctx.makeImage()!
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let url = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let png = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(png, render(pixels: size * scale), nil)
        precondition(CGImageDestinationFinalize(png))
    }
}

// Reuse the crest with an open silhouette for the 18-point menu bar template.
let mark = path { p in
    drawCrest(p)
    p.curve(873, 744, 700, 852, 453, 762)
    p.curve(282, 700, 166, 782, 86, 628)
}
let menuURL = directory.deletingLastPathComponent().appendingPathComponent("RimwaveMenuTemplate.pdf")
var box = CGRect(x: 0, y: 0, width: 18, height: 18)
let pdf = CGContext(menuURL as CFURL, mediaBox: &box, nil)!
pdf.beginPDFPage(nil)
pdf.translateBy(x: box.midX, y: box.midY)
pdf.scaleBy(x: 0.020, y: -0.020)
pdf.translateBy(x: -512, y: -512)
pdf.setFillColor(gray: 0, alpha: 1)
pdf.addPath(mark)
pdf.fillPath()
pdf.endPDFPage()
pdf.closePDF()
