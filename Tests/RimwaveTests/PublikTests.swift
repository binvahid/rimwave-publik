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
    private func client(registered: Bool = true) -> Publik {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        return Publik(session: URLSession(configuration: config), root: root, token: registered ? "pat_fixture" : nil)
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
        #expect(try await api.check() == .signedIn)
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
        #expect(try await api.check() == .signedIn)
        try await Task.sleep(for: .milliseconds(50))
        #expect(Stub.requests.filter { $0.url?.path == "/api/v1/telemetry" }.count == 1)
    }
}
