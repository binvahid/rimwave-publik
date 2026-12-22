import Foundation

/// The Direct edition takes precedence. Keep the two system key filters and
/// the two Bluetooth sessions from competing when both apps are open.
enum NotchOwner {
    static func blocker(in identifiers: [String]) -> String? {
        if identifiers.contains("local.island.Notch") { return "Rimwave Direct" }
        if identifiers.contains("com.henrikruscon.Alcove") { return "Alcove" }
        return nil
    }
}

/// Native, non-AI client for the install, wallet and usage endpoints described
/// at https://publikhq.com/sdk/publik.swift.md. No media data enters this API.
actor Publik {
    static let appSlug = "rimwave-publik"
    static let usesAI = false
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.13.0"
    static let origin = "https://publikhq.com"
    #if arch(arm64)
    static let arch = "arm64"
    #else
    static let arch = "x64"
    #endif

    enum State: Equatable {
        case signedIn
        case signIn(URL)
    }
    enum Problem: Error { case unregistered, unavailable, credentialStore }
    struct Credential: Codable {
        let key: String
        let install_id: String
    }
    private struct Installation: Decodable {
        let key: String?
        let install_id: String?
        let embed_url: String?
        let error: ServiceError?
        struct ServiceError: Decodable { let type: String? }
    }
    private struct Wallet: Decodable {
        let claim_state: String
        let embed_url: String?
    }
    private let root: URL
    private let token: String?
    private let session: URLSession
    private let waitForHeartbeat: @Sendable () async throws -> Void
    private var signedInKey: String?
    private var sentLaunch = false
    private var counting: Task<Void, Never>?
    private var credentialFile: URL { root.appendingPathComponent("apps/\(Self.appSlug).json") }

    init(session: URLSession = URLSession(configuration: .ephemeral),
         root: URL = URL.applicationSupportDirectory.appendingPathComponent("publik"),
         token: String? = Publik.bundledToken,
         waitForHeartbeat: @escaping @Sendable () async throws -> Void = {
             try await Task.sleep(for: .seconds(1800))
         }) {
        self.waitForHeartbeat = waitForHeartbeat
        self.session = session
        self.root = root
        self.token = token
    }

    static var bundledToken: String? {
        guard let url = Bundle.main.url(forResource: "publik-app-token", withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func trustedPage(_ url: URL, prefix: String) -> Bool {
        url.scheme == "https" && url.host == "publikhq.com" && url.port == nil &&
        url.user == nil && url.password == nil && url.path.hasPrefix(prefix)
    }

    private func request(_ path: String, key: String? = nil, fields: [String: Any]? = nil) async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: Self.origin + path)!, timeoutInterval: path.hasSuffix("telemetry") ? 5 : 15)
        if let fields {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        }
        if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Problem.unavailable }
        return (http.statusCode, data)
    }

    private func load() -> Credential? {
        guard let data = try? Data(contentsOf: credentialFile),
              let value = try? JSONDecoder().decode(Credential.self, from: data),
              value.key.hasPrefix("pk_") else { return nil }
        return value
    }

    private func store(_ value: Credential) throws {
        let directory = credentialFile.deletingLastPathComponent()
        let tmp = directory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bytes = try JSONEncoder().encode(value)
            guard FileManager.default.createFile(atPath: tmp.path, contents: bytes,
                                                attributes: [.posixPermissions: 0o600]),
                  rename(tmp.path, credentialFile.path) == 0 else { throw Problem.credentialStore }
        } catch { throw Problem.credentialStore }
    }

    private func register(_ prior: Credential?) async throws -> (Credential, String?) {
        guard let token, token.hasPrefix("pat_"), token.count > 4 else { throw Problem.unregistered }
        var id = prior?.install_id ?? UUID().uuidString.lowercased()
        for _ in 0..<2 {
            let (code, data) = try await request("/api/v1/installs", fields: [
                "app_token": token, "app_slug": Self.appSlug, "app_version": Self.appVersion,
                "os": "macos", "arch": Self.arch, "device_name": "Mac", "install_id": id,
                "disclosure_version": 1, "dialects": ["chat_completions"]
            ])
            let response = try JSONDecoder().decode(Installation.self, from: data)
            if code == 200 || code == 201,
               let key = response.key ?? (code == 200 && prior?.install_id == id ? prior?.key : nil),
               key.hasPrefix("pk_") {
                let credential = Credential(key: key, install_id: response.install_id ?? id)
                try store(credential)
                return (credential, response.embed_url)
            }
            guard code == 200 || response.error?.type == "install_revoked" else { break }
            id = UUID().uuidString.lowercased()
        }
        throw Problem.unavailable
    }

    /// Always check the wallet again after the sign-in sheet closes.
    /// A navigation callback alone cannot unlock the notch.
    func check(selfTest: Bool = false, sharing: Bool = false) async throws -> State {
        guard token?.hasPrefix("pat_") == true else { throw Problem.unregistered }
        var existing = load()
        for attempt in 0..<2 {
            let credential: Credential
            var claim: String?
            if let existing, !selfTest { credential = existing }
            else { (credential, claim) = try await register(existing) }
            let (code, data) = try await request("/api/v1/wallet", key: credential.key)
            if code == 401 && attempt == 0 {
                try FileManager.default.removeItem(at: credentialFile)
                existing = nil
                continue
            }
            guard code == 200 else { throw Problem.unavailable }
            let wallet = try JSONDecoder().decode(Wallet.self, from: data)
            if wallet.claim_state == "claimed" {
                if !selfTest {
                    signedInKey = credential.key
                    await setSharing(sharing)
                }
                return .signedIn
            }
            guard let raw = wallet.embed_url ?? claim, let url = URL(string: raw),
                  Self.trustedPage(url, prefix: "/embed/claim/") else { throw Problem.unavailable }
            return .signIn(url)
        }
        throw Problem.unavailable
    }

    /// A local preference can veto sharing but cannot override a wider opt-out.
    nonisolated var permitsUsage: Bool {
        let file = root.appendingPathComponent("consent.json")
        let data: Data?
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { data = nil }
        catch { return false }
        return Self.allowsUsage(environment: ProcessInfo.processInfo.environment, consent: data)
    }

    func setSharing(_ enabled: Bool) async {
        guard enabled, let key = signedInKey, permitsUsage else {
            let previous = counting
            counting = nil
            previous?.cancel()
            // Do not report withdrawal as complete while the last request is unwinding.
            await previous?.value
            return
        }
        guard counting == nil else { return }
        let wait = waitForHeartbeat
        counting = Task(priority: .background) { [weak self] in
            await self?.send("app_opened", key: key)
            while !Task.isCancelled {
                do { try await wait() } catch { break }
                await self?.send("active_session", key: key)
            }
        }
    }

    /// Leave the shared telemetry and opt-out files and every other app alone.
    func forgetInstallation() async throws {
        signedInKey = nil
        await setSharing(false)
        do { try FileManager.default.removeItem(at: credentialFile) }
        catch CocoaError.fileNoSuchFile { return }
        catch { throw Problem.credentialStore }
    }

    static func allowsUsage(environment: [String: String], consent: Data?) -> Bool {
        let dnt = environment["DO_NOT_TRACK"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let usage = environment["PUBLIK_TELEMETRY"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard ["", "0", "false"].contains(dnt), !["0", "false", "off"].contains(usage) else { return false }
        guard let consent else { return true }
        guard let values = try? JSONSerialization.jsonObject(with: consent) as? [String: Any] else { return false }
        guard let usage = values["usage"] else { return true }
        return (usage as? Bool) == true
    }

    /// A deletion request must never mint an ID or include an installation key.
    nonisolated func existingUsageID() -> String? {
        let file = root.appendingPathComponent("telemetry.json")
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = saved["install_id"] as? String, let uuid = UUID(uuidString: value),
              uuid.uuid.6 >> 4 == 4 else { return nil }
        return value
    }

    private func usageID() throws -> String {
        let file = root.appendingPathComponent("telemetry.json")
        let id = UUID().uuidString.lowercased()
        let data = try JSONEncoder().encode(["install_id": id, "created_at": ISO8601DateFormatter().string(from: Date())])
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        if fd >= 0 {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.close()
            return id
        }
        guard let existing = existingUsageID() else { throw Problem.credentialStore }
        return existing
    }

    private func send(_ event: String, key: String) async {
        guard !Task.isCancelled, signedInKey == key, permitsUsage,
              event != "app_opened" || !sentLaunch,
              let id = try? usageID() else { return }
        if event == "app_opened" { sentLaunch = true }
        _ = try? await request("/api/v1/telemetry", key: key, fields: [
            "v": 1, "app": Self.appSlug, "app_version": Self.appVersion, "os": "macos",
            "arch": Self.arch, "install_id": id, "event": event
        ])
    }
}
