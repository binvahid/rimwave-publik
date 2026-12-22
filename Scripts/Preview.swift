import AppKit
import ImageIO

/// Replays an interaction through the app's actual physics and drawing code.
/// Run from the project root after compiling with the rendering sources.
@main @MainActor
struct Preview {
    static let timelineOnly = CommandLine.arguments.contains("--timeline")
    static let earbuds = CommandLine.arguments.contains("--earbuds")
    static let size = timelineOnly ? CGSize(width: 420, height: 206) : CGSize(width: 530, height: 220)
    static let notch = NotchGeometry(centerX: size.width / 2, topY: size.height,
                                     width: 180, height: 34, hasNotch: true)
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let renderer = Renderer()
    static let analyzer = Spectrum(sampleRate: 48_000)

    /// Feed a short offline instrumental pattern through the same filters used
    /// by the tap. No players or system audio permissions are needed to render.
    static func bars(frame: Int) -> SIMD8<Float> {
        let samples: [Float] = (0..<1440).map { offset in
            let t = Double(frame * 1440 + offset) / 48_000
            let beat = t.truncatingRemainder(dividingBy: 0.50)
            let eighth = beat.truncatingRemainder(dividingBy: 0.25)
            let kick = 0.75 * exp(-15 * beat) * sin(2 * .pi * 75 * t)
            let note = [220.0, 330.0, 660.0, 880.0][Int(t * 4) % 4]
            let keys = 0.32 * exp(-10 * eighth) * sin(2 * .pi * note * eighth)
            let top = 0.16 * exp(-30 * eighth) * sin(2 * .pi * (beat < 0.25 ? 2400 : 7400) * t)
            return Float(kick + keys + top)
        }
        analyzer.ingest(left: samples, right: nil, stride: 1, frames: samples.count)
        return analyzer.levels
    }

    static func wallpaper(in ctx: CGContext) {
        let colors = [CGColor(srgbRed: 0.67, green: 0.71, blue: 0.94, alpha: 1),
                      CGColor(srgbRed: 0.85, green: 0.77, blue: 0.92, alpha: 1),
                      CGColor(srgbRed: 1, green: 0.82, blue: 0.76, alpha: 1)]
        let wash = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(wash, start: .zero, end: CGPoint(x: 516, y: 196),
                               options: [.drawsAfterEndLocation])
        ctx.move(to: CGPoint(x: 0, y: 77))
        ctx.addCurve(to: CGPoint(x: 530, y: 89), control1: CGPoint(x: 216, y: 356),
                     control2: CGPoint(x: 300, y: 205))
        ctx.addLine(to: CGPoint(x: 530, y: 220))
        ctx.addLine(to: CGPoint(x: 0, y: 220))
        ctx.setFillColor(CGColor(srgbRed: 0.5, green: 0.35, blue: 0.92, alpha: 0.15))
        ctx.fillPath()
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.21))
        ctx.fill(CGRect(x: 0, y: 0, width: 530, height: notch.height))
    }

    static func render(_ draw: () -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2),
                            bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height * 2)
        ctx.scaleBy(x: 2, y: -2)
        ctx.saveGState()
        ctx.translateBy(x: (size.width - 530) / 2, y: 0)
        wallpaper(in: ctx)
        ctx.restoreGState()
        ctx.translateBy(x: notch.centerX - Layout.panelSize(for: notch).width / 2, y: 0)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    static func main() {
        let url = URL(fileURLWithPath: earbuds ? "Earbuds.gif" : timelineOnly ? "Timeline.gif" : "Preview.gif")
        let count = earbuds ? 222 : timelineOnly ? 217 : 290, dt = 0.03
        let gif = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, count, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary:
                                                [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let timing = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: dt]] as CFDictionary
        var motion = Motion(), player = PlaybackState(), state = Interaction()
        var previous: Int?
        if timelineOnly {
            player.skip(1)
            state.setExpanded(true)
        }
        player.seek(0.75)
        let stills = earbuds ? [24: "buds-compact", 59: "buds-inline", 90: "buds-worn", 146: "buds-off"] :
            timelineOnly ? [68: "timeline", 151: "paused"] :
            [30: "compact", 68: "expanded", 181: "volume", 224: "brightness", 263: "return"]
        var pair = EarbudsState(name: "Galaxy Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: "87%")
        for i in 0..<count {
            autoreleasepool {
                let now = Double(i) * dt
                let target: Control = timelineOnly ? .playback : .next
                let hovering: Bool, pressing: Bool
                if earbuds {
                    hovering = false
                    pressing = false
                    if i == 10 { motion.hud.show(.init(pair, connected: true), now: now) }
                    if i == 19 {
                        pair.status = GalaxyBudsStatus(left: 87, right: 91, caseLevel: 64, rightCharging: true,
                                                       leftInEar: true, rightInEar: false)
                        _ = motion.hud.refreshEarbuds(pair)
                    }
                    if i == 71 {
                        pair.status = GalaxyBudsStatus(left: 87, right: 91, leftInEar: true, rightInEar: true)
                        _ = motion.hud.refreshEarbuds(pair)
                    }
                    state.setExpanded((42..<82).contains(i))
                    if i == 130 { motion.hud.show(.init(pair, connected: false), now: now) }
                } else if timelineOnly {
                    hovering = (125..<138).contains(i) || (158..<171).contains(i)
                    pressing = (130..<133).contains(i) || (163..<166).contains(i)
                    player.playing = !(133..<166).contains(i)
                } else {
                    hovering = (90..<105).contains(i)
                    pressing = (96..<99).contains(i)
                    state.showActivity = (7..<272).contains(i)
                    state.pointer(inside: (35..<123).contains(i), now: now)
                    state.advance(now: now)
                    if i == 99 {
                        previous = player.index
                        player.skip(1)
                        motion.changeTrack()
                    }
                    if i == 150 { motion.hud.show(.sound, level: 0.38, now: now) }
                    if i == 163 { motion.hud.show(.sound, level: 0.56, now: now) }
                    if i == 170 { motion.hud.show(.sound, level: 0.75, now: now) }
                    if i == 200 { motion.hud.show(.display, level: 0.88, now: now) }
                    if i == 207 { motion.hud.show(.display, level: 0.44, now: now) }
                }
                player.advance(dt: dt)
                let levels = bars(frame: i)
                // Start the focused clip after the expansion springs have settled.
                let motionStep = timelineOnly && i == 0 ? 1.25 : dt
                motion.advance(state, dt: motionStep, pressing: pressing, playing: player.playing,
                               now: now, levels: levels)
                let frame = render {
                    renderer.draw(layout: Layout(notch, motion: motion), motion: motion, player: player,
                                  levels: levels, previous: previous, hover: hovering ? target : nil,
                                  pressed: pressing ? target : nil)
                }
                CGImageDestinationAddImage(gif, frame, timing)
                if let name = stills[i] {
                    let path = URL(fileURLWithPath: ".build/" + name + ".png")
                    let png = CGImageDestinationCreateWithURL(path as CFURL, "public.png" as CFString, 1, nil)!
                    CGImageDestinationAddImage(png, frame, nil)
                    precondition(CGImageDestinationFinalize(png))
                }
            }
        }
        precondition(CGImageDestinationFinalize(gif))
    }
}
