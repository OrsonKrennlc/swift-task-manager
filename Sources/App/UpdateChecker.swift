import AppKit
import Foundation
import SwiftUI
import TaskManagerCore
import TaskManagerSupport

enum UpdateCheckInterval: Int, CaseIterable, Identifiable {
    case daily = 86_400
    case weekly = 604_800

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .daily: L10n.t("每天")
        case .weekly: L10n.t("每周")
        }
    }
}

enum UpdateCheckTrigger {
    case settings
    case menu
    case automatic
}

/// Checks the latest published GitHub release and compares its tag with the running app version.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate(String)
        case updateAvailable(version: String, url: URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var autoCheckEnabled: Bool
    @Published private(set) var checkInterval: UpdateCheckInterval
    let currentVersion: String

    private let defaults: UserDefaults
    private let session: URLSession
    private var timerTask: Task<Void, Never>?

    private static let autoCheckKey = "automaticUpdateCheckEnabled"
    private static let checkIntervalKey = "updateCheckInterval"
    private static let lastAttemptKey = "lastUpdateCheckAttempt"
    private static let notifiedVersionKey = "lastNotifiedUpdateVersion"
    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/OrsonKrennlc/swift-task-manager/releases/latest")!

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlURL: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }

    private enum UpdateError: Error {
        case badResponse
        case httpStatus(Int)
        case decoding
        case invalidVersion(String)
    }

    init(defaults: UserDefaults = .standard, currentVersion: String? = nil, session: URLSession = .shared) {
        self.defaults = defaults
        self.session = session
        let bundleVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        self.currentVersion = currentVersion ?? bundleVersion ?? "0.0.0"
        if defaults.object(forKey: Self.autoCheckKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: Self.autoCheckKey)
        }
        self.checkInterval = UpdateCheckInterval(rawValue: defaults.integer(forKey: Self.checkIntervalKey)) ?? .daily
    }

    var isChecking: Bool {
        if case .checking = state { return true }
        return false
    }

    func startAutomaticChecks() {
        guard timerTask == nil else { return }
        timerTask = Task { [weak self] in
            await self?.performAutoCheckIfDue()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 60 * 1_000_000_000)
                if Task.isCancelled { break }
                await self?.performAutoCheckIfDue()
            }
        }
    }

    func checkForUpdates(trigger: UpdateCheckTrigger = .settings) {
        guard !isChecking else { return }
        Task { [weak self] in
            await self?.performCheck(trigger: trigger)
        }
    }

    func setAutoCheckEnabled(_ enabled: Bool) {
        guard enabled != autoCheckEnabled else { return }
        autoCheckEnabled = enabled
        defaults.set(enabled, forKey: Self.autoCheckKey)
        if enabled {
            Task { [weak self] in await self?.performAutoCheckIfDue() }
        }
    }

    func setCheckInterval(_ interval: UpdateCheckInterval) {
        guard interval != checkInterval else { return }
        checkInterval = interval
        defaults.set(interval.rawValue, forKey: Self.checkIntervalKey)
    }

    private func performAutoCheckIfDue() async {
        guard autoCheckEnabled, !isChecking else { return }
        let lastAttempt = defaults.object(forKey: Self.lastAttemptKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastAttempt) >= checkInterval.seconds else { return }
        await performCheck(trigger: .automatic)
    }

    private func performCheck(trigger: UpdateCheckTrigger) async {
        state = .checking
        do {
            let release = try await fetchLatestRelease()
            guard let latest = SemanticVersion(release.tagName) else {
                throw UpdateError.invalidVersion(release.tagName)
            }
            let current = SemanticVersion(currentVersion) ?? SemanticVersion("0.0.0")!
            defaults.set(Date(), forKey: Self.lastAttemptKey)
            if latest > current {
                state = .updateAvailable(version: release.tagName, url: release.htmlURL)
                presentUpdateAlertIfNeeded(trigger: trigger, release: release)
            } else {
                state = .upToDate(release.tagName)
                if trigger == .menu {
                    presentUpToDateAlert()
                }
            }
        } catch {
            defaults.set(Date(), forKey: Self.lastAttemptKey)
            let message = errorMessage(for: error)
            state = .failed(message)
            if trigger == .menu {
                presentFailureAlert(message: message)
            }
        }
    }

    private func fetchLatestRelease() async throws -> GitHubRelease {
        var request = URLRequest(url: Self.latestReleaseURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TaskManager/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.badResponse }
        guard http.statusCode == 200 else { throw UpdateError.httpStatus(http.statusCode) }
        guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
            throw UpdateError.decoding
        }
        return release
    }

    private func errorMessage(for error: Error) -> String {
        switch error {
        case UpdateError.httpStatus(let code):
            return L10n.f("GitHub 返回 HTTP %@。", ["\(code)"])
        case UpdateError.badResponse, UpdateError.decoding:
            return L10n.t("返回的数据格式无法识别。")
        case UpdateError.invalidVersion(let tag):
            return L10n.f("无法解析版本号 %@。", [tag])
        default:
            return L10n.t("无法连接 GitHub 检查更新。")
        }
    }

    private func presentUpdateAlertIfNeeded(trigger: UpdateCheckTrigger, release: GitHubRelease) {
        if trigger == .settings { return }
        if trigger == .automatic {
            let notified = defaults.string(forKey: Self.notifiedVersionKey)
            guard notified != release.tagName else { return }
            defaults.set(release.tagName, forKey: Self.notifiedVersionKey)
        }
        let alert = NSAlert()
        alert.messageText = L10n.f("发现新版本 %@", [release.tagName])
        alert.informativeText = L10n.f("当前版本 %@，最新版本 %@。", [currentVersion, release.tagName])
        alert.addButton(withTitle: L10n.t("前往下载"))
        alert.addButton(withTitle: L10n.t("稍后"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    private func presentUpToDateAlert() {
        let alert = NSAlert()
        alert.messageText = L10n.t("已是最新版本")
        alert.informativeText = L10n.f("当前版本 %@ 已是最新版本。", [currentVersion])
        alert.addButton(withTitle: L10n.t("好"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func presentFailureAlert(message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.t("检查更新失败")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("好"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
