import Testing
@testable import Rimwave

/// These exercise the transaction with synthetic writes only.
struct VolumeAdjustmentTests {
    @Test func adjustsBeforeUnmuting() {
        let down = LevelAdjustment.step(up: false, fine: false)
        let target = down.target(from: 1)
        var writes: [VolumeMonitor.Change] = []
        let result = VolumeMonitor.apply(down, level: 1, muted: true) {
            writes.append($0)
            return true
        }
        #expect(writes == [.level(target), .mute(false)])
        #expect(result?.level == target && result?.muted == false)
    }

    @Test func restoresPreviousLevelIfUnmuteFails() {
        let down = LevelAdjustment.step(up: false, fine: true)
        var writes: [VolumeMonitor.Change] = []
        let result = VolumeMonitor.apply(down, level: 0.5, muted: true) {
            writes.append($0)
            return $0 != .mute(false)
        }
        #expect(result == nil)
        #expect(writes == [.level(down.target(from: 0.5)), .mute(false), .level(0.5)])
    }

    @Test func doesNotUnmuteOnFailedVolumeWrite() {
        let up = LevelAdjustment.step(up: true, fine: false)
        var writes: [VolumeMonitor.Change] = []
        let result = VolumeMonitor.apply(up, level: 0.5, muted: true) {
            writes.append($0)
            return false
        }
        #expect(result == nil)
        #expect(writes == [.level(up.target(from: 0.5))])
    }

    @Test(arguments: [true, false]) func reportsLimitsWithoutWrites(up: Bool) {
        let level: Double = up ? 1 : 0
        let result = VolumeMonitor.apply(.step(up: up, fine: false), level: level, muted: false) { _ in
            Issue.record("An unchanged level should require no write")
            return false
        }
        #expect(result?.level == level && result?.muted == false)
    }

    @Test(arguments: [true, false]) func togglingMutePreservesVolume(muted: Bool) {
        var writes: [VolumeMonitor.Change] = []
        let result = VolumeMonitor.apply(.toggleMute, level: 0.25, muted: muted) {
            writes.append($0)
            return true
        }
        #expect(writes == [.mute(!muted)])
        #expect(result?.muted == !muted && result?.level == 0.25)
    }
}
