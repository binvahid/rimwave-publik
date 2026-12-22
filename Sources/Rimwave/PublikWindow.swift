import AppKit
import SwiftUI
import WebKit

@MainActor
final class PublikWindow: NSObject, NSWindowDelegate, ObservableObject {
    enum Page: Equatable { case checking, missing, offline, storage, claim(URL), web(URL) }
    @Published private(set) var page: Page = .checking
    private var window: NSWindow?
    private let client = Publik()
    private var resume: CheckedContinuation<Void, Never>?

    func authorize() async {
        let test = ProcessInfo.processInfo.environment["PUBLIK_SELF_TEST"] == "1"
        if !test { bringForward() }
        while true {
            page = .checking
            do {
                let state = try await client.check(selfTest: test)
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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 370),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Rimwave Publik"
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

    func proceed() {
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
        VStack(spacing: 13) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 74, height: 74)
            Text("Rimwave Publik").font(.system(size: 24, weight: .bold))
            Text(model.message).multilineTextAlignment(.center).frame(height: 40)
            switch model.page {
            case .checking, .web: ProgressView().controlSize(.small).frame(height: 32)
            case .missing: EmptyView()
            case .claim: action("Sign in with Publik")
            case .storage, .offline: action("Retry")
            }
            Text("Publik counts launches and active sessions every 30 minutes. Audio, song titles and device readings stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.link).keyboardShortcut("q")
        }
        .padding(.horizontal, 36)
        .frame(width: 430, height: 370)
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
