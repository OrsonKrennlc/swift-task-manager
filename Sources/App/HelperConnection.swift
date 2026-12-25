import Foundation
import ServiceManagement
import TaskManagerCore
import os

private let log = Logger(subsystem: HelperConstants.appBundleIdentifier, category: "helper")

/// App-side owner of the privileged helper: registration, connection, and snapshot delivery.
@MainActor
final class HelperConnection: NSObject, ObservableObject {
    enum ServiceState: Equatable {
        case notRegistered
        case requiresApproval
        case enabled
        case unavailable(LocalizedText)
    }

    enum SamplingState: Equatable {
        case idle
        case starting
        case running
        case failed(LocalizedText)
    }

    @Published private(set) var serviceState: ServiceState = .notRegistered
    @Published private(set) var samplingState: SamplingState = .idle
    @Published private(set) var lastSnapshot: PerformanceSnapshot?
    @Published private(set) var lastError: LocalizedText?
    @Published private(set) var processSnapshot: ProcessSnapshot?
    /// True when the connected helper predates v0.3 and cannot enumerate processes.
    @Published private(set) var processStreamingUnsupported = false

    /// Called on the main actor for every snapshot received from the helper.
    var onSnapshot: ((PerformanceSnapshot) -> Void)?
    /// Called on the main actor when the daemon becomes enabled without an explicit in-app action.
    var onBecameEnabled: (() -> Void)?

    private var connection: NSXPCConnection?
    private var desiredInterval: Int?
    private var wantsRunning = false
    private var watchdog: Timer?
    private var samplingAttemptAt = Date.distantPast
    private var retriedStaleConnection = false
    private var processStreamingInterval: Int?
    private var appliedProcessStreaming: (connection: ObjectIdentifier, interval: Int)?
    private static let helperVersionKey = "registeredHelperVersion"

    // MARK: Registration

    private var service: SMAppService {
        SMAppService.daemon(plistName: HelperConstants.daemonPlistName)
    }

    func refreshServiceState() {
        let status = service.status
        if status == .enabled {
            reRegisterIfHelperChanged()
        }
        let newState: ServiceState
        switch status {
        case .enabled:
            newState = .enabled
        case .requiresApproval:
            newState = .requiresApproval
        case .notRegistered:
            newState = .notRegistered
        case .notFound:
            newState = .unavailable(LocalizedText(key: "系统尚未识别后台服务。如果刚完成注册，请稍候片刻；若持续出现，请重新安装应用。"))
        @unknown default:
            newState = .unavailable(LocalizedText(key: "未知的后台服务状态（%@）。", arguments: ["\(status.rawValue)"]))
        }
        if newState != serviceState {
            log.info("service state: \(String(describing: self.serviceState), privacy: .public) -> \(String(describing: newState), privacy: .public) (raw \(status.rawValue))")
            serviceState = newState
        }
    }

    /// Registers the launch daemon with launchd. The system may then ask the user to approve it in
    /// System Settings > General > Login Items & Extensions.
    func register() {
        refreshServiceState()
        if service.status == .enabled { return }
        do {
            try service.register()
            lastError = nil
            UserDefaults.standard.set(HelperConstants.helperVersion, forKey: Self.helperVersionKey)
        } catch {
            let nsError = error as NSError
            log.error("SMAppService register failed: \(nsError.domain, privacy: .public) \(nsError.code) \(nsError.localizedDescription, privacy: .public)")
            lastError = describe(registrationError: nsError)
        }
        refreshServiceState()
    }

    func unregister() {
        stopSampling()
        do {
            try service.unregister()
            lastError = nil
            UserDefaults.standard.removeObject(forKey: Self.helperVersionKey)
        } catch {
            let nsError = error as NSError
            log.error("unregister failed: \(nsError.domain) \(nsError.code) \(nsError.localizedDescription, privacy: .public)")
            lastError = LocalizedText(key: "移除后台服务失败：%@", arguments: [nsError.localizedDescription])
        }
        refreshServiceState()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func describe(registrationError error: NSError) -> LocalizedText {
        switch error.code {
        case 1: return LocalizedText(key: "后台服务需要管理员批准。请在“系统设置 › 通用 › 登录项与扩展”中允许 TaskManager。")
        case 3: return LocalizedText(key: "当前 App 的代码签名无效，无法注册后台服务。请使用已签名的构建。")
        case 10: return LocalizedText(key: "后台服务已注册。")
        case 11: return LocalizedText(key: "当前用户或系统设置拒绝启用后台服务。请在“登录项与扩展”中允许。")
        default: return LocalizedText(key: "注册后台服务失败：%@（%@）", arguments: [error.localizedDescription, "\(error.code)"])
        }
    }

    /// The helper binary is rebuilt with every release. With ad-hoc signing launchd rejects the old
    /// registration once the binary changes (LWCR), so re-register it once so the system can ask for
    /// approval again instead of silently failing to launch.
    private func reRegisterIfHelperChanged() {
        let defaults = UserDefaults.standard
        // No recorded version means the registration predates version tracking (an older build), so the
        // binary on disk has changed too: re-register once as well.
        let recorded = defaults.string(forKey: Self.helperVersionKey) ?? "unknown"
        guard recorded != HelperConstants.helperVersion else { return }
        log.info("helper changed \(recorded, privacy: .public) -> \(HelperConstants.helperVersion, privacy: .public); re-registering")
        defaults.set(HelperConstants.helperVersion, forKey: Self.helperVersionKey)
        stopSampling()
        do {
            try service.unregister()
        } catch {
            log.info("unregister during helper update failed: \(error.localizedDescription, privacy: .public)")
        }
        // smd finishes the unregister asynchronously; registering in the same run loop turn fails with
        // EPERM ("Operation not permitted") and leaves the app stuck without a registration. Wait for the
        // removal to settle, then register the new helper once so the system can ask for approval.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self else { return }
            do {
                try self.service.register()
                self.lastError = nil
                log.info("re-registered helper for \(HelperConstants.helperVersion, privacy: .public)")
            } catch {
                let nsError = error as NSError
                log.error("re-register after helper update failed: \(nsError.domain, privacy: .public) \(nsError.code) \(nsError.localizedDescription, privacy: .public)")
                self.lastError = self.describe(registrationError: nsError)
            }
            self.refreshServiceState()
        }
    }

    // MARK: Sampling

    func startSampling(intervalMilliseconds: Int) {
        wantsRunning = true
        desiredInterval = intervalMilliseconds
        refreshServiceState()
        guard serviceState == .enabled else {
            samplingState = .idle
            return
        }
        samplingAttemptAt = Date()
        let connection = ensureConnection()
        samplingState = .starting
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            let nsError = error as NSError
            Task { @MainActor in
                self?.handleConnectionError(nsError, from: connection)
            }
        } as? TaskManagerHelperProtocol
        guard let proxy else {
            samplingState = .failed(LocalizedText(key: "无法连接到后台服务。"))
            return
        }
        proxy.startSampling(intervalMilliseconds: intervalMilliseconds) { [weak self] (error: NSError?) in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    let code = HelperError(rawValue: error.code)
                    switch code {
                    case .invalidInterval:
                        self.samplingState = .failed(LocalizedText(key: "采样间隔超出支持范围。"))
                    case .failedToLaunch:
                        self.samplingState = .failed(LocalizedText(key: "无法启动 powermetrics。请确认系统工具可用。"))
                    default:
                        self.samplingState = .failed(LocalizedText(key: "后台服务错误：%@", arguments: [error.localizedDescription]))
                    }
                    log.error("startSampling failed code=\(error.code) \(error.localizedDescription, privacy: .public)")
                } else if self.wantsRunning {
                    // `retriedStaleConnection` is cleared only when a snapshot arrives, so a helper that keeps
                    // dying before it delivers data ends in the failed state instead of a reconnect loop.
                    self.samplingState = .running
                }
            }
        }
    }

    func stopSampling() {
        wantsRunning = false
        samplingState = .idle
        retriedStaleConnection = false
        guard let connection else { return }
        // Keep the connection open: the helper kills powermetrics right away but stays up briefly so a window
        // that is shown again within launchd's respawn throttle reuses it instead of waiting for a respawn.
        // The helper exits on its own after the grace period, and the invalidation handler then clears
        // `connection` (without surfacing an error, because `wantsRunning` is false).
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? TaskManagerHelperProtocol
        proxy?.stopSampling {}
    }

    // MARK: Processes

    /// Starts process snapshot pushes at `intervalMilliseconds`. The helper streams snapshots on its own timer
    /// while the process page is open; stopping sampling does not stop the stream until this is called.
    func startProcessStreaming(intervalMilliseconds: Int) {
        processStreamingInterval = max(250, intervalMilliseconds)
        applyProcessStreaming()
    }

    func stopProcessStreaming() {
        let hadDesired = processStreamingInterval != nil
        let hadApplied = appliedProcessStreaming != nil
        processStreamingInterval = nil
        appliedProcessStreaming = nil
        guard hadDesired || hadApplied, let connection else { return }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? TaskManagerHelperProtocol
        proxy?.setProcessStreaming(enabled: false, intervalMilliseconds: 0) { _ in }
    }

    private func applyProcessStreaming() {
        guard serviceState == .enabled, let interval = processStreamingInterval else { return }
        if let snapshot = lastSnapshot, snapshot.helperProtocolVersion == nil {
            if !processStreamingUnsupported {
                processStreamingUnsupported = true
                log.info("helper predates process streaming; disabling the process list")
            }
            return
        }
        processStreamingUnsupported = false
        let connection = ensureConnection()
        let id = ObjectIdentifier(connection)
        if let applied = appliedProcessStreaming, applied.connection == id, applied.interval == interval { return }
        appliedProcessStreaming = (id, interval)
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] error in
            let nsError = error as NSError
            Task { @MainActor in
                self?.appliedProcessStreaming = nil
                log.error("process streaming error: \(nsError.localizedDescription, privacy: .public)")
            }
        }) as? TaskManagerHelperProtocol else {
            appliedProcessStreaming = nil
            return
        }
        proxy.setProcessStreaming(enabled: true, intervalMilliseconds: interval) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    log.error("setProcessStreaming failed: \(error.localizedDescription, privacy: .public)")
                    self.appliedProcessStreaming = nil
                }
            }
        }
    }

    func fetchProcessDetails(pid: Int32, completion: @escaping (ProcessDetails?) -> Void) {
        guard serviceState == .enabled else {
            completion(nil)
            return
        }
        let connection = ensureConnection()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            Task { @MainActor in completion(nil) }
        }) as? TaskManagerHelperProtocol else {
            completion(nil)
            return
        }
        proxy.processDetails(pid: Int(pid)) { data in
            let details = data.flatMap(XPCCoding.decodeProcessDetails)
            Task { @MainActor in completion(details) }
        }
    }

    func terminateProcess(pid: Int32, completion: @escaping (ProcessTerminationResponse) -> Void) {
        guard serviceState == .enabled else {
            completion(ProcessTerminationResponse(outcome: .notPermitted))
            return
        }
        let connection = ensureConnection()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            Task { @MainActor in completion(ProcessTerminationResponse(outcome: .failed)) }
        }) as? TaskManagerHelperProtocol else {
            completion(ProcessTerminationResponse(outcome: .failed))
            return
        }
        proxy.terminateProcess(pid: Int(pid)) { data in
            let response = data.flatMap(XPCCoding.decodeTerminationResponse)
                ?? ProcessTerminationResponse(outcome: .failed)
            Task { @MainActor in completion(response) }
        }
    }

    /// Called when the app terminates. Waits briefly so the helper receives the stop and powermetrics is reaped.
    func shutdownBlocking() {
        wantsRunning = false
        processStreamingInterval = nil
        appliedProcessStreaming = nil
        stopWatchdog()
        guard let connection else { return }
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? TaskManagerHelperProtocol
        let semaphore = DispatchSemaphore(value: 0)
        proxy?.stopSampling { semaphore.signal() }
        _ = semaphore.wait(timeout: .now() + 1.0)
        connection.invalidate()
        self.connection = nil
    }

    // MARK: Recovery

    /// Polls while the app is running so transitions the user makes outside the app (approval in System
    /// Settings, launchd still bootstrapping, a helper that died) recover without a relaunch.
    func beginMonitoring() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }

    private func tick() {
        let before = serviceState
        refreshServiceState()
        if serviceState == .enabled, before != .enabled {
            // Approved while the app was open: resume whatever the app wanted to be doing.
            if wantsRunning, let interval = desiredInterval {
                startSampling(intervalMilliseconds: interval)
            }
            onBecameEnabled?()
            return
        }
        if before == .enabled, serviceState != .enabled, wantsRunning {
            // The user revoked the daemon in System Settings while the app was open.
            stopSampling()
            return
        }
        guard wantsRunning, serviceState == .enabled, samplingState == .starting else { return }
        // launchd may defer a respawn (throttle) or still be resolving the job, in which case the start request
        // waits in the connection's queue. Re-send it every couple of seconds so the UI never sits on
        // "starting" forever if a request was lost; each send refreshes `samplingAttemptAt`.
        let elapsed = Date().timeIntervalSince(samplingAttemptAt)
        if elapsed > 2.5, let interval = desiredInterval {
            log.info("sampling did not start within 2.5 s; retrying")
            startSampling(intervalMilliseconds: interval)
        }
    }

    private func ensureConnection() -> NSXPCConnection {
        if let connection { return connection }
        let connection = NSXPCConnection(machServiceName: HelperConstants.machServiceName, options: .privileged)
        connection.remoteObjectInterface = XPCCoding.interface
        connection.exportedInterface = XPCCoding.interface
        connection.exportedObject = self
        connection.interruptionHandler = { [weak self, weak connection] in
            Task { @MainActor in
                guard let connection else { return }
                self?.handleConnectionLost(LocalizedText(key: "与后台服务的连接已中断。"), from: connection)
            }
        }
        connection.invalidationHandler = { [weak self, weak connection] in
            Task { @MainActor in
                guard let connection else { return }
                self?.handleConnectionLost(LocalizedText(key: "与后台服务的连接已关闭。"), from: connection)
            }
        }
        connection.activate()
        self.connection = connection
        return connection
    }

    private func handleConnectionError(_ error: NSError, from failed: NSXPCConnection) {
        // Ignore errors from a connection that has already been replaced by a newer attempt.
        guard failed === connection else { return }
        log.error("XPC error: \(error.localizedDescription, privacy: .public)")
        // Drop the connection that failed so the next attempt starts from a fresh bootstrap lookup.
        failed.invalidationHandler = nil
        failed.interruptionHandler = nil
        failed.invalidate()
        connection = nil
        appliedProcessStreaming = nil
        guard wantsRunning else { return }
        // The cached connection may point at a helper that already exited after an idle stop. While sampling is
        // wanted, reconnect once from scratch before reporting a failure.
        if samplingState == .starting || samplingState == .running, !retriedStaleConnection, let interval = desiredInterval {
            retriedStaleConnection = true
            log.info("reconnecting after stale XPC connection")
            startSampling(intervalMilliseconds: interval)
            return
        }
        samplingState = .failed(LocalizedText(key: "无法与后台服务通信：%@", arguments: [error.localizedDescription]))
    }

    private func handleConnectionLost(_ reason: LocalizedText, from lost: NSXPCConnection) {
        guard lost === connection else { return }
        connection = nil
        appliedProcessStreaming = nil
        guard wantsRunning else { return }
        // The helper exited (or was killed) while sampling was wanted; reconnect once from scratch. The flag is
        // cleared again once a snapshot arrives, so a helper that keeps dying ends in the failed state instead
        // of a reconnect loop.
        if samplingState == .starting || samplingState == .running, !retriedStaleConnection, let interval = desiredInterval {
            retriedStaleConnection = true
            log.info("reconnecting after helper connection was lost")
            startSampling(intervalMilliseconds: interval)
            return
        }
        samplingState = .failed(reason)
    }

    private func handleSnapshotData(_ data: Data) {
        guard let snapshot = XPCCoding.decode(data) else {
            log.error("failed to decode snapshot")
            return
        }
        retriedStaleConnection = false
        lastSnapshot = snapshot
        if snapshot.helperProtocolVersion != nil {
            processStreamingUnsupported = false
        }
        if processStreamingInterval != nil {
            applyProcessStreaming()
        }
        onSnapshot?(snapshot)
    }

    private func handleProcessSnapshotData(_ data: Data) {
        guard let snapshot = XPCCoding.decodeProcessSnapshot(data) else {
            log.error("failed to decode process snapshot")
            return
        }
        processSnapshot = snapshot
    }
}

extension HelperConnection: TaskManagerHelperProtocol {
    nonisolated func startSampling(intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void) {
        // App never receives start requests.
    }

    nonisolated func stopSampling(reply: @escaping () -> Void) {
        // App never receives stop requests.
    }

    nonisolated func snapshot(_ data: Data) {
        Task { @MainActor [weak self] in
            self?.handleSnapshotData(data)
        }
    }

    nonisolated func setProcessStreaming(enabled: Bool, intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void) {
        // App never receives streaming requests.
    }

    nonisolated func processSnapshot(_ data: Data) {
        Task { @MainActor [weak self] in
            self?.handleProcessSnapshotData(data)
        }
    }

    nonisolated func processDetails(pid: Int, reply: @escaping (Data?) -> Void) {
        // App never receives detail requests.
    }

    nonisolated func terminateProcess(pid: Int, reply: @escaping (Data?) -> Void) {
        // App never receives termination requests.
    }
}
