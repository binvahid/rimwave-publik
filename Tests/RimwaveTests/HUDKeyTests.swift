import AppKit
import Testing
@testable import Rimwave

/// Decode the system-defined payload in memory. No keyboard events are posted.
struct HUDKeyTests {
    private final class Fixture {
        var router = HUDKeyRouter()
        var accepts = true
        var actions: [(HUD.Kind, LevelAdjustment)] = []

        func key(_ code: Int, _ state: Int = 0x0a00,
                          flags: NSEvent.ModifierFlags = [], subtype: Int = 8) -> Bool {
            router.handle(subtype: subtype, data: code << 16 | state, modifiers: flags) {
                actions.append(($0, $1))
                return accepts
            }
        }
    }

    @Test func mapsOnlyVolumeMuteAndDisplayBrightness() {
        let f = Fixture()
        for key in [0, 1, 2, 3, 7] {
            #expect(f.key(key))
            #expect(f.key(key, 0x0b00))
        }
        #expect(f.actions.map { $0.0 } == [.sound, .sound, .display, .display, .sound])
        #expect(f.actions.map { $0.1 } == [
            .step(up: true, fine: false), .step(up: false, fine: false),
            .step(up: true, fine: false), .step(up: false, fine: false), .toggleMute
        ])
        for key in [4, 6, 10, 16, 17, 18, 21, 22, 99] { #expect(!f.key(key)) }
        #expect(!f.key(0, subtype: 7))
        #expect(!f.key(0, 0x0900))
        #expect(f.actions.count == 5)
    }

    @Test func shortcutsPassThroughAndFineAdjustmentsWork() {
        let f = Fixture()
        for flags: NSEvent.ModifierFlags in [.option, .control, .command, .shift, [.command, .shift]] {
            #expect(!f.key(0, flags: flags))
            #expect(!f.key(3, flags: flags))
        }
        #expect(f.actions.isEmpty)
        #expect(f.key(0, flags: [.option, .shift, .function]))
        #expect(f.key(3, flags: [.option, .shift, .capsLock]))
        #expect(f.actions[0].1.target(from: 0.5) == 0.515625)
        #expect(f.actions[1].1.target(from: 0.5) == 0.484375)
        #expect(f.key(0, 0x0b00)) // modifiers released before the media key
        #expect(f.key(3, 0x0b00))
    }

    @Test func repeatStepsButMuteTogglesOnceAndReleasesArePaired() {
        let f = Fixture()
        #expect(!f.key(0, 0x0a01))
        #expect(f.key(0))
        #expect(f.key(0, 0x0a01))
        #expect(f.key(0, 0x0a01))
        #expect(f.key(7))
        #expect(f.key(7, 0x0a01))
        #expect(f.key(7, 0x0b00))
        #expect(f.key(0, 0x0b00))
        #expect(!f.key(0, 0x0b00))
        #expect(f.actions.count == 4)
        #expect(f.actions.filter { $0.1 == .toggleMute }.count == 1)
    }

    @Test func failedAdjustmentsAndTheirReleasesStayWithMacOS() {
        let f = Fixture()
        f.accepts = false
        #expect(!f.key(0))
        #expect(!f.key(0, 0x0b00))
        #expect(!f.key(2))
        f.accepts = true
        #expect(!f.key(2, 0x0a01))
        #expect(!f.key(2, 0x0b00))
        #expect(f.key(2))
        f.accepts = false
        #expect(!f.key(2, 0x0a01))
        #expect(!f.key(2, 0x0b00))
    }

    @Test func stepsRespectLimitsAndMutePreservesTheLevel() {
        let up = LevelAdjustment.step(up: true, fine: false)
        let down = LevelAdjustment.step(up: false, fine: false)
        #expect(up.target(from: 0.5) == 0.5625)
        #expect(down.target(from: 0.5) == 0.4375)
        #expect(up.target(from: 0.99) == 1)
        #expect(down.target(from: 0.012) == 0)
        #expect(LevelAdjustment.toggleMute.target(from: 0.33) == 0.33)
    }

    @Test @MainActor func disabledMonitorsPassThroughWithoutWriting() {
        let volume = VolumeMonitor(), brightness = BrightnessMonitor()
        let up = LevelAdjustment.step(up: true, fine: false)
        #expect(!volume.adjust(up))
        #expect(!volume.adjust(.toggleMute))
        #expect(brightness.adjust(up) == nil)
        #expect(brightness.adjust(.toggleMute) == nil)
    }

    @Test @MainActor func backgroundBrightnessAndPreviewsNeverAdjustTheDisplay() {
        var reads = 0, writes = 0
        var automaticLevel = 0.25
        let monitor = BrightnessMonitor(read: {
            reads += 1
            return (1, automaticLevel)
        }, apply: { _, _ in writes += 1; return true })
        monitor.start()
        for level in [0.3, 0.31, 0.8, 0.75] {
            automaticLevel = level
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        #expect(reads == 0)
        #expect(monitor.current == 0.75)
        #expect(reads == 1 && writes == 0)
        #expect(monitor.adjust(.step(up: false, fine: false)) == 0.6875)
        #expect(writes == 1)
        monitor.stop()
        #expect(monitor.current == nil)
    }

    @Test @MainActor func rapidStepsUseAcceptedTargetsThenResumeFromTheActualLevel() {
        var display: CGDirectDisplayID = 1
        var measured = 0.5
        var accepted = true
        let monitor = BrightnessMonitor(read: { (display, measured) }, apply: { _, _ in accepted })
        monitor.start()
        let up = LevelAdjustment.step(up: true, fine: false)
        #expect(monitor.adjust(up, now: 0) == 0.5625)
        #expect(monitor.adjust(up, now: 0.05) == 0.625)
        measured = 0.25
        #expect(monitor.adjust(up, now: 1) == 0.3125)
        display = 2
        #expect(monitor.adjust(up, now: 1.05) == 0.3125)
        accepted = false
        #expect(monitor.adjust(up, now: 1.1) == nil)
        accepted = true
        #expect(monitor.adjust(up, now: 1.15) == 0.3125)
        monitor.stop()
        monitor.start()
        #expect(monitor.adjust(up, now: 1.2) == 0.3125)
    }

    @Test @MainActor func unavailableDisplayPassesTheKeyBackToMacOS() {
        let monitor = BrightnessMonitor(read: { nil }, apply: { _, _ in
            Issue.record("Unexpected write to an unavailable screen")
            return true
        })
        monitor.start()
        #expect(monitor.current == nil)
        #expect(monitor.adjust(.step(up: true, fine: false)) == nil)
    }
}
