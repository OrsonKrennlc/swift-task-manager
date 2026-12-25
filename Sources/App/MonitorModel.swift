import Foundation
import SwiftUI
import TaskManagerCore
import os

private let log = Logger(subsystem: HelperConstants.appBundleIdentifier, category: "model")

enum SidebarPage: String, CaseIterable, Identifiable, Hashable {
    case overview
    case cpu
    case gpu
    case memory
    case disk
    case network
    case power
    case battery
    case process

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: L10n.t("总览")
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: L10n.t("内存")
        case .disk: L10n.t("磁盘")
        case .network: L10n.t("网络")
        case .power: L10n.t("功耗")
        case .battery: L10n.t("电池")
        case .process: L10n.t("进程")
        }
    }

    var symbol: String {
        switch self {
        case .overview: Symbol.resolve("gauge.with.dots.needle.50percent", "gauge")
        case .cpu: "cpu"
        case .gpu: Symbol.resolve("sparkles.rectangle.stack", "cpu")
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        case .power: "bolt"
        case .battery: Symbol.resolve("battery.75percent", "battery.75")
        case .process: Symbol.resolve("list.bullet.rectangle", "list.bullet")
        }
    }
}

enum HistoryWindow: Int, CaseIterable, Identifiable, Codable {
    case minute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }
    var label: String {
        switch self {
        case .minute: L10n.t("1 分钟")
        case .fiveMinutes: L10n.t("5 分钟")
        case .fifteenMinutes: L10n.t("15 分钟")
        }
    }
}

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case graphics
    case text

    var id: String { rawValue }

    var title: String {
        switch self {
        case .graphics: L10n.t("图形")
        case .text: L10n.t("文字")
        }
    }
}

enum MenuBarMetric: String, CaseIterable, Identifiable {
    case none
    case cpu
    case gpu
    case network
    case temperature
    case fan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: L10n.t("不显示")
        case .cpu: L10n.t("CPU 负载")
        case .gpu: L10n.t("GPU 负载")
        case .network: L10n.t("上下行网速")
        case .temperature: L10n.t("温度")
        case .fan: L10n.t("风扇转速")
        }
    }
}

enum MenuBarRefreshInterval: Int, CaseIterable, Identifiable {
    case one = 1
    case two = 2
    case five = 5

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .one: L10n.t("1 秒")
        case .two: L10n.t("2 秒")
        case .five: L10n.t("5 秒")
        }
    }
}

/// How the process table expresses CPU usage: a share of all logical cores (0–100 % total) or of a
/// single core (one fully busy core = 100 %, like Activity Monitor).
enum ProcessCPUDisplayMode: String, CaseIterable, Identifiable {
    case wholeMachine
    case perCore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wholeMachine: L10n.t("占整机百分比")
        case .perCore: L10n.t("占单核百分比")
        }
    }
}

/// Single source of truth for the UI. Owns the helper connection, the latest snapshot, and bounded history.
@MainActor
final class MonitorModel: ObservableObject {
    /// Shared instance so the app delegate can attach the menu bar item and activate sampling before
    /// (or without) the main window scene appearing, which matters when the Dock icon is hidden.
    static let shared = MonitorModel()

    // `latest` and `history` are refreshed through the coalesced `objectWillChange` in `publish()` so a fast
    // sample rate never drives more than four redraws per second.
    private(set) var latest: PerformanceSnapshot?
    private(set) var history = MetricsHistory()
    @Published var page: SidebarPage = .overview {
        didSet {
            guard page != oldValue else { return }
            UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey)
        }
    }
    @Published private(set) var selectedRange: HistoryWindow
    @Published private(set) var sampleRate: SampleRate
    @Published private(set) var appearance: AppearanceMode
    @Published private(set) var language: AppLanguage
    @Published private(set) var menuBarEnabled: Bool
    @Published private(set) var menuBarDisplayMode: MenuBarDisplayMode
    @Published private(set) var menuBarGraphicsSlots: [MenuBarMetric]
    @Published private(set) var menuBarTextSlots: [MenuBarMetric]
    @Published private(set) var menuBarRefreshInterval: MenuBarRefreshInterval
    /// Hide the Dock icon while the menu bar indicator is enabled (accessory activation policy).
    @Published private(set) var hideDockIcon: Bool
    /// Whether process CPU usage is shown as a share of the whole machine or of one core.
    @Published private(set) var processCPUDisplay: ProcessCPUDisplayMode
    /// Bumped whenever the interface language changes so views re-read every localized string.
    @Published private(set) var languageRevision = 0
    @Published var isWindowVisible = true
    /// Temporary pause requested from the menu bar popover; cleared when sampling is resumed.
    @Published private(set) var isManuallyPaused = false
    @Published private(set) var machine: MachineInfo = MemoryReader.machineInfo()
    private(set) var hasReceivedSample = false

    let helper = HelperConnection()

    private var uiTick = 0
    private var lastPublishedAt = Date.distantPast

    private static let rateKey = "sampleRateMilliseconds"
    private static let rangeKey = "historyWindowSeconds"
    private static let pageKey = "selectedPage"
    private static let appearanceKey = "appearanceMode"
    private static let languageKey = "interfaceLanguage"
    private static let menuBarEnabledKey = "menuBarEnabled"
    private static let menuBarModeKey = "menuBarDisplayMode"
    private static let menuBarGraphicsKey = "menuBarGraphicsSlots"
    private static let menuBarTextKey = "menuBarTextSlots"
    private static let menuBarIntervalKey = "menuBarRefreshSeconds"
    private static let hideDockIconKey = "hideDockIcon"
    private static let processCPUDisplayKey = "processCPUDisplayMode"
    static let menuBarGraphicsSlotCount = 3
    static let menuBarTextSlotCount = 2

    init() {
        let defaults = UserDefaults.standard
        let storedRate = defaults.integer(forKey: Self.rateKey)
        sampleRate = SampleRate(rawValue: storedRate) ?? .normal
        let storedRange = defaults.integer(forKey: Self.rangeKey)
        selectedRange = HistoryWindow(rawValue: storedRange) ?? .fiveMinutes
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Self.appearanceKey) ?? "") ?? .system
        language = AppLanguage(rawValue: defaults.string(forKey: Self.languageKey) ?? "") ?? .system
        menuBarEnabled = defaults.bool(forKey: Self.menuBarEnabledKey)
        menuBarDisplayMode = MenuBarDisplayMode(rawValue: defaults.string(forKey: Self.menuBarModeKey) ?? "") ?? .graphics
        menuBarRefreshInterval = MenuBarRefreshInterval(rawValue: defaults.integer(forKey: Self.menuBarIntervalKey)) ?? .two
        hideDockIcon = defaults.bool(forKey: Self.hideDockIconKey)
        processCPUDisplay = ProcessCPUDisplayMode(rawValue: defaults.string(forKey: Self.processCPUDisplayKey) ?? "") ?? .wholeMachine
        let storedGraphics = (defaults.array(forKey: Self.menuBarGraphicsKey) as? [String])?.compactMap(MenuBarMetric.init(rawValue:))
        menuBarGraphicsSlots = Self.normalizedSlots(storedGraphics, count: Self.menuBarGraphicsSlotCount, fallback: [.cpu, .gpu, .network])
        let storedText = (defaults.array(forKey: Self.menuBarTextKey) as? [String])?.compactMap(MenuBarMetric.init(rawValue:))
        menuBarTextSlots = Self.normalizedSlots(storedText, count: Self.menuBarTextSlotCount, fallback: [.cpu, .network])
        if let storedPage = defaults.string(forKey: Self.pageKey), let restored = SidebarPage(rawValue: storedPage) {
            page = restored
        }
        L10n.setLanguage(language)
        appearance.apply()

        helper.onSnapshot = { [weak self] snapshot in
            self?.ingest(snapshot)
        }
        helper.onBecameEnabled = { [weak self] in
            self?.reconcileSampling()
        }
    }

    var isRunning: Bool { helper.samplingState == .running }
    var serviceState: HelperConnection.ServiceState { helper.serviceState }

    var shouldSample: Bool {
        !isManuallyPaused && (isWindowVisible || menuBarEnabled)
    }

    func toggleSamplingPaused() {
        isManuallyPaused.toggle()
        reconcileSampling()
    }

    /// Effective sampling interval: the menu bar indicator can ask for a faster refresh than the selected rate.
    var effectiveSampleIntervalMilliseconds: Int {
        let base = sampleRate.rawValue
        guard menuBarEnabled else { return base }
        return min(base, menuBarRefreshInterval.rawValue * 1000)
    }

    var temperatureC: Double? { latest?.temperatureC }
    var fanRPM: Double? { latest?.fanRPM }

    /// Whether the menu bar indicator should keep the app as a menu-bar-only accessory app while the main
    /// window is closed.
    var wantsMenuBarOnly: Bool { menuBarEnabled && hideDockIcon }
    /// Whether the main window is currently open (visible or minimized). Used to keep the Dock icon in
    /// sync with the main window while `wantsMenuBarOnly` is on.
    private(set) var isMainWindowOpen = false

    /// Whether the Dock icon should be hidden right now.
    var shouldHideDockIcon: Bool { wantsMenuBarOnly && !isMainWindowOpen }

    func setMainWindowOpen(_ open: Bool) {
        isMainWindowOpen = open
        applyDockIconPolicy()
    }

    private func applyDockIconPolicy() {
        let policy: NSApplication.ActivationPolicy = shouldHideDockIcon ? .accessory : .regular
        let app = NSApplication.shared
        if app.activationPolicy() != policy {
            app.setActivationPolicy(policy)
        }
    }

    private static func normalizedSlots(_ stored: [MenuBarMetric]?, count: Int, fallback: [MenuBarMetric]) -> [MenuBarMetric] {
        var slots = Array((stored ?? fallback).prefix(count))
        while slots.count < count { slots.append(.none) }
        return slots
    }

    // MARK: Lifecycle

    /// Called once at launch.
    func activate() {
        applyDockIconPolicy()
        helper.refreshServiceState()
        helper.beginMonitoring()
        switch helper.serviceState {
        case .notRegistered, .unavailable:
            // Register on first launch so the user only has to approve it once in System Settings.
            helper.register()
        default:
            break
        }
        // When the app is launched behind another window the window starts out occluded. Only start
        // sampling right away if it should run regardless of visibility; otherwise the app delegate's
        // launch probe reports the real visibility a moment later and reconcileSampling() takes over.
        if menuBarEnabled {
            reconcileSampling()
        }
    }

    func windowVisibilityChanged(_ visible: Bool, force: Bool = false) {
        guard force || isWindowVisible != visible else { return }
        if visible { isManuallyPaused = false }
        if isWindowVisible != visible {
            log.info("window visibility: \(self.isWindowVisible, privacy: .public) -> \(visible, privacy: .public)")
        }
        isWindowVisible = visible
        reconcileSampling()
    }

    func reconcileSampling() {
        guard helper.serviceState == .enabled else {
            if isRunning { helper.stopSampling() }
            return
        }
        if shouldSample {
            helper.startSampling(intervalMilliseconds: effectiveSampleIntervalMilliseconds)
        } else if helper.samplingState != .idle {
            // Also cancels a start that is still in flight, so hiding the window mid-launch never
            // leaves powermetrics running.
            helper.stopSampling()
        }
    }

    /// Called from the app delegate when the app is about to terminate.
    func terminate() {
        helper.shutdownBlocking()
    }

    // MARK: Settings

    func setSampleRate(_ rate: SampleRate) {
        guard rate != sampleRate else { return }
        sampleRate = rate
        UserDefaults.standard.set(rate.rawValue, forKey: Self.rateKey)
        if shouldSample, helper.serviceState == .enabled {
            helper.startSampling(intervalMilliseconds: effectiveSampleIntervalMilliseconds)
        }
    }

    func setMenuBarEnabled(_ enabled: Bool) {
        guard enabled != menuBarEnabled else { return }
        menuBarEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.menuBarEnabledKey)
        applyDockIconPolicy()
        reconcileSampling()
    }

    func setHideDockIcon(_ hide: Bool) {
        guard hide != hideDockIcon else { return }
        hideDockIcon = hide
        UserDefaults.standard.set(hide, forKey: Self.hideDockIconKey)
        if hide {
            // Deliberately do not change the activation policy here: checking the option only takes
            // effect the next time the user closes the main window.
        } else {
            // Turning the option off restores the Dock icon right away.
            applyDockIconPolicy()
        }
    }

    func setProcessCPUDisplay(_ mode: ProcessCPUDisplayMode) {
        guard mode != processCPUDisplay else { return }
        processCPUDisplay = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.processCPUDisplayKey)
    }

    func setMenuBarDisplayMode(_ mode: MenuBarDisplayMode) {
        guard mode != menuBarDisplayMode else { return }
        menuBarDisplayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.menuBarModeKey)
    }

    func setMenuBarRefreshInterval(_ interval: MenuBarRefreshInterval) {
        guard interval != menuBarRefreshInterval else { return }
        menuBarRefreshInterval = interval
        UserDefaults.standard.set(interval.rawValue, forKey: Self.menuBarIntervalKey)
        if shouldSample, helper.serviceState == .enabled {
            helper.startSampling(intervalMilliseconds: effectiveSampleIntervalMilliseconds)
        }
    }

    func setMenuBarSlot(_ slot: Int, metric: MenuBarMetric, for mode: MenuBarDisplayMode) {
        switch mode {
        case .graphics:
            guard menuBarGraphicsSlots.indices.contains(slot), menuBarGraphicsSlots[slot] != metric else { return }
            menuBarGraphicsSlots[slot] = metric
            UserDefaults.standard.set(menuBarGraphicsSlots.map(\.rawValue), forKey: Self.menuBarGraphicsKey)
        case .text:
            guard menuBarTextSlots.indices.contains(slot), menuBarTextSlots[slot] != metric else { return }
            menuBarTextSlots[slot] = metric
            UserDefaults.standard.set(menuBarTextSlots.map(\.rawValue), forKey: Self.menuBarTextKey)
        }
    }

    func setHistoryWindow(_ window: HistoryWindow) {
        guard window != selectedRange else { return }
        selectedRange = window
        UserDefaults.standard.set(window.rawValue, forKey: Self.rangeKey)
    }

    func setAppearance(_ mode: AppearanceMode) {
        guard mode != appearance else { return }
        appearance = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.appearanceKey)
        mode.apply()
    }

    func setLanguage(_ newLanguage: AppLanguage) {
        guard newLanguage != language else { return }
        language = newLanguage
        UserDefaults.standard.set(newLanguage.rawValue, forKey: Self.languageKey)
        L10n.setLanguage(newLanguage)
        languageRevision &+= 1
    }

    func registerService() {
        helper.register()
        reconcileSampling()
    }

    func unregisterService() {
        helper.unregister()
    }

    func openLoginItemsSettings() {
        helper.openLoginItemsSettings()
    }

    // MARK: Data

    private func ingest(_ snapshot: PerformanceSnapshot) {
        latest = snapshot
        if page == .battery, snapshot.power.battery == nil {
            page = .overview
        }
        let coreCount = snapshot.power.clusters.reduce(0) { $0 + $1.cores.count }
        // powermetrics reports `kern_osversion`, which is the build number (e.g. 26C62), not the
        // marketing version, so keep the product version read from sysctl.
        machine = MachineInfo(
            model: snapshot.power.hwModel ?? machine.model,
            osVersion: machine.osVersion,
            totalMemory: snapshot.memory?.total ?? machine.totalMemory,
            logicalCPUs: coreCount > 0 ? coreCount : machine.logicalCPUs,
            pageSize: machine.pageSize
        )
        hasReceivedSample = true
        history.append(MetricPoint(snapshot: snapshot))
        publish()
    }

    /// Coalesces UI refreshes so a fast sample rate never drives more than a few redraws per second.
    private func publish() {
        let now = Date()
        uiTick += 1
        if now.timeIntervalSince(lastPublishedAt) >= 0.25 || uiTick == 1 {
            lastPublishedAt = now
            objectWillChange.send()
        }
    }

    func points(now: Date = Date()) -> [MetricPoint] {
        history.visible(now: now, window: selectedRange.seconds)
    }
}
