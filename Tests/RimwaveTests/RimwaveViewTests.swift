import AppKit
import Testing
@testable import Rimwave

@MainActor
struct RimwaveViewTests {
    let notch = NotchGeometry(centerX: 756, topY: 982, width: 180, height: 34, hasNotch: true)

    private func item(video: Bool, playing: Bool = true) throws -> MediaItem {
        let json = """
        {"bundleIdentifier":"com.google.Chrome","playing":\(playing),"title":"Same title",
         "durationMicros":180000000,"elapsedTimeMicros":30000000,"mediaType":\(video ? 2 : 1)}
        """
        return try #require(MediaItem(JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8))))
    }

    @Test func videoCancelsMusicSeekAndStaysHiddenUntilRequested() throws {
        let view = RimwaveView(notch: notch)
        view.waveformMode = .live
        view.haptics = false
        var commands = [MediaCommand]()
        view.onCommand = { commands.append($0) }
        let song = try item(video: false)
        view.receive(song)
        view.preview()
        let now = CACurrentMediaTime()
        view.advance(now: now + 1.1)
        #expect(view.layout.expansion == 1)
        let bar = view.layout.timeline
        let point = CGPoint(x: bar.midX, y: bar.midY)
        view.press(at: point)
        #expect(view.player.elapsed == 90)
        view.receive(try item(video: true))
        view.release(at: point) {}
        view.advance(now: now + 2.2)
        #expect(commands.isEmpty && !view.wantsAudio && !view.wantsWaveform)
        #expect(view.player.live?.isVideo == true && view.player.playing)
        #expect(view.layout.expansion == 0 && view.layout.body.width == notch.width)
        view.receive(try item(video: true, playing: false))
        view.advance(now: now + 3.4)
        #expect(!view.player.playing && view.layout.expansion == 0)
        view.receive(song)
        view.advance(now: now + 4.6)
        #expect(view.player.live?.isVideo == false && view.player.playing)
        #expect(view.layout.body.width > notch.width)
    }

    @Test func clickDuringVideoOpensVitalsWithPlayerOnePageAway() throws {
        let view = RimwaveView(notch: notch)
        view.haptics = false
        view.waveformMode = .live
        var commands = [MediaCommand]()
        view.onCommand = { commands.append($0) }
        func click(_ point: CGPoint) {
            view.press(at: point)
            view.release(at: point) {}
        }
        func switchPage() {
            let button = view.layout.pageButton
            click(CGPoint(x: button.midX, y: button.midY))
        }
        let now = CACurrentMediaTime()
        view.receive(try item(video: true))
        view.advance(now: now + 1.1)
        let middle = CGPoint(x: view.bounds.midX, y: 15)
        click(middle)
        view.advance(now: now + 2.2)
        #expect(view.showsVitals && view.layout.vitalsAmount == 1)
        #expect(!view.wantsAudio && !view.wantsWaveform)
        switchPage()
        view.advance(now: now + 3.3)
        #expect(!view.showsVitals && view.layout.expansion == 1)
        click(view.layout.center(for: .playback))
        #expect(commands == [.send(2)])
        view.receive(try item(video: true, playing: false))
        #expect(!view.player.playing && !view.showsVitals)
        switchPage()
        view.advance(now: now + 4.4)
        #expect(view.showsVitals)
        click(middle)
        view.advance(now: now + 5.5)
        #expect(!view.showsVitals && view.layout.expansion == 0)
        #expect(commands.count == 1)
    }

    @Test func explicitVideoPreviewsRespectRequestedPage() throws {
        let view = RimwaveView(notch: notch)
        view.openVitalsFirst = true
        view.receive(try item(video: true))
        view.preview()
        let now = CACurrentMediaTime()
        view.advance(now: now + 1.1)
        #expect(!view.showsVitals && view.layout.expansion == 1)
        view.preview(vitals: true)
        view.advance(now: now + 2.2)
        #expect(view.showsVitals && view.layout.vitalsAmount == 1)
        view.advance(now: now + 10)
        #expect(!view.showsVitals && view.layout.expansion == 0)
    }

    // Keep the real cursor out of offscreen panel tests.
    private final class PointerPanel: NSPanel {
        var pointer = CGPoint(x: -100, y: -100)
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    }

    @Test func hoveringDuringVideoShowsVitalsAndLeavingClearsThePanel() throws {
        _ = NSApplication.shared
        let view = RimwaveView(notch: notch)
        view.haptics = false
        let panel = PointerPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { view.stop(); panel.close() }
        panel.contentView = view
        view.receive(try item(video: true))
        let now = CACurrentMediaTime()
        view.advance(now: now + 1.1)
        panel.pointer = view.convert(CGPoint(x: view.bounds.midX, y: 15), to: nil)
        view.updatePointer()
        view.advance(now: now + 2.2)
        #expect(view.showsVitals && view.layout.expansion == 1)
        #expect(view.layer?.sublayers?.contains { $0.contents != nil } == true)
        panel.pointer = CGPoint(x: -100, y: -100)
        view.updatePointer()
        view.advance(now: now + 3.3)
        #expect(!view.showsVitals && view.layout.expansion == 0)
        #expect(view.layer?.sublayers?.allSatisfy { $0.contents == nil } == true)
    }

    @Test(arguments: [false, true], [HUD.Kind.sound, .display])
    func videoLeavesNoLayersAndAllowsTemporaryHUDs(_ attached: Bool, _ kind: HUD.Kind) throws {
        _ = NSApplication.shared
        let geometry = NotchGeometry(centerX: 720, topY: 900, width: 176, height: 32, hasNotch: attached)
        let view = RimwaveView(notch: geometry)
        let panel = PointerPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = view
        func blank() -> Bool {
            view.layer?.shadowOpacity == 0 &&
                view.layer?.sublayers?.allSatisfy { $0.contents == nil && $0.backgroundColor == nil } == true
        }
        let now = CACurrentMediaTime()
        view.receive(try item(video: false))
        view.advance(now: now + 0.5)
        #expect(!blank())
        view.receive(try item(video: true))
        view.advance(now: now + 1.1)
        #expect(blank() && !view.wantsWaveform)
        view.showHUD(kind, level: 0.5)
        view.advance(now: now + 1.4)
        #expect(!blank() && view.layout.hudAmount > 0.9)
        view.advance(now: now + 3)
        #expect(blank() && !view.wantsWaveform)
        view.receive(try item(video: false))
        view.advance(now: now + 5)
        #expect(!blank())
    }

    @Test func compactTrackingResumesBeforeEntryAndDuringSilence() {
        let panel = CGRect(x: -1200, y: 450, width: 484, height: 242)
        var pointer = PointerProximity(panel: panel)
        func moved(_ point: CGPoint, sleeping: Bool) -> Bool {
            pointer.update(at: point, sleeping: sleeping)
        }
        let edge = CGPoint(x: panel.midX, y: panel.minY - 90)
        let near = CGPoint(x: panel.midX, y: panel.minY - 50)
        #expect(pointer.tracking)
        #expect(moved(.zero, sleeping: false))
        #expect(!pointer.tracking)
        #expect(!moved(edge, sleeping: false))
        #expect(moved(near, sleeping: false))
        #expect(pointer.tracking)
        #expect(!moved(edge, sleeping: false))
        #expect(moved(.zero, sleeping: false))
        #expect(moved(.zero, sleeping: true))
        #expect(pointer.tracking)
        #expect(!moved(near, sleeping: false))
    }

    @Test func pointerActionsOnUnattachedView() {
        let view = RimwaveView(notch: notch, live: false)
        view.haptics = false
        let now = CACurrentMediaTime()
        view.advance(now: now + 1.2)
        var menuRequests = 0
        func click(_ point: CGPoint) {
            view.press(at: point)
            view.release(at: point) { menuRequests += 1 }
        }
        click(CGPoint(x: view.bounds.midX - 106, y: 17))
        view.advance(now: now + 2.4)
        let center = CGPoint(x: view.bounds.midX, y: 133)
        click(center)
        #expect(!view.player.playing)
        click(CGPoint(x: center.x + 57, y: 133))
        #expect(view.player.index == 1)
        click(CGPoint(x: center.x - 114, y: 133))
        #expect(view.player.starred)
        click(CGPoint(x: center.x + 114, y: 133))
        #expect(menuRequests == 1)
        let bar = view.layout.timeline
        view.press(at: CGPoint(x: bar.midX, y: bar.midY))
        view.drag(to: CGPoint(x: bar.minX + bar.width / 4, y: bar.midY))
        #expect(abs(view.player.progress - 0.25) < 0.001)
        view.release(at: CGPoint(x: center.x + 200, y: 93)) { menuRequests += 1 }
        #expect(view.player.progress == 1)
        click(CGPoint(x: center.x - 57, y: 133))
        #expect(view.player.index == 0)
        #expect(!view.player.starred)
        view.press(at: center)
        view.release(at: .zero) { menuRequests += 1 }
        #expect(!view.player.playing)
        #expect(menuRequests == 1)
    }

    @Test func accessibilityControlsUseTheSamePlayer() throws {
        let view = RimwaveView(notch: notch, live: false)
        let actions = try #require(view.accessibilityCustomActions())
        let next = try #require(actions.first { $0.name == "Next track" })
        #expect(next.handler?() == true)
        #expect(view.player.index == 1)
        let pause = try #require(actions.first { $0.name == "Pause preview" })
        #expect(pause.handler?() == true)
        #expect(!view.player.playing)
        #expect(view.accessibilityValue() as? String == "Night Swim by Luna Bay, paused")
    }
}
