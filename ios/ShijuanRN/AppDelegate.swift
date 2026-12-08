import UIKit
import Combine
import WebKit
import BackgroundTasks
import React
import React_RCTAppDelegate
import ReactAppDependencyProvider

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    var reactNativeDelegate: ReactNativeDelegate?
    var reactNativeFactory: RCTReactNativeFactory?
    private var cfCancellable: AnyCancellable?
    private weak var cfWebView: WKWebView?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        ShijuanRegisterLegacyViewsAndReload(false)

        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.storm.shijuan.ios.cache", using: nil) { task in
            Task { @MainActor in
                ShijuanRuntime.shared.state.handleCacheRefresh(task: task)
            }
        }

        let delegate = ReactNativeDelegate()
        let factory = RCTReactNativeFactory(delegate: delegate)
        delegate.dependencyProvider = RCTAppDependencyProvider()

        reactNativeDelegate = delegate
        reactNativeFactory = factory

        window = UIWindow(frame: UIScreen.main.bounds)
        factory.startReactNative(
            withModuleName: "Shijuan",
            in: window,
            launchOptions: launchOptions
        )

        setupCloudflareSolverHost()
        syncEinkBrightnessFromDefaults()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )

        return true
    }

    private func setupCloudflareSolverHost() {
        cfCancellable = CloudflareHandler.shared.$pending
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pending in
                guard let self else { return }
                self.cfWebView?.removeFromSuperview()
                self.cfWebView = nil
                guard let pending, let hostView = self.window else { return }
                let wv = CloudflareHandler.shared.makeSolverWebView(url: pending.url, timeout: 20) { solved in
                    CloudflareHandler.shared.handleNavigationCompletion(success: solved)
                }
                wv.alpha = 0.01
                wv.isUserInteractionEnabled = false
                hostView.addSubview(wv)
                self.cfWebView = wv
            }
    }

    private func syncEinkBrightnessFromDefaults() {
        let d = UserDefaults.standard
        let enabled = d.bool(forKey: "eink.enabled")
        let panel = d.string(forKey: "eink.panel") ?? "oled"
        EinkBrightnessController.shared.sync(enabled: enabled, panel: panel)
    }

    @objc private func appDidBecomeActive() {
        syncEinkBrightnessFromDefaults()
    }

    @objc private func appDidEnterBackground() {
        EinkBrightnessController.shared.restore()
        ShijuanRuntime.shared.state.flushBookshelfBeforeSuspension()
        ShijuanRuntime.shared.state.scheduleCacheRefresh()
    }
}

class ReactNativeDelegate: RCTDefaultReactNativeFactoryDelegate {
    override func sourceURL(for bridge: RCTBridge) -> URL? {
        self.bundleURL()
    }

    override func bundleURL() -> URL? {
#if DEBUG
        if let ota = OTABundleManager.shared.activeBundleURL(), !ota.path.contains("/Shijuan.app/") {
            return ota
        }
        return RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: "index")
            ?? Bundle.main.url(forResource: "main", withExtension: "jsbundle")
#else
        return OTABundleManager.shared.activeBundleURL()
#endif
    }
}
