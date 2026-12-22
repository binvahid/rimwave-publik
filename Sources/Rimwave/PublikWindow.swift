import AppKit
import SwiftUI
import WebKit

@MainActor
final class PublikWindow: NSObject, NSWindowDelegate, ObservableObject {
    enum Page: Equatable { case welcome, checking, missing, offline, storage, claim(URL), web(URL) }
    @Published private(set) var page: Page = .checking
    private var window: NSWindow?
    @Published var share = false
    @Published var manage = false
    let privacy: PrivacyPreferences
    init(privacy: PrivacyPreferences? = nil) {
        self.privacy = privacy ?? PrivacyPreferences()
        super.init()
    }
    private var resume: CheckedContinuation<Void, Never>?

    func authorize(present: @MainActor (PublikWindow) -> Void = { $0.bringForward() }) async {
        let test = ProcessInfo.processInfo.environment["PUBLIK_SELF_TEST"] == "1"
        if !test {
            if privacy.choice == nil {
                page = .welcome
                await withCheckedContinuation { continuation in
                    resume = continuation
                    present(self)
                }
            } else { present(self) }
        }
        while true {
            page = .checking
            do {
                let state = try await privacy.client.check(selfTest: test, sharing: privacy.sharing)
                if test {
                    print("publik self-test: ok \(Publik.appSlug) \(Publik.appVersion)")
                    exit(0)
                }
                switch state {
                case .signedIn:
                    window?.orderOut(nil)
                    window?.contentView = nil
                    window = nil
                    return
                case .signIn(let url): page = .claim(url)
                }
            } catch Publik.Problem.unregistered { page = .missing }
            catch Publik.Problem.credentialStore { page = .storage }
            catch { page = .offline }
            if test {
                print("publik self-test: failed: " + message)
                exit(1)
            }
            await withCheckedContinuation { resume = $0 }
        }
    }

    var message: String {
        switch page {
        case .welcome: return "Continue to register this installation with Publik and check your account. Sign-in is required. Usage sharing is optional."
        case .missing: return "This build needs a Publik application token. Install a registered release to sign in."
        case .storage: return "Rimwave could not save your sign-in. Check access to Application Support and try again."
        case .offline: return "Publik is not reachable. Check your connection."
        case .claim: return "Use your Publik account to open the notch controls on this Mac."
        case .checking: return "Checking your Publik account…"
        case .web: return ""
        }
    }

    func bringForward() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 452, height: 494),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Rimwave"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: PublikWelcome(model: self))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    func proceed(share: Bool = false) {
        if case .welcome = page { privacy.remember(share) }
        if case .claim(let url) = page {
            page = .web(url)
            return
        }
        page = .checking
        let continuation = resume
        resume = nil
        continuation?.resume()
    }
}

private struct PublikWelcome: View {
    @ObservedObject var model: PublikWindow

    private var sheet: Binding<Bool> {
        Binding(get: { if case .web = model.page { return true }; return false },
                set: { if !$0, case .web = model.page { model.proceed() } })
    }

    var body: some View {
        VStack(spacing: 15) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text("Rimwave").font(.system(size: 25, weight: .bold))
            Text(model.message).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            switch model.page {
            case .welcome:
                UsageChoice(enabled: $model.share, permitted: model.privacy.permitted)
                    .padding(14).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
                Button("Continue to sign in") { model.proceed(share: model.share) }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            case .checking, .web: ProgressView().controlSize(.small).frame(height: 32)
            case .missing: EmptyView()
            case .claim: action("Sign in with Publik")
            case .storage, .offline: action("Retry")
            }
            Text("Your audio, song titles and system readings stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if model.page != .checking && !sheet.wrappedValue {
                PrivacyDocuments()
                if model.page != .welcome {
                    Button("Manage local sign-in…") { model.manage = true }.buttonStyle(.link)
                }
            }
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.link).keyboardShortcut("q")
        }
        .padding(.horizontal, 32)
        .frame(width: 452, height: 494)
        .sheet(isPresented: $model.manage) {
            VStack {
                HStack {
                    Text("Privacy").font(.title2.bold())
                    Spacer()
                    Button("Done") { model.manage = false }
                }
                PrivacyPane(preferences: model.privacy)
            }.padding(22).frame(width: 510, height: 540)
        }
        .sheet(isPresented: sheet) {
            if case .web(let url) = model.page {
                VStack(spacing: 0) {
                    SignInPage(url: url) {
                        if case .web = model.page { model.proceed() }
                    }
                    Divider()
                    HStack {
                        Text("Sign in with Publik").foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { model.proceed() }.keyboardShortcut(.cancelAction)
                    }.padding()
                }.frame(width: 480, height: min(700, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
            }
        }
    }

    private func action(_ title: String) -> some View {
        Button(title) { model.proceed() }.buttonStyle(.borderedProminent)
            .controlSize(.large).keyboardShortcut(.defaultAction)
    }
}

private struct SignInPage: NSViewRepresentable {
    let url: URL
    let finish: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        private let finish: () -> Void
        init(_ finish: @escaping () -> Void) { self.finish = finish }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame != nil, let url = action.request.url,
                  ["https", "about", "blob", "data"].contains(url.scheme) else { return .cancel }
            if action.targetFrame?.isMainFrame == true && url.scheme != "https" { return .cancel }
            return .allow
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let url = webView.url, Publik.trustedPage(url, prefix: "/embed/done") { finish() }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { finish() }
        }
    }
}
