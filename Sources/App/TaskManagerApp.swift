import SwiftUI
import AppKit
import Combine
import TaskManagerCore

@main
struct TaskManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = MonitorModel.shared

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
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = MonitorModel.shared
    private var menuBarController: MenuBarController?
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBarOnly = model.wantsMenuBarOnly
        if menuBarOnly {
            NSApp.setActivationPolicy(.accessory)
        }
        attachMenuBarIfNeeded()
        model.activate()
        // Entering menu-bar-only mode from Settings hides the main window together with the Dock icon.
        model.$hideDockIcon
            .sink { [weak self] _ in
                Task { @MainActor in self?.settingsDidChangeMenuBarOnly() }
            }
            .store(in: &cancellables)
        model.$menuBarEnabled
            .sink { [weak self] _ in
                Task { @MainActor in self?.settingsDidChangeMenuBarOnly() }
            }
            .store(in: &cancellables)
        if menuBarOnly {
            // The menu bar indicator is enabled with the Dock icon hidden: start in menu-bar-only mode.
            mainWindow?.orderOut(nil)
            model.setMainWindowOpen(false)
        } else {
            model.setMainWindowOpen(mainWindow != nil)
        }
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
        if menuBarOnly {
            // SwiftUI may order its Window scene on screen right after launch; keep it hidden until the
            // user explicitly opens it from the menu bar popover.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.enforceMenuBarOnlyVisibility()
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
            self?.showMainWindow()
        }
        menuBarController = controller
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // In menu-bar-only mode, activating the app (including via the status item) must not bring the
        // main window back by itself; only the popover's open-main-window button should do that.
        if model.wantsMenuBarOnly && !model.isMainWindowOpen {
            return false
        }
        showMainWindow()
        return false
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "TaskManager" }
    }

    private func settingsDidChangeMenuBarOnly() {
        guard model.wantsMenuBarOnly else { return }
        // Entering menu-bar-only mode: hide the main window too, so clicking the menu bar item never
        // brings the main window back by itself.
        if let window = mainWindow, window.isVisible || window.isMiniaturized {
            window.orderOut(nil)
        }
        model.setMainWindowOpen(false)
    }

    private func showMainWindow() {
        guard let window = mainWindow else { return }
        // Show the Dock icon together with the main window.
        model.setMainWindowOpen(true)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        reevaluateWindowVisibility(force: true)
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

    private func enforceMenuBarOnlyVisibility() {
        guard model.wantsMenuBarOnly, !model.isMainWindowOpen, let window = mainWindow, window.isVisible else { return }
        window.orderOut(nil)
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
