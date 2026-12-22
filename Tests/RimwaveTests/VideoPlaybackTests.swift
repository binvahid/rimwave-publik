import AppKit
import Testing
@testable import Rimwave

struct VideoPlaybackTests {
    private let square = CGSize(width: 150, height: 150)
    private let wide = CGSize(width: 150, height: 83)

    private func snapshot(_ bundle: String, _ fields: [String: Any] = [:]) throws -> MediaSnapshot {
        var payload = fields
        payload["bundleIdentifier"] = bundle
        if payload["playing"] == nil { payload["playing"] = true }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(MediaSnapshot.self, from: data)
    }

    @Test @MainActor func chromeWebAppsKeepTheirOwnClassificationEvenWithTheSameParent() throws {
        let chrome = "com.google.Chrome"
        let fields: [String: Any] = ["parentApplicationBundleIdentifier": chrome, "artist": "Artist"]
        let youtube = try snapshot("com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml", fields)
        let music = try snapshot("com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod", fields)
        let still = NSImage(size: square)
        let clip = try #require(MediaItem(youtube, image: still))
        let cover = NSImage(size: wide)
        let song = try #require(MediaItem(music, image: cover))
        #expect(clip.bundleID == chrome && song.bundleID == chrome)
        #expect(clip.isVideo && clip.artwork === still)
        #expect(!song.isVideo && song.artwork === cover)
    }

    @Test func pausedYouTubeWithoutAParentOrArtworkStaysHidden() throws {
        let youtube = try snapshot("com.google.Chrome.app.agimnkijcaahngcdmfeangaknmldooml", ["playing": false])
        #expect(youtube.isVideo(artworkSize: nil))
    }

    @Test(arguments: ["com.apple.Safari", "com.google.Chrome"])
    func browsersUseArtworkAndAlbumWhenTheTypeIsMissing(_ browser: String) throws {
        let tab = try snapshot(browser, ["title": "Example", "artist": "Creator"])
        #expect(tab.isVideo(artworkSize: nil))
        #expect(tab.isVideo(artworkSize: wide))
        #expect(tab.isVideo(artworkSize: CGSize(width: 90, height: 160)))
        #expect(!tab.isVideo(artworkSize: square))
        let song = try snapshot(browser, ["album": "Album"])
        #expect(!song.isVideo(artworkSize: nil))
    }

    @Test func browserContentHostDistinguishesYouTubeMusicFromVideos() throws {
        let music = try snapshot("com.apple.Safari", ["contentItemIdentifier": "https://music.youtube.com/watch?v=abc"])
        let video = try snapshot("com.google.Chrome", ["contentItemIdentifier": "https://www.youtube.com/watch?v=abc",
                                                        "artist": "Channel", "album": "Playlist"])
        #expect(!music.isVideo(artworkSize: wide))
        #expect(video.isVideo(artworkSize: square))
    }

    @Test func explicitTypeOverridesPlayerAndArtworkHints() throws {
        for kind in [2, "2", "Video"] as [Any] {
            let clip = try snapshot("org.example.Player", ["mediaType": kind, "album": "Album"])
            #expect(clip.isVideo(artworkSize: square))
        }
        for kind in [1, "1", "Audio"] as [Any] {
            let song = try snapshot("org.videolan.vlc", ["mediaType": kind])
            #expect(!song.isVideo(artworkSize: wide))
        }
    }

    @Test func mixedPlayerCanSwitchBetweenLocalAudioAndVideo() throws {
        let track = try snapshot("org.videolan.vlc", ["title": "Track.FLAC"])
        let clip = try snapshot("org.videolan.vlc", ["title": "Clip.mkv", "album": "Series"])
        let movie = try snapshot("com.colliderli.iina")
        #expect(!track.isVideo(artworkSize: nil))
        #expect(clip.isVideo(artworkSize: nil))
        #expect(movie.isVideo(artworkSize: nil))
    }

    @Test(arguments: ["com.spotify.client", "com.apple.Music"])
    func musicSurvivesUnexpectedOptionalMetadata(_ app: String) throws {
        let song = try snapshot(app, ["contentItemIdentifier": 123, "mediaType": ["unknown": true]])
        #expect(!song.isVideo(artworkSize: wide))
        let clip = try snapshot(app, ["mediaType": 2, "contentItemIdentifier": NSNull()])
        #expect(clip.isVideo(artworkSize: square))
    }
}
