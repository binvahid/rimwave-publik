import AppKit

/// Original, deterministic artwork for the three preview tracks.
enum Artwork {
    @MainActor static func cover(_ index: Int) -> NSImage {
        var painter = Painter()
        switch index {
        case 1: painter.wave()
        case 2: painter.bloom()
        default: painter.sunset()
        }
        painter.grain()
        return NSImage(cgImage: painter.context.makeImage()!, size: NSSize(width: 240, height: 240))
    }

    private struct Painter {
        let context = CGContext(data: nil, width: 240, height: 240, bitsPerComponent: 8,
                                bytesPerRow: 960, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        private var seed: UInt32 = 47

        init() {
            context.translateBy(x: 0, y: 240)
            context.scaleBy(x: 1, y: -1)
            context.setLineCap(.round)
        }

        mutating func random() -> CGFloat {
            seed = seed &* 1664525 &+ 1013904223
            return CGFloat(seed >> 8) / 16777216
        }

        func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }

        func wash(_ colors: [Int], from start: CGFloat, to end: CGFloat, tilt: CGFloat = 0) {
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors.map { color($0) } as CFArray, locations: nil)!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: start), end: CGPoint(x: tilt, y: end),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ ink: Int, _ opacity: CGFloat = 1) {
            context.setFillColor(color(ink, opacity))
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }

        mutating func sunset() {
            wash([0xb8284c, 0xff5739, 0xff9143, 0xffdf9c], from: 0, to: 150)
            dot(138, 99, 53, 0xfff5bb)
            for _ in 0..<45 {
                let y = 12 + random() * 117
                context.setFillColor(color(0xffcc80, 0.24))
                context.fillEllipse(in: CGRect(x: random() * 270 - 60, y: y, width: random() * 115, height: random() * 3))
            }
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 150, width: 240, height: 90))
            wash([0xff9d56, 0xeb4941, 0x462047], from: 150, to: 240)
            for i in 0..<540 {
                let t = random()
                let reflection = i.isMultiple(of: 2)
                let x = reflection ? 138 + (random() + random() - 1) * (30 + t * 30) : random() * 240
                context.setFillColor(color(reflection ? 0xfff7b5 : 0x4d2042, (1 - t * 0.9) * random()))
                context.fill(CGRect(x: x - 10, y: 150 + t * 85, width: 2 + random() * 28, height: 0.6 + t * 1.4))
            }
            context.restoreGState()

            // Jagged overlapping ridgelines, each one nearer and darker.
            let ridges: [([CGFloat], Int)] = [
                ([99, 83, 91, 102, 120, 131, 129, 119, 110, 90, 150], 0xf17a45),
                ([108, 98, 119, 110, 125, 139, 136, 121, 94, 84, 152], 0xc5443a),
                ([156, 156, 156, 156, 156, 156, 145, 134, 128, 100, 156], 0x872439),
                ([85, 115, 122, 139, 146, 157, 164, 164, 164, 164, 164], 0x531c34),
                ([172, 172, 172, 172, 172, 172, 172, 161, 141, 125, 172], 0x32172e),
                ([126, 157, 167, 181, 188, 188, 188, 188, 188, 188, 188], 0x23112a)
            ]
            for (points, ink) in ridges {
                let base = points.last!
                context.beginPath()
                context.move(to: CGPoint(x: 0, y: base))
                for x in stride(from: 0, through: 240, by: 2) {
                    let t = CGFloat(x) / 240 * CGFloat(points.count - 2)
                    let i = Int(t)
                    let y = points[i] + (points[i + 1] - points[i]) * (t - CGFloat(i))
                    context.addLine(to: CGPoint(x: CGFloat(x), y: y < base ? y + random() * 4 : base))
                }
                context.addLine(to: CGPoint(x: 240, y: base))
                context.setFillColor(color(ink))
                context.fillPath()
            }
        }

        mutating func wave() {
            wash([0x050838, 0x273678, 0x567fa4], from: 0, to: 185)
            dot(201, 43, 19, 0xcbf9ff)
            let wave = CGMutablePath()
            wave.move(to: CGPoint(x: 0, y: 140))
            wave.addCurve(to: CGPoint(x: 114, y: 43), control1: CGPoint(x: 46, y: 116), control2: CGPoint(x: 57, y: 43))
            wave.addCurve(to: CGPoint(x: 190, y: 141), control1: CGPoint(x: 180, y: 43), control2: CGPoint(x: 211, y: 99))
            wave.addCurve(to: CGPoint(x: 116, y: 134), control1: CGPoint(x: 174, y: 93), control2: CGPoint(x: 125, y: 99))
            wave.addCurve(to: CGPoint(x: 240, y: 141), control1: CGPoint(x: 97, y: 199), control2: CGPoint(x: 209, y: 180))
            wave.addLine(to: CGPoint(x: 240, y: 240))
            wave.addLine(to: CGPoint(x: 0, y: 240))
            wave.closeSubpath()
            context.saveGState()
            context.addPath(wave)
            context.clip()
            wash([0xd0fffb, 0x0ee2ef, 0x0e85cb, 0x07388e, 0x06143e], from: 44, to: 210)
            for i in 0..<38 {
                let t = CGFloat(i) / 38
                context.move(to: CGPoint(x: -10, y: 150 + t * 150))
                context.addCurve(to: CGPoint(x: 115, y: 52 + t * 50),
                                 control1: CGPoint(x: 66 + t * 54, y: 113 + t * 166),
                                 control2: CGPoint(x: 54 + t * 48, y: 52 + t * 50))
                context.addCurve(to: CGPoint(x: 193, y: 137),
                                 control1: CGPoint(x: 152, y: 48 + t * 42),
                                 control2: CGPoint(x: 196 - t * 36, y: 75 + t * 18))
                context.setStrokeColor(color(i.isMultiple(of: 3) ? 0x050e58 : 0x98ffff, 0.23))
                context.setLineWidth(random() * 3 + 0.3)
                context.strokePath()
            }
            for _ in 0..<25 {
                let y = random() * 45
                context.move(to: CGPoint(x: 114 - y * 0.3, y: 151 + y * 0.5))
                context.addQuadCurve(to: CGPoint(x: 240, y: 137 + y), control: CGPoint(x: 142, y: 208 + y))
                context.setStrokeColor(color(0x56ebff, random() * 0.6))
                context.setLineWidth(random() * 2)
                context.strokePath()
            }
            context.restoreGState()
            for _ in 0..<560 {
                let a = random() * 3.1 - 2.8
                let spread = random() * random()
                let r = 76 + (random() - 0.38) * (22 + spread * 60)
                dot(120 + r * cos(a), 119 + r * sin(a), (1.1 - spread) * random() * 5, 0xc8ffff, 0.85)
            }
            for _ in 0..<160 {
                let t = random()
                dot(135 + 108 * t, 172 - 31 * t * t + random() * 15, random() * 3, 0x82eefa, 0.8)
            }
        }

        mutating func bloom() {
            wash([0xfedbce, 0xbd91dc, 0x67398f], from: 0, to: 240)
            context.saveGState()
            context.translateBy(x: 115, y: 136)
            for ring in 0..<3 {
                let length = CGFloat(161 - ring * 42)
                for _ in 0..<10 {
                    context.rotate(by: .pi / 5)
                    context.saveGState()
                    context.scaleBy(x: length * (0.9 + random() * 0.2), y: length * (0.85 + random() * 0.24))
                    context.move(to: .zero)
                    context.addCurve(to: CGPoint(x: 0, y: -1), control1: CGPoint(x: -0.62, y: -0.39), control2: CGPoint(x: -0.48, y: -1.04))
                    context.addCurve(to: .zero, control1: CGPoint(x: 0.53, y: -1.04), control2: CGPoint(x: 0.4, y: -0.25))
                    context.clip()
                    wash([0xffeadb, 0xffb4cb, 0xe078b6, 0x642578, 0x321539], from: -1, to: -0.16, tilt: -0.3)
                    for _ in 0..<28 {
                        let x = random() - 0.5
                        context.move(to: .zero)
                        context.addQuadCurve(to: CGPoint(x: x, y: -1), control: CGPoint(x: x * 1.2, y: -0.57))
                        context.setStrokeColor(color(0xffedd2, random() * 0.3))
                        context.setLineWidth(0.009)
                        context.strokePath()
                    }
                    context.restoreGState()
                }
                context.rotate(by: 0.31)
            }
            dot(0, 0, 18, 0x3b1444)
            for _ in 0..<170 {
                let a = random() * 2 * .pi
                let r = 15 + random() * 12
                dot(r * cos(a), r * sin(a), 0.5 + random() * 2, random() < 0.6 ? 0xffc27f : 0xffecab)
            }
            context.restoreGState()
        }

        mutating func grain() {
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            for pixel in stride(from: 0, to: 240 * 960, by: 4) {
                let noise = Int((random() + random() - 1) * 23)
                for channel in pixel...pixel + 2 {
                    bytes[channel] = UInt8(clamping: Int(bytes[channel]) + noise)
                }
            }
        }
    }
}
