import Foundation
import Security
import os
import TaskManagerCore

private let log = Logger(subsystem: "com.m1.TaskManager.helper", category: "service")

/// The XPC object exported by the helper. One instance per connecting app; sampling is shared by the helper.
final class HelperService: NSObject, TaskManagerHelperProtocol {
    /// launchd throttles respawning an on-demand job that exited within its minimum runtime (10 s for jobs
    /// submitted by SMAppService). After a stop the helper therefore stays alive, idle, until it has been up
    /// long enough to exit cleanly; a client that comes back in that window reuses the running helper.
    private static let minimumUptimeBeforeIdleExit: TimeInterval = 10.5
    private static let launchedAt = Date()
    private static let idleExitLock = NSLock()
    private static var idleExit: DispatchWorkItem?

    static func cancelScheduledExit() {
        idleExitLock.lock()
        let pending = idleExit
        idleExit = nil
        idleExitLock.unlock()
        pending?.cancel()
    }

    private static func scheduleIdleExit() {
        let remaining = minimumUptimeBeforeIdleExit - Date().timeIntervalSince(launchedAt)
        let delay = max(0.5, remaining)
        let work = DispatchWorkItem {
            log.info("idle; exiting")
            exit(EXIT_SUCCESS)
        }
        idleExitLock.lock()
        idleExit?.cancel()
        idleExit = work
        idleExitLock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private let lock = NSLock()
    private var client: NSXPCConnection?
    private var process: PowermetricsProcess?
    private var intervalMilliseconds = 0
    private var sequence: UInt64 = 0
    private let smc = SMCTemperature()
    private let clientPID: Int32

    /// Process enumeration state is owned by `processQueue`: the sampler keeps per-process CPU baselines
    /// between snapshots, and the timer fires there.
    private let processQueue = DispatchQueue(label: "com.m1.TaskManager.helper.processes", qos: .utility)
    private var processSampler = ProcessSampler()
    private var processTimer: DispatchSourceTimer?
    private var processStreaming = false

    init(client: NSXPCConnection) {
        self.client = client
        self.clientPID = client.processIdentifier
    }

    // MARK: TaskManagerHelperProtocol

    func startSampling(intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void) {
        guard (250...10_000).contains(intervalMilliseconds) else {
            reply(XPCCoding.error(.invalidInterval))
            return
        }
        Self.cancelScheduledExit()

        lock.lock()
        if process != nil, self.intervalMilliseconds == intervalMilliseconds {
            lock.unlock()
            reply(nil)
            return
        }
        // powermetrics cannot be retimed in place; stop the old one before starting a fresh process at the new rate.
        let previous = process
        process = nil
        lock.unlock()
        previous?.stopAndWait()

        let configuration = PowermetricsProcess.Configuration(sampleIntervalMilliseconds: intervalMilliseconds)
        let runner = PowermetricsProcess(configuration: configuration) { [weak self] event in
            self?.handle(event)
        }
        do {
            try runner.start()
        } catch {
            log.error("failed to launch powermetrics: \(error.localizedDescription, privacy: .public)")
            reply(XPCCoding.error(.failedToLaunch))
            return
        }

        lock.lock()
        process = runner
        self.intervalMilliseconds = intervalMilliseconds
        sequence = 0
        lock.unlock()
        log.info("sampling started at \(intervalMilliseconds) ms")
        reply(nil)
    }

    func stopSampling(reply: @escaping () -> Void) {
        stopAndExit(reply: reply)
    }

    func snapshot(_ data: Data) {
        // Helper never receives snapshots from the app.
    }

    func setProcessStreaming(enabled: Bool, intervalMilliseconds: Int, reply: @escaping (NSError?) -> Void) {
        guard !enabled || (250...10_000).contains(intervalMilliseconds) else {
            reply(XPCCoding.error(.invalidInterval))
            return
        }
        Self.cancelScheduledExit()
        processQueue.async { [weak self] in
            self?.updateProcessStreaming(enabled: enabled, intervalMilliseconds: intervalMilliseconds)
        }
        reply(nil)
    }

    func processSnapshot(_ data: Data) {
        // Helper never receives process snapshots from the app.
    }

    func processDetails(pid: Int, reply: @escaping (Data?) -> Void) {
        processQueue.async {
            guard pid > 0, pid <= Int(Int32.max), let details = ProcessSampler.details(pid: Int32(pid)) else {
                reply(nil)
                return
            }
            reply(XPCCoding.encode(details))
        }
    }

    func terminateProcess(pid: Int, reply: @escaping (Data?) -> Void) {
        processQueue.async { [weak self] in
            guard let self else {
                reply(nil)
                return
            }
            guard pid > 0, pid <= Int(Int32.max) else {
                reply(XPCCoding.encode(ProcessTerminationResponse(outcome: .invalidPID)))
                return
            }
            let context = self.makeProcessContext()
            let response = ProcessSampler.terminate(pid: Int32(pid), context: context)
            log.info("terminate pid \(pid) outcome=\(response.outcome.rawValue)")
            reply(XPCCoding.encode(response))
        }
    }

    // MARK: Process streaming

    private func updateProcessStreaming(enabled: Bool, intervalMilliseconds: Int) {
        processTimer?.cancel()
        processTimer = nil
        lock.lock()
        processStreaming = enabled
        let sampling = process != nil
        lock.unlock()

        guard enabled else {
            processSampler.reset()
            if !sampling { HelperService.scheduleIdleExit() }
            return
        }
        let interval = max(250, intervalMilliseconds)
        let timer = DispatchSource.makeTimerSource(queue: processQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(interval))
        timer.setEventHandler { [weak self] in
            self?.emitProcessSnapshot()
        }
        processTimer = timer
        timer.resume()
        log.info("process streaming started at \(interval) ms")
    }

    private func emitProcessSnapshot() {
        lock.lock()
        let target = client
        lock.unlock()
        guard target != nil else { return }
        let context = makeProcessContext()
        let snapshot = processSampler.snapshot(context: context)
        guard let encoded = XPCCoding.encode(snapshot) else { return }
        let proxy = target?.remoteObjectProxyWithErrorHandler { error in
            log.error("process snapshot delivery failed: \(error.localizedDescription, privacy: .public)")
        } as? TaskManagerHelperProtocol
        proxy?.processSnapshot(encoded)
    }

    private func makeProcessContext() -> ProcessContext {
        lock.lock()
        let powerMetricsPID = process?.processIdentifier
        lock.unlock()
        let uid = ProcessSampler.uid(ofPID: clientPID)
            ?? ProcessSampler.consoleUserUID()
            ?? 0
        return ProcessContext(
            currentUserUID: uid,
            clientPID: clientPID,
            helperPID: getpid(),
            powerMetricsPID: powerMetricsPID,
            logicalCPUs: MemoryReader.machineInfo().logicalCPUs
        )
    }

    // MARK: Events

    private func handle(_ event: PowermetricsProcess.Event) {
        switch event {
        case .document(let document):
            emit(document)
        case .failedToLaunch(let message):
            log.error("powermetrics failed to launch: \(message, privacy: .public)")
        case .exited(let status, let signal):
            // powermetrics died on its own. Report nothing rather than fake data; the app shows the gap.
            log.error("powermetrics exited unexpectedly status=\(status) signal=\(signal)")
            lock.lock()
            process = nil
            lock.unlock()
        }
    }

    private func emit(_ document: Data) {
        guard let sample = try? PowerSampleParser.parse(document) else {
            log.error("failed to parse powermetrics sample")
            return
        }
        lock.lock()
        sequence &+= 1
        let currentSequence = sequence
        let interval = Double(intervalMilliseconds) / 1000
        let target = client
        lock.unlock()

        let snapshot = PerformanceSnapshot(
            sequence: currentSequence,
            date: Date(),
            power: sample,
            memory: MemoryReader.read(),
            interval: interval,
            temperatureC: smc.cpuTemperature(),
            fanRPM: smc.fanRPM(),
            helperProtocolVersion: HelperConstants.protocolVersion
        )
        guard let encoded = XPCCoding.encode(snapshot) else { return }
        let proxy = target?.remoteObjectProxyWithErrorHandler { error in
            log.error("snapshot delivery failed: \(error.localizedDescription, privacy: .public)")
        } as? TaskManagerHelperProtocol
        proxy?.snapshot(encoded)
    }

    // MARK: Lifecycle

    /// Called when the app's connection goes away (quit, crash, force quit).
    func clientDisconnected() {
        lock.lock()
        let running = process
        process = nil
        client = nil
        processStreaming = false
        lock.unlock()
        processQueue.async { [weak self] in
            self?.processTimer?.cancel()
            self?.processTimer = nil
            self?.processSampler.reset()
        }
        // The app quit, crashed, or was force quit: nothing will reuse this helper, so exit right away.
        HelperService.cancelScheduledExit()
        log.info("client disconnected; stopping powermetrics and exiting")
        // Never exit before powermetrics is confirmed gone.
        running?.stopAndWait()
        HelperService.scheduleExit()
    }

    private func stopAndExit(reply: @escaping () -> Void) {
        lock.lock()
        let running = process
        process = nil
        let streaming = processStreaming
        lock.unlock()
        reply()
        log.info("stop requested; stopping powermetrics")
        running?.stopAndWait()
        // The client keeps its connection open for the next start, so the idle exit is what ends the helper
        // when sampling stays off. The process page keeps the helper alive while it is open.
        if !streaming {
            HelperService.scheduleIdleExit()
        }
    }

    private static func scheduleExit() {
        // Give the XPC reply a moment to flush before launchd reaps us.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            exit(EXIT_SUCCESS)
        }
    }
}

/// Owns the listener and vets every incoming connection.
final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    private let lock = NSLock()
    private var services: [ObjectIdentifier: HelperService] = [:]

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard Self.isTrustedClient(pid: newConnection.processIdentifier) else {
            log.error("rejected connection from pid \(newConnection.processIdentifier)")
            return false
        }
        // A client is back before the idle exit fired; keep the helper up for it.
        HelperService.cancelScheduledExit()
        let service = HelperService(client: newConnection)
        newConnection.exportedInterface = XPCCoding.interface
        newConnection.exportedObject = service
        newConnection.remoteObjectInterface = XPCCoding.interface
        let key = ObjectIdentifier(newConnection)
        lock.lock()
        services[key] = service
        lock.unlock()
        newConnection.invalidationHandler = { [weak self] in
            service.clientDisconnected()
            self?.lock.lock()
            self?.services.removeValue(forKey: key)
            self?.lock.unlock()
        }
        newConnection.interruptionHandler = { [weak self] in
            service.clientDisconnected()
            self?.lock.lock()
            self?.services.removeValue(forKey: key)
            self?.lock.unlock()
        }
        newConnection.activate()
        return true
    }

    /// The helper runs as root, so it only accepts connections from a process whose code signature carries the
    /// app's bundle identifier. The requirement is pinned to that identifier, not to a specific certificate,
    /// so both ad-hoc local builds and Developer ID builds work.
    private static func isTrustedClient(pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else {
            return false
        }
        var requirement: SecRequirement?
        let requirementText = "identifier \"\(HelperConstants.appBundleIdentifier)\""
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            return false
        }
        let valid = SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        if !valid {
            log.error("client pid \(pid) failed code-signing requirement")
        }
        return valid
    }
}
