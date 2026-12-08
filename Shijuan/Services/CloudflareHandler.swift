import Foundation
import Combine
import UIKit
import WebKit

/// Best-effort Cloudflare clearance: loads the challenge page in a hidden
/// WKWebView, waits for the JS challenge to pass, then copies the acquired
/// cookies into the shared URLSession cookie storage so RuleEngine /
/// RemoteCatalog requests include them.
@MainActor
final class CloudflareHandler: ObservableObject {
    static let shared = CloudflareHandler()
    @Published private(set) var isSolving = false

    struct SolvingWindow: Identifiable {
        let id = UUID()
        let url: URL
        let completion: (Bool) -> Void

        func finish(_ ok: Bool) { completion(ok) }
    }
    @Published private(set) var pending: SolvingWindow?
    private var activeCoordinator: SolverCoordinator?

    /// Presents a hidden WebView offscreen and waits for clearance cookies.
    func solve(url: URL, completion: @escaping (Bool) -> Void) {
        isSolving = true
        pending = SolvingWindow(url: url, completion: { [weak self] ok in
            Task { @MainActor in
                self?.isSolving = false
                self?.pending = nil
                self?.activeCoordinator = nil
                completion(ok)
            }
        })
    }

    /// Called by the presenting host when the WebView finished navigation.
    func handleNavigationCompletion(success: Bool) {
        pending?.finish(success)
    }

    func makeSolverWebView(url: URL, timeout: TimeInterval = 20, onFinish: @escaping (Bool) -> Void) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        let coordinator = SolverCoordinator(timeout: timeout, onFinish: onFinish)
        activeCoordinator = coordinator
        webView.navigationDelegate = coordinator
        coordinator.scheduleTimeout(webView: webView)
        webView.load(URLRequest(url: url))
        return webView
    }

    final class SolverCoordinator: NSObject, WKNavigationDelegate {
        private let timeout: TimeInterval
        private let onFinish: (Bool) -> Void
        private var finished = false
        private var navigations = 0

        init(timeout: TimeInterval, onFinish: @escaping (Bool) -> Void) {
            self.timeout = timeout
            self.onFinish = onFinish
        }

        func scheduleTimeout(webView: WKWebView) {
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self, weak webView] in
                _ = webView
                self?.finish(success: false)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            navigations += 1
            let wait = navigations == 1 ? 5.0 : 2.0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.finish(success: true)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            finish(success: false)
        }

        private func finish(success: Bool) {
            guard !finished else { return }
            finished = true
            if success {
                let store = HTTPCookieStorage.shared
                let dataStore = WKWebsiteDataStore.nonPersistent()
                dataStore.httpCookieStore.getAllCookies { cookies in
                    for cookie in cookies {
                        store.setCookie(cookie)
                    }
                }
            }
            onFinish(success)
        }
    }
}
