import AppKit
import Testing
@testable import Rimwave

struct VitalsTests {
    @Test func cpuUsesIntervalDeltaAndCountsNiceTime() {
        let previous = CPUTicks(user: 90, system: 80, idle: 40, nice: 4)
        let next = CPUTicks(user: 97, system: 82, idle: 80, nice: 5)
        #expect(next.load(since: previous) == 0.2)
        #expect(next.load(since: next) == nil)
        let wrap = CPUTicks(user: UInt32.max, system: 0, idle: 0, nice: 0)
        #expect(CPUTicks(user: 0, system: 0, idle: 1, nice: 0).load(since: wrap) == 0.5)
    }

    @Test func memoryCountsPhysicalCompressionAndExcludesPurgeablePages() throws {
        let page: UInt64 = 16384
        let memory = try #require(MemoryUsage(total: 1000 * page, pageSize: page,
            internalPages: 400, purgeable: 100, wired: 125, compressed: 75))
        #expect(memory.used == 500 * page)
        #expect(memory.fraction == 0.5)
        #expect(MemoryUsage(total: 0, pageSize: page, internalPages: 1, purgeable: 2, wired: 1, compressed: 1) == nil)
        let capped = MemoryUsage(total: page, pageSize: page,
            internalPages: 2, purgeable: 4, wired: 2, compressed: 0)
        #expect(capped?.fraction == 1)
    }

    @Test func unavailableTemperatureIsSeparateFromThermalPressure() {
        var sample = SystemVitals(thermal: .fair)
        #expect(sample.temperatureText == "–")
        #expect(sample.thermalText == "Fair")
        #expect(sample.cpuText == "–")
        sample.temperature = .init(label: "CPU", celsius: 41.6)
        #expect(sample.temperatureText == "42°C")
        #expect(sample.thermalText == "Fair")
    }

    @Test @MainActor func pageSwitchIsReversibleAndDoesNotIssueMediaCommands() throws {
        let view = RimwaveView(notch: .init(centerX: 735, topY: 956, width: 180, height: 32, hasNotch: true))
        view.haptics = false
        let item = try JSONDecoder().decode(MediaSnapshot.self,
            from: Data(#"{"bundleIdentifier":"com.apple.Music","title":"Test","playing":true,"durationMicros":120000000}"#.utf8))
        var sent = [MediaCommand]()
        view.onCommand = { sent.append($0) }
        view.receive(MediaItem(item))
        view.preview()
        let now = CACurrentMediaTime()
        view.advance(now: now + 0.65)
        let motionAllowed = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #expect(view.wantsWaveform == motionAllowed)
        func switchPage() {
            let button = view.layout.pageButton
            let point = CGPoint(x: button.midX, y: button.midY)
            view.press(at: point)
            view.release(at: point) {}
        }
        switchPage()
        view.advance(now: now + 1.25)
        #expect(view.showsVitals && !view.wantsWaveform)
        #expect(view.layout.control(at: view.layout.center(for: .playback)) == .body)
        #expect(view.layout.control(at: CGPoint(x: view.layout.timeline.midX, y: view.layout.timeline.midY)) == .body)
        switchPage()
        view.advance(now: now + 1.90)
        #expect(!view.showsVitals)
        #expect(view.wantsWaveform == motionAllowed)
        #expect(view.layout.control(at: view.layout.center(for: .playback)) == .playback)
        #expect(sent.isEmpty && view.player.playing)
    }

    @Test @MainActor func vitalsWorksWithoutPlaybackAndExpires() throws {
        let view = RimwaveView(notch: .init(centerX: 735, topY: 956, width: 180, height: 32, hasNotch: true))
        let action = try #require(view.accessibilityCustomActions()?.first { $0.name == "Show System Vitals" })
        #expect(action.handler?() == true)
        let now = CACurrentMediaTime()
        view.advance(now: now + 3)
        #expect(view.showsVitals && view.layout.vitalsAmount == 1)
        #expect(view.layout.pageButton.minX > view.bounds.midX + 90)
        #expect(view.layout.pageButton.maxY <= 32)
        view.advance(now: now + 8)
        #expect(!view.showsVitals && view.layout.expansion == 0)
    }

    @Test @MainActor func vitalsReplacesAllMusicLayersWhileOpen() {
        let surface = RimwaveSurface()
        let notch = NotchGeometry(centerX: 0, topY: 0, width: 180, height: 32, hasNotch: true)
        var state = Interaction(), motion = Motion()
        state.setExpanded(true)
        for show in [false, true, false] {
            motion.advance(state, dt: 1.2, showingVitals: show)
            surface.update(layout: Layout(notch, motion: motion), motion: motion, player: PlaybackState(),
                           levels: .init(repeating: 0.5), previous: nil, hover: nil, pressed: nil,
                           scale: 2, redraw: true, advancing: true)
            let visible = surface.root.sublayers?.filter { !$0.isHidden && $0.contents != nil }.count
            #expect(visible == (show ? 1 : 8))
        }
    }

    @Test func deviceAlertsAndHUDShareOneContour() {
        let state = Interaction()
        var motion = Motion()
        let device = EarbudsState(name: "AirPods", symbol: "airpods", charge: nil)
        motion.hud.show(.init(device, connected: true), now: 0)
        motion.advance(state, dt: 1.1, now: 1.1)
        let notch = NotchGeometry(centerX: 0, topY: 0, width: 180, height: 32, hasNotch: true)
        let layout = Layout(notch, motion: motion)
        #expect(layout.body.width == 432 && layout.hudAmount == 1)
        #expect(motion.hud.percentage == "Connected")
        let update = EarbudsState(name: device.name, symbol: device.symbol, charge: "87%")
        let applied = motion.hud.refreshEarbuds(update)
        #expect(applied)
        #expect(motion.hud.percentage == "87%")
        motion.hud.show(.sound, level: 0.77, now: 1.2)
        let ignored = motion.hud.refreshEarbuds(update)
        #expect(!ignored)
        #expect(motion.hud.notice == nil && motion.hud.percentage == "77%")
        #expect(motion.hud.presence.settled(at: 1))
        motion.advance(state, dt: 2, now: 3.2)
        #expect(!motion.hud.visible)
    }
}
