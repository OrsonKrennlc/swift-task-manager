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
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .cpu: "cpu"
        case .gpu: "sparkles.rectangle.stack"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        case .power: "bolt"
        case .battery: "battery.75percent"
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

/// Single source of truth for the UI. Owns the helper connection, the latest snapshot, and bounded history.
@MainActor
final class MonitorModel: ObservableObject {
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
    @Published private(set) var keepSamplingInBackground: Bool
    @Published private(set) var appearance: AppearanceMode
    @Published private(set) var language: AppLanguage
    /// Bumped whenever the interface language changes so views re-read every localized string.
    @Published private(set) var languageRevision = 0
    @Published var isWindowVisible = true
    @Published private(set) var machine: MachineInfo = MemoryReader.machineInfo()
    private(set) var hasReceivedSample = false

    let helper = HelperConnection()

    private var uiTick = 0
    private var lastPublishedAt = Date.distantPast

    private static let rateKey = "sampleRateMilliseconds"
    private static let rangeKey = "historyWindowSeconds"
    private static let backgroundKey = "keepSamplingInBackground"
    private static let pageKey = "selectedPage"
    private static let appearanceKey = "appearanceMode"
    private static let languageKey = "interfaceLanguage"

    init() {
        let defaults = UserDefaults.standard
        let storedRate = defaults.integer(forKey: Self.rateKey)
        sampleRate = SampleRate(rawValue: storedRate) ?? .normal
        let storedRange = defaults.integer(forKey: Self.rangeKey)
        selectedRange = HistoryWindow(rawValue: storedRange) ?? .fiveMinutes
        keepSamplingInBackground = defaults.bool(forKey: Self.backgroundKey)
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Self.appearanceKey) ?? "") ?? .system
        language = AppLanguage(rawValue: defaults.string(forKey: Self.languageKey) ?? "") ?? .system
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
        isWindowVisible || keepSamplingInBackground
    }

    // MARK: Lifecycle

    /// Called once at launch.
    func activate() {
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
        if keepSamplingInBackground {
            reconcileSampling()
        }
    }

    func windowVisibilityChanged(_ visible: Bool, force: Bool = false) {
        guard force || isWindowVisible != visible else { return }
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
            helper.startSampling(intervalMilliseconds: sampleRate.rawValue)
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
            helper.startSampling(intervalMilliseconds: rate.rawValue)
        }
    }

    func setHistoryWindow(_ window: HistoryWindow) {
        guard window != selectedRange else { return }
        selectedRange = window
        UserDefaults.standard.set(window.rawValue, forKey: Self.rangeKey)
    }

    func setKeepSamplingInBackground(_ keep: Bool) {
        guard keep != keepSamplingInBackground else { return }
        keepSamplingInBackground = keep
        UserDefaults.standard.set(keep, forKey: Self.backgroundKey)
        reconcileSampling()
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
