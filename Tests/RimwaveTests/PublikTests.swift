import Foundation
import Testing
@testable import Rimwave

@Suite(.serialized)
struct PublikTests {
    private final class Stub: URLProtocol, @unchecked Sendable {
        private static let lock = NSLock()
        private static var replies: [(Int, String)] = []
        private static var calls: [URLRequest] = []
        static func respond(_ items: [(Int, String)]) {
            lock.withLock { replies = items; calls = [] }
        }
        static var requests: [URLRequest] { lock.withLock { calls } }
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let reply: (Int, String)? = Self.lock.withLock {
                Self.calls.append(request)
                return Self.replies.isEmpty ? nil : Self.replies.removeFirst()
            }
            guard let (code, text) = reply else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let http = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private func client(registered: Bool = true, heartbeat: Duration = .seconds(1800),
                        wait: (@Sendable () async throws -> Void)? = nil) -> Publik {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        return Publik(session: URLSession(configuration: config), root: root,
                      token: registered ? "pat_fixture" : nil,
                      waitForHeartbeat: wait ?? { try await Task.sleep(for: heartbeat) })
    }
    private let install = (201, #"{"key":"pk_fixture","install_id":"fixture"}"#)
    private let signedIn = (200, #"{"claim_state":"claimed"}"#)

    @Test func directTakesPrecedence() {
        #expect(NotchOwner.blocker(in: ["app.rimwave.publik"]) == nil)
        #expect(NotchOwner.blocker(in: ["local.island.Notch", "app.rimwave.publik"]) == "Rimwave Direct")
        #expect(NotchOwner.blocker(in: ["com.henrikruscon.Alcove"]) == "Alcove")
        #expect(!Publik.usesAI)
    }

    @Test func missingConfigurationNeverContactsPublik() async {
        Stub.respond([])
        await #expect(throws: Publik.Problem.unregistered) { try await client(registered: false).check() }
        #expect(Stub.requests.isEmpty)
    }

    @Test func claimIsCheckedAgainBeforeStarting() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let claim = URL(string: "https://publikhq.com/embed/claim/sample")!
        let waiting = (200, #"{"claim_state":"unclaimed","embed_url":"https://publikhq.com/embed/claim/sample"}"#)
        Stub.respond([install, waiting, waiting, signedIn])
        let api = client()
        #expect(try await api.check() == .signIn(claim))
        #expect(try await api.check() == .signIn(claim))
        let file = root.appendingPathComponent("apps/\(Publik.appSlug).json")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(!String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("embed"))
        try Data(#"{"usage":false}"#.utf8).write(to: root.appendingPathComponent("consent.json"))
        #expect(try await api.check() == .signedIn)
        try await Task.sleep(for: .milliseconds(50))
        #expect(Stub.requests.map { $0.url?.path } == ["/api/v1/installs", "/api/v1/wallet", "/api/v1/wallet", "/api/v1/wallet"])
        #expect(Stub.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(Stub.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer pk_fixture")
    }

    @Test func rejectsUnexpectedSignInOriginAndOfflineSession() async {
        defer { try? FileManager.default.removeItem(at: root) }
        Stub.respond([install, (200, #"{"claim_state":"pending","embed_url":"https://other.example/embed/claim/test"}"#)])
        let api = client()
        await #expect(throws: Publik.Problem.unavailable) { try await api.check() }
        await #expect(throws: URLError.self) { try await api.check() }
        #expect(!Publik.trustedPage(URL(string: "https://publikhq.com.example/embed/done")!, prefix: "/embed/done"))
        #expect(!Publik.trustedPage(URL(string: "http://publikhq.com/embed/done")!, prefix: "/embed/done"))
    }

    @Test func revokedCredentialRefreshesAndSelfTestDoesNotSendUsage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        Stub.respond([install, (401, "{}"), install, signedIn])
        #expect(try await client().check(selfTest: true) == .signedIn)
        #expect(Stub.requests.map { $0.httpMethod } == ["POST", "GET", "POST", "GET"])
    }

    @Test func respectsUsageChoices() {
        #expect(Publik.allowsUsage(environment: [:], consent: nil))
        #expect(!Publik.allowsUsage(environment: ["DO_NOT_TRACK":"1"], consent: nil))
        #expect(!Publik.allowsUsage(environment: ["PUBLIK_TELEMETRY":"off"], consent: nil))
        #expect(!Publik.allowsUsage(environment: [:], consent: Data(#"{"usage":false}"#.utf8)))
    }

    @Test func launchIsCountedOnlyOnceAfterSuccessfulLogin() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let api = client()
        Stub.respond([install, signedIn, (200, "{}"), signedIn])
        #expect(try await api.check(sharing: true) == .signedIn)
        let allows = Publik.allowsUsage(environment: ProcessInfo.processInfo.environment, consent: nil)
        guard allows else {
            try await Task.sleep(for: .milliseconds(50))
            #expect(Stub.requests.count == 2)
            return
        }
        for _ in 0..<100 where Stub.requests.count < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        let event = try #require(Stub.requests.last)
        #expect(event.url?.path == "/api/v1/telemetry")
        #expect(event.httpMethod == "POST")
        #expect(event.value(forHTTPHeaderField: "Authorization") == "Bearer pk_fixture")
        #expect(try await api.check(sharing: true) == .signedIn)
        try await Task.sleep(for: .milliseconds(50))
        #expect(Stub.requests.filter { $0.url?.path == "/api/v1/telemetry" }.count == 1)
    }

    @Test @MainActor func upgradeWaitsBeforeContactAndDeclineStillSignsIn() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        Stub.respond([install, signedIn, signedIn])
        let api = client()
        // Simulate a 0.12.8 installation with a saved key but no local privacy choice.
        #expect(try await api.check(selfTest: true) == .signedIn)
        let prefs = PrivacyPreferences(client: api, defaults: defaults)
        #expect(!prefs.sharing && prefs.choice == nil)
        let window = PublikWindow(privacy: prefs)
        await window.authorize { welcome in
            #expect(welcome.page == .welcome)
            #expect(Stub.requests.count == 2)
            welcome.proceed(share: false)
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(Stub.requests.map { $0.url?.path } == ["/api/v1/installs", "/api/v1/wallet", "/api/v1/wallet"])
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("telemetry.json").path))
        let reopened = PrivacyPreferences(client: api, defaults: defaults)
        #expect(reopened.choice == false && !reopened.sharing)
    }

    @Test func noUsageBeforeClaimOrDuringSelfTest() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        Stub.respond([install, signedIn, (200, #"{"claim_state":"unclaimed","embed_url":"https://publikhq.com/embed/claim/test"}"#)])
        let api = client(heartbeat: .milliseconds(15))
        #expect(try await api.check(selfTest: true, sharing: true) == .signedIn)
        _ = try await api.check(sharing: true)
        await api.setSharing(true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(Stub.requests.count == 3)
        #expect(api.existingUsageID() == nil)
    }

    @Test @MainActor func withdrawalStopsTheTimerAndForgettingKeepsSharedFiles() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        Stub.respond([install, signedIn, (200, "{}"), (200, "{}")])
        // Drive the timer explicitly so no request is in flight when we withdraw.
        let ticks = AsyncStream<Void>.makeStream()
        let waiting = AsyncStream<Void>.makeStream()
        defer { ticks.continuation.finish(); waiting.continuation.finish() }
        var ready = waiting.stream.makeAsyncIterator()
        let api = client {
            var next = ticks.stream.makeAsyncIterator()
            waiting.continuation.yield(())
            guard await next.next() != nil else { throw CancellationError() }
        }
        let prefs = PrivacyPreferences(client: api, defaults: defaults)
        let folder = root.appendingPathComponent("apps")
        #expect(try await api.check() == .signedIn)
        let other = folder.appendingPathComponent("another.json")
        try Data("other".utf8).write(to: other)
        let consent = root.appendingPathComponent("consent.json")
        try Data(#"{"usage":true,"other":false}"#.utf8).write(to: consent)
        let before = try Data(contentsOf: consent)
        if api.permitsUsage {
            await prefs.changeSharing(true)
            #expect(PrivacyPreferences(client: api, defaults: defaults).sharing)
            _ = await ready.next()
            #expect(Stub.requests.count == 3)
            ticks.continuation.yield(())
            _ = await ready.next()
            #expect(Stub.requests.count == 4)
            await prefs.changeSharing(false)
            if case .terminated = ticks.continuation.yield(()) {
                #expect(Stub.requests.count == 4)
            } else {
                Issue.record("Usage timer still accepts ticks after withdrawal")
            }
            let id = try #require(api.existingUsageID())
            let draft = try #require(prefs.deletionDraft()?.absoluteString)
            #expect(draft.contains(id) && !draft.contains("pk_fixture"))
            try await prefs.forget()
            #expect(api.existingUsageID() == id)
        } else {
            try await prefs.forget()
        }
        #expect(prefs.choice == nil && !prefs.sharing)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(Publik.appSlug + ".json").path))
        #expect(try Data(contentsOf: other) == Data("other".utf8))
        #expect(try Data(contentsOf: consent) == before)
        try await prefs.forget()
    }

    @Test func sharedOptOutWinsAndCannotBeOverwritten() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("consent.json")
        let blocked = Data(#"{"usage":false}"#.utf8)
        try blocked.write(to: file)
        Stub.respond([install, signedIn])
        let api = client(heartbeat: .milliseconds(10))
        #expect(try await api.check(sharing: true) == .signedIn)
        await api.setSharing(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(Stub.requests.count == 2 && !api.permitsUsage)
        #expect(try Data(contentsOf: file) == blocked)
        #expect(api.existingUsageID() == nil)
        for invalid in ["{", #"{"usage":"false"}"#, #"{"usage":null}"#] {
            try Data(invalid.utf8).write(to: file)
            #expect(!api.permitsUsage)
        }
    }

    @Test @MainActor func deletionDraftDoesNotRegisterOrDiscloseUntrustedIDs() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let prefs = PrivacyPreferences(client: client())
        #expect(prefs.deletionDraft()?.scheme == "mailto")
        #expect(!FileManager.default.fileExists(atPath: root.path))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"install_id":"pk_unsafe"}"#.utf8).write(to: root.appendingPathComponent("telemetry.json"))
        let url = try #require(prefs.deletionDraft())
        #expect(url.path == "privacy@publikhq.com" && !url.absoluteString.contains("pk_unsafe"))
    }

    @Test @MainActor func firstLaunchAndRelaunchNeedNoUsageID() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        Stub.respond([install, signedIn, signedIn])
        let api = client(heartbeat: .milliseconds(15))
        let prefs = PrivacyPreferences(client: api, defaults: defaults)
        let gate = PublikWindow(privacy: prefs)
        await gate.authorize { welcome in
            #expect(welcome.page == .welcome && !welcome.share)
            #expect(Stub.requests.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: root.path))
            welcome.proceed()
        }
        let again = PrivacyPreferences(client: client(), defaults: defaults)
        #expect(again.choice == false)
        try await Task.sleep(for: .milliseconds(60))
        #expect(try await again.client.check(sharing: again.sharing) == .signedIn)
        #expect(Stub.requests.count == 3)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("telemetry.json").path))
    }

    @Test func sharedOptOutIsRecheckedDuringPlayback() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let api = client(heartbeat: .milliseconds(40))
        guard api.permitsUsage else { return }
        Stub.respond([install, signedIn] + Array(repeating: (200, "{}"), count: 20))
        #expect(try await api.check(sharing: true) == .signedIn)
        for _ in 0..<100 where Stub.requests.count < 3 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(Stub.requests.count >= 3)
        let file = root.appendingPathComponent("consent.json")
        try Data(#"{"usage":false}"#.utf8).write(to: file, options: .atomic)
        try await Task.sleep(for: .milliseconds(50))
        let before = Stub.requests.count
        try await Task.sleep(for: .milliseconds(120))
        #expect(Stub.requests.count == before)
        await api.setSharing(false)
    }
}
