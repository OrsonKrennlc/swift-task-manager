import SwiftUI
import AppKit
import TaskManagerCore

@main
struct TaskManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = MonitorModel.shared
    @StateObject private var updater = UpdateChecker.shared

    var body: some Scene {
        Window("TaskManager", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.helper)
                .id(model.languageRevision)
                .frame(minWidth: 1060, minHeight: 600)
        }
        .defaultSize(width: 1120, height: 760)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button(L10n.t("检查更新…")) {
                    updater.checkForUpdates(trigger: .menu)
                }
                .disabled(updater.isChecking)
            }
            CommandMenu(L10n.t("监控")) {
                Picker(L10n.t("采样间隔"), selection: Binding(get: { model.sampleRate }, set: { model.setSampleRate($0) })) {
                    ForEach(SampleRate.allCases) { rate in
                        Text(rate.localizedLabel).tag(rate)
                    }
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.helper)
                .environmentObject(updater)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = MonitorModel.shared
    private var menuBarController: MenuBarController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        attachMenuBarIfNeeded()
        // Launching the app always presents the main window with the Dock icon. Hiding the Dock icon is
        // deferred until the user closes that window.
        model.setMainWindowOpen(true)
        model.activate()
        UpdateChecker.shared.startAutomaticChecks()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.willCloseNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    self?.handleWindowNotification(note)
                }
            }
        }
        // The window is not ordered on screen yet when the scene appears, so probe once shortly after
        // launch: launching behind another window should stay paused instead of spawning a helper.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated {
                self?.reevaluateWindowVisibility(force: true)
            }
        }
    }

    func attachMenuBarIfNeeded() {
        guard menuBarController == nil else { return }
        let controller = MenuBarController(model: model)
        controller.onShowMainWindow = { [weak self] in
            self?.showMainWindow(resetToPerformancePage: true)
        }
        menuBarController = controller
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // In menu-bar-only mode, activating the app (including via the status item) must not bring the
        // main window back by itself; only the popover's open-main-window button should do that.
        if model.wantsMenuBarOnly && !model.isMainWindowOpen {
            return false
        }
        showMainWindow(resetToPerformancePage: false)
        return false
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "TaskManager" }
    }

    private func showMainWindow(resetToPerformancePage: Bool) {
        guard let window = mainWindow else { return }
        if resetToPerformancePage {
            // Opening from the menu bar popover always lands on the performance overview and never
            // raises an existing Settings window above it.
            model.page = .overview
            for candidate in NSApp.windows where isSettingsWindow(candidate) {
                candidate.orderOut(nil)
            }
        }
        // Show the Dock icon together with the main window.
        model.setMainWindowOpen(true)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        reevaluateWindowVisibility(force: true)
    }

    private func isSettingsWindow(_ window: NSWindow) -> Bool {
        let identifier = window.identifier?.rawValue.lowercased() ?? ""
        let title = window.title.lowercased()
        return identifier.contains("settings")
            || identifier.contains("preferences")
            || title.contains("settings")
            || title.contains("preferences")
            || title.contains("设置")
    }

    private func handleWindowNotification(_ note: Notification) {
        guard let window = note.object as? NSWindow, isMainWindow(window) else {
            reevaluateWindowVisibility()
            return
        }
        switch note.name {
        case NSWindow.willCloseNotification:
            // Closing the main window also hides the Dock icon when menu-bar-only mode is enabled.
            model.setMainWindowOpen(false)
        case NSWindow.didBecomeKeyNotification:
            if model.wantsMenuBarOnly && !model.isMainWindowOpen {
                if window.isVisible { window.orderOut(nil) }
            } else if !model.isMainWindowOpen && window.isVisible {
                model.setMainWindowOpen(true)
            }
        case NSWindow.didChangeOcclusionStateNotification:
            if model.wantsMenuBarOnly && !model.isMainWindowOpen && window.isVisible {
                window.orderOut(nil)
            }
        default:
            break
        }
        reevaluateWindowVisibility()
    }

    private func isMainWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue == "main" || window.title == "TaskManager"
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop powermetrics and let the helper exit before the app goes away.
        model.terminate()
    }

    private func reevaluateWindowVisibility(force: Bool = false) {
        let mainWindows = NSApp.windows.filter { $0.identifier?.rawValue == "main" || $0.title == "TaskManager" }
        let visible = mainWindows.contains { window in
            window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
        model.windowVisibilityChanged(visible, force: force)
    }
}
