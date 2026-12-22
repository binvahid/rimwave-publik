import AppKit
import Testing
@testable import Rimwave

struct ArtworkLifetimeTests {
    @Test func keysIncludeBytesBeyondTheFileHeader() throws {
        var snapshot = try JSONDecoder().decode(MediaSnapshot.self, from: Data("{}".utf8))
        #expect(snapshot.artworkKey == nil)
        var bytes = Data(repeating: 7, count: 2048)
        snapshot.artworkData = bytes
        let key = try #require(snapshot.artworkKey)
        bytes[bytes.count - 1] = 8
        snapshot.artworkData = bytes
        #expect(snapshot.artworkKey != key)
        bytes[bytes.count - 1] = 7
        snapshot.artworkData = bytes
        #expect(snapshot.artworkKey == key)
    }

    @Test @MainActor func crossfadeReleasesOnlyThePreviousItem() throws {
        func item(_ title: String) throws -> MediaItem? {
            let json = #"{"bundleIdentifier":"com.apple.Music","playing":true,"title":"\#(title)"}"#
            return MediaItem(try JSONDecoder().decode(MediaSnapshot.self, from: Data(json.utf8)))
        }
        var player = PlaybackState(isLive: true)
        player.receive(try item("First"), scrubbing: false)
        player.receive(try item("Next"), scrubbing: false)
        #expect(player.previousLive?.title == "First")
        player.finishTrackChange()
        #expect(player.previousLive == nil)
        #expect(player.live?.title == "Next")
    }
}
