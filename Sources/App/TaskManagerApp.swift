import SwiftUI
import AppKit
import TaskManagerCore

@main
struct TaskManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = MonitorModel()

    var body: some Scene {
        Window("TaskManager", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.helper)
                .id(model.languageRevision)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear {
                    appDelegate.model = model
                    appDelegate.attachMenuBarIfNeeded()
                    model.activate()
                }
        }
        .defaultSize(width: 1120, height: 760)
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
    weak var model: MonitorModel?
    private var menuBarController: MenuBarController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        attachMenuBarIfNeeded()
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
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reevaluateWindowVisibility()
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
        guard let model, menuBarController == nil else { return }
        menuBarController = MenuBarController(model: model)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop powermetrics and let the helper exit before the app goes away.
        model?.terminate()
    }

    private func reevaluateWindowVisibility(force: Bool = false) {
        guard let model else { return }
        let mainWindows = NSApp.windows.filter { $0.identifier?.rawValue == "main" || $0.title == "TaskManager" }
        let visible = mainWindows.contains { window in
            window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        }
        model.windowVisibilityChanged(visible, force: force)
    }
}
