import AppKit
import Testing
@testable import Rimwave

struct NowPlayingTests {
    private func snapshot(_ json: String) throws -> MediaSnapshot {
        try JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8))
    }

    @Test func fragmentedStreamResynchronizesAfterBadData() {
        var reader = EventReader()
        reader.limit = 192
        let item = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.spotify.client","playing":true,"title":"Música 🎵"}}"#
        let idle = #"{"type":"data","diff":false,"payload":{}}"#
        var records: [MediaSnapshot] = []
        let data = Data((String(repeating: "x", count: 250) + "\nbroken\n" + item + "\n" + idle + "\n").utf8)
        for i in stride(from: 0, to: data.count, by: 3) {
            reader.read(data[i..<min(i+3, data.count)]) { records.append($0) }
        }
        #expect(records.count == 2)
        #expect(records.first?.title == "Música 🎵")
        #expect(records.last?.bundleIdentifier == nil)
    }

    @Test @MainActor func musicClockAndCommands() throws {
        let snapshot = try snapshot("""
        {"bundleIdentifier":"com.apple.Music","playing":true,"title":"Sunrise","artist":"Coast",
        "durationMicros":180000000,"elapsedTimeMicros":45000000,"timestampEpochMicros":100000000,
        "playbackRate":1.5,"supportedCommands":[{"id":1},{"id":4,"enabled":false},{"id":5},{"id":24}]}
        """)
        let item = try #require(MediaItem(snapshot, epoch: 102, now: 5))
        #expect(item.sourceName == "Apple Music")
        #expect(item.position(at: 7) == 51)
        #expect(item.position(at: 250) == 180)
        #expect(item.command(for: .playback) == .send(1))
        #expect(item.command(for: .next) == nil)
        #expect(item.command(for: .previous) == .send(5))
        #expect(item.command(for: .timeline, position: 12.345)?.arguments == ["seek","12345000"])
        #expect(item.command(for: .timeline, position: 500) == .seek(180))
    }

    @Test @MainActor func pausedChromeAndUnknownLengthStream() throws {
        let data = try snapshot("""
        {"bundleIdentifier":"com.google.Chrome.app.example","parentApplicationBundleIdentifier":"com.google.Chrome",
         "playing":false,"elapsedTimeMicros":55250000,"timestampEpochMicros":1000000,"playbackRate":0,
         "supportedCommands":[{"id":0,"enabled":true},{"id":24}]}
        """)
        let item = try #require(MediaItem(data, epoch: 500, now: 1))
        #expect(item.title == "Google Chrome")
        #expect(item.position(at: 90) == 55.25)
        #expect(item.command(for: .playback) == .send(0))
        #expect(item.command(for: .timeline) == nil)
        #expect(item.command(for: .previous) == nil)
    }

    @Test @MainActor func liveControlsStayInSyncWithSpotify() throws {
        let view = RimwaveView(notch: .init(centerX: 756, topY: 982, width: 180, height: 34, hasNotch: true))
        view.haptics = false
        var commands: [MediaCommand] = []
        view.onCommand = { commands.append($0) }
        #expect(view.player.isLive && view.player.live == nil)
        #expect(view.accessibilityCustomActions()?.map(\.name) == ["Show System Vitals"])
        let spotify = try snapshot("""
        {"bundleIdentifier":"com.spotify.client","playing":true,"title":"Test","artist":"Artist",
         "durationMicros":200000000,"elapsedTimeMicros":40000000,
         "supportedCommands":[{"id":2},{"id":4},{"id":5},{"id":24}]}
        """)
        let now = CACurrentMediaTime()
        view.receive(MediaItem(spotify))
        view.preview()
        view.advance(now: now + 1.2)
        let x = view.bounds.midX
        func click(_ dx: CGFloat) {
            let point = CGPoint(x: x + dx, y: 133)
            view.press(at: point)
            view.release(at: point) {}
        }
        click(0); click(57); click(-57)
        #expect(commands == [.send(2), .send(4), .send(5)])
        #expect(view.player.playing && view.player.track.title == "Test")
        let bar = view.layout.timeline
        let quarter = CGPoint(x: bar.minX + bar.width / 4, y: bar.midY)
        view.press(at: CGPoint(x: bar.midX, y: bar.midY))
        view.drag(to: quarter)
        view.receive(MediaItem(spotify))
        #expect(view.player.elapsed == 50)
        #expect(commands.count == 3)
        view.release(at: quarter) {}
        #expect(commands.last == .seek(50))
        view.press(at: CGPoint(x: x, y: 93))
        view.receive(nil)
        view.release(at: CGPoint(x: x, y: 93)) {}
        #expect(commands.count == 4)
        #expect(view.player.live == nil && !view.player.playing)
        #expect(view.accessibilityValue() as? String == "Nothing Playing")
    }
}
