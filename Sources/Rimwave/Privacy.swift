import AppKit
import SwiftUI

/// A missing choice always means no sharing, including upgrades from 0.12.8.
/// This is separate from the appearance, alert and playback defaults.
@MainActor
final class PrivacyPreferences: ObservableObject {
    private static let choiceKey = "rimwave.publik.usageChoice.v1"
    let client: Publik
    private let defaults: UserDefaults
    @Published private(set) var choice: Bool?
    @Published private(set) var busy = false
    @Published private(set) var permitted: Bool

    init(client: Publik = Publik(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        choice = defaults.object(forKey: Self.choiceKey) as? Bool
        permitted = client.permitsUsage
    }

    var sharing: Bool { choice == true && permitted }

    func refresh() {
        permitted = client.permitsUsage
    }

    func remember(_ enabled: Bool) {
        refresh()
        let value = enabled && permitted
        defaults.set(value, forKey: Self.choiceKey)
        choice = value
    }

    func changeSharing(_ enabled: Bool) async {
        guard !busy else { return }
        busy = true
        remember(enabled)
        await client.setSharing(sharing)
        busy = false
    }

    func forget() async throws {
        guard !busy else { throw Publik.Problem.credentialStore }
        busy = true
        defer { busy = false }
        remember(false)
        try await client.forgetInstallation()
        defaults.removeObject(forKey: Self.choiceKey)
        choice = nil
    }

    /// Only the shared, validated usage ID belongs in a deletion request.
    func deletionDraft() -> URL? {
        var body = "Please delete past usage counts for Rimwave (rimwave-publik)."
        if let id = client.existingUsageID() {
            body += "\nMy Publik usage ID is \(id)."
        } else {
            body += "\nI could not find a usage ID. Please let me know how to identify my records."
        }
        var url = URLComponents()
        url.scheme = "mailto"
        url.path = "privacy@publikhq.com"
        url.queryItems = [URLQueryItem(name: "subject", value: "Rimwave usage deletion request"),
                          URLQueryItem(name: "body", value: body)]
        return url.url
    }
}

enum RimwaveDocument: String, Identifiable, CaseIterable {
    case privacy = "Privacy"
    case terms = "Terms"
    case licenses = "Licenses"
    var id: String { rawValue }

    var files: [String] {
        switch self {
        case .privacy: return ["PRIVACY.md"]
        case .terms: return ["TERMS.md"]
        case .licenses: return ["LICENSE.txt", "MediaRemoteAdapter-LICENSE.txt"]
        }
    }

    func contents(in bundle: Bundle = .main) -> String {
        files.map { name in
            guard let url = bundle.url(forResource: name, withExtension: nil),
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { return "Could not open \(name). Please reinstall Rimwave." }
            return text
        }.joined(separator: "\n\n")
    }
}

/// Render only bundled text. A document never loads remote images or scripts.
struct PrivacyDocuments: View {
    private final class Reader: ObservableObject {
        @Published var selection: RimwaveDocument?
    }
    @StateObject private var reader = Reader()
    var body: some View {
        HStack(spacing: 18) {
            ForEach(RimwaveDocument.allCases) { item in
                Button(item.rawValue) { reader.selection = item }
            }
        }
        .buttonStyle(.link)
        .sheet(item: $reader.selection) { item in
            VStack(spacing: 0) {
                HStack {
                    Text(item.rawValue).font(.title2.bold())
                    Spacer()
                    Button("Done") { reader.selection = nil }.keyboardShortcut(.defaultAction)
                }.padding()
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        let parts = item.contents().components(separatedBy: "\n\n")
                        ForEach(parts.indices, id: \.self) { index in
                            let text = parts[index].trimmingCharacters(in: .whitespacesAndNewlines)
                            if text.hasPrefix("#") {
                                Text(text.drop(while: { $0 == "#" || $0 == " " }))
                                    .font(.headline).padding(.top, 4)
                            } else if item == .licenses {
                                Text(verbatim: text).font(.callout)
                            } else {
                                Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                                    .lineSpacing(3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22).textSelection(.enabled)
                }
            }
            .frame(width: 530, height: min(510, (NSScreen.main?.visibleFrame.height ?? 700) - 110))
        }
    }
}

struct UsageChoice: View {
    @Binding var enabled: Bool
    let permitted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Share usage counts with Publik", isOn: $enabled)
                .toggleStyle(.switch).font(.headline)
                .disabled(!permitted && !enabled)
                .accessibilityIdentifier("shareUsage")
            Text("Optional. Publik links launches and 30-minute activity updates to your account and keeps daily records for 400 days.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !permitted {
                Label("Sharing is blocked by a system or Publik privacy setting.", systemImage: "lock.fill")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PrivacyPane: View {
    @ObservedObject var preferences: PrivacyPreferences
    private final class Dialog: ObservableObject {
        @Published var confirmForget = false
        @Published var error: String?
    }
    @StateObject private var dialog = Dialog()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                UsageChoice(enabled: Binding(get: { preferences.choice == true }, set: { on in
                    Task { await preferences.changeSharing(on) }
                }), permitted: preferences.permitted)
                .disabled(preferences.busy)
                Divider()
                section("Account on this Mac", "Remove Rimwave’s sign-in key and privacy choice, then quit. You’ll sign in again next time. Your other settings, shared Publik files and online account stay intact.")
                Button("Forget sign-in and quit…") { dialog.confirmForget = true }
                    .disabled(preferences.busy)
                Divider()
                section("Data held by Publik", "Request removal of past counts separately. The email draft includes your shared usage ID if available. Review it before sending. To delete your account for all Publik apps, use Delete your account in Publik profile settings.")
                HStack(spacing: 12) {
                    Button("Draft deletion email…") {
                        guard let url = preferences.deletionDraft(), NSWorkspace.shared.open(url) else {
                            dialog.error = "Could not open an email app. Contact privacy@publikhq.com to request deletion."
                            return
                        }
                    }
                    Link("Open Publik", destination: URL(string: Publik.origin)!)
                }
                Divider()
                PrivacyDocuments()
            }
            .padding(.trailing, 15).padding(.bottom, 18)
        }
        .onAppear { preferences.refresh() }
        .onChange(of: phase) { if phase == .active { preferences.refresh() } }
        .alert("Forget Rimwave’s sign-in on this Mac?", isPresented: $dialog.confirmForget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget and quit", role: .destructive) {
                Task {
                    do {
                        try await preferences.forget()
                        NSApp.terminate(nil)
                    } catch {
                        dialog.error = "Sharing is off. Rimwave could not remove the local sign-in key. Check access to Application Support."
                    }
                }
            }
        } message: {
            Text("This removes only Rimwave’s local sign-in key and usage choice. It cannot revoke the key on Publik or delete online data.")
        }
        .alert("Rimwave", isPresented: Binding(get: { dialog.error != nil }, set: { if !$0 { dialog.error = nil } })) {
            Button("OK") { dialog.error = nil }
        } message: { Text(dialog.error ?? "") }
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
