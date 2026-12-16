import SwiftUI
import AppKit
import CacheCleanerCore

@main
struct CacheCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = CacheCleanerModel()
    @AppStorage("appearance") private var appearanceRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some Scene {
        // 单窗口：所有窗口共享同一个 model，多窗口会互相覆盖状态，故用 Window（禁用 Cmd+N）
        Window("CacheCleaner", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 780, minHeight: 540)
                .preferredColorScheme(appearanceMode.colorScheme)
                .onAppear { applyAppearance() }
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }

    /// 应用外观：AppKit 全局（macOS 13 保底）+ SwiftUI 窗口级（14+）双保险
    private func applyAppearance() {
        NSApp.appearance = appearanceMode.nsAppearance
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 兼容直接运行可执行文件（如命令行启动）时也能前置窗口并显示 Dock 图标；Xcode 正常启动下无副作用
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
