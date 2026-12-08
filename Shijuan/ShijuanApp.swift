import SwiftUI
import UIKit
import BackgroundTasks

@main
struct ShijuanApp: App {
    @StateObject private var state: AppState
    @StateObject private var novelBackground = NovelBackground()
    @AppStorage("eink.enabled") private var einkEnabled = false
    @AppStorage("eink.panel") private var einkPanel = "oled"
    @AppStorage("eink.lcdDark") private var einkLcdDark = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let appState = AppState()
        _state = StateObject(wrappedValue: appState)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "com.storm.shijuan.ios.cache", using: nil) { task in
            Task { @MainActor in
                appState.handleCacheRefresh(task: task)
            }
        }
    }

    private var einkConfig: EinkConfig {
        EinkConfig(enabled: einkEnabled, panel: einkPanel, lcdDark: einkLcdDark)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .environmentObject(novelBackground)
                .tint(.accentColor)
                .preferredColorScheme(einkEnabled ? (einkConfig.isDarkPaper ? .dark : .light) : nil)
                .transaction { tx in
                    if einkEnabled {
                        tx.animation = nil
                    }
                }
                .onAppear {
                    EinkBrightnessController.shared.sync(enabled: einkEnabled, panel: einkPanel)
                }
                .onChange(of: einkEnabled) { enabled in
                    EinkBrightnessController.shared.sync(enabled: enabled, panel: einkPanel)
                }
                .onChange(of: einkPanel) { panel in
                    EinkBrightnessController.shared.sync(enabled: einkEnabled, panel: panel)
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        EinkBrightnessController.shared.sync(enabled: einkEnabled, panel: einkPanel)
                    } else {
                        EinkBrightnessController.shared.restore()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    EinkBrightnessController.shared.restore()
                    state.flushBookshelfBeforeSuspension()
                    state.scheduleCacheRefresh()
                }
        }
    }
}
