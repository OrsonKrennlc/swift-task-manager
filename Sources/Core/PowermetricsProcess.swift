import Foundation
import Darwin

/// Runs and supervises a single long-lived `powermetrics` process.
///
/// Used by the privileged helper and by the developer probe. The process is started with `-n -1` so it is never
/// relaunched per sample, and it is terminated explicitly on stop and on deinit. If the helper itself is killed,
/// launchd tears down the job's process group, which includes powermetrics.
public final class PowermetricsProcess: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var sampleIntervalMilliseconds: Int
        public var samplers: [String]
        public var executablePath: String

        public init(sampleIntervalMilliseconds: Int,
                    samplers: [String] = PowermetricsProcess.defaultSamplers,
                    executablePath: String = "/usr/bin/powermetrics") {
            self.sampleIntervalMilliseconds = sampleIntervalMilliseconds
            self.samplers = samplers
            self.executablePath = executablePath
        }
    }

    public enum Event: Sendable {
        case document(Data)
        case exited(status: Int32, signal: Int32)
        case failedToLaunch(String)
    }

    /// Samplers that are cheap and needed for the performance pages. Deliberately excludes `tasks` and any
    /// `--show-process-*` option.
    public static let defaultSamplers = ["cpu_power", "gpu_power", "ane_power", "disk", "network", "battery", "thermal"]

    private let configuration: Configuration
    private let queue = DispatchQueue(label: "com.m1.TaskManager.powermetrics", qos: .utility)
    private let onEvent: @Sendable (Event) -> Void
    private let terminationLock = NSLock()
    private let exitSignal = DispatchSemaphore(value: 0)
    private var process: Process?
    private var framer = PlistStreamFramer()
    private var stopped = false

    public init(configuration: Configuration, onEvent: @escaping @Sendable (Event) -> Void) {
        self.configuration = configuration
        self.onEvent = onEvent
    }

    public func start() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: configuration.executablePath)
        process.arguments = [
            "-f", "plist",
            "-b", "1",
            "-i", String(configuration.sampleIntervalMilliseconds),
            "-n", "-1",
            "-s", configuration.samplers.joined(separator: ","),
            "--handle-invalid-values",
        ]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async {
                guard !self.isStopped else { return }
                for document in self.framer.append(chunk) {
                    self.onEvent(.document(document))
                }
            }
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { handle.readabilityHandler = nil }
            // powermetrics writes nothing useful to stderr in normal operation; drop it instead of buffering.
        }

        process.terminationHandler = { [weak self] finished in
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            self?.exitSignal.signal()
            guard let self else { return }
            let reason = finished.terminationReason
            let status = finished.terminationStatus
            self.queue.async {
                if let tail = self.framer.finish() {
                    self.onEvent(.document(tail))
                }
                guard !self.isStopped else { return }
                // An exit we did not ask for is reported so the helper can restart or surface it.
                self.onEvent(.exited(status: reason == .exit ? status : -1, signal: reason == .uncaughtSignal ? status : 0))
            }
        }

        terminationLock.lock()
        self.process = process
        terminationLock.unlock()

        do {
            try process.run()
        } catch {
            self.process = nil
            throw error
        }
    }

    /// PID of the running powermetrics process, for labelling it in the process list.
    public var processIdentifier: Int32? {
        terminationLock.lock()
        defer { terminationLock.unlock() }
        return process?.processIdentifier
    }

    /// Asks powermetrics to stop. Safe to call from any thread and more than once.
    public func stop() {
        terminationLock.lock()
        stopped = true
        let running = process
        process = nil
        terminationLock.unlock()
        guard let running, running.isRunning else { return }
        running.terminate()
    }

    /// Stops powermetrics and waits up to `timeout` seconds for it to actually exit, escalating to SIGKILL.
    /// Returns true when the child is confirmed gone. Used on the shutdown path so no sampling process outlives
    /// the helper.
    @discardableResult
    public func stopAndWait(timeout: TimeInterval = 1.5) -> Bool {
        terminationLock.lock()
        stopped = true
        let running = process
        process = nil
        terminationLock.unlock()
        guard let running else { return true }
        if !running.isRunning { return true }

        running.terminate()
        // `isRunning` stays true until Foundation has run the termination handler, so it tells us whether a
        // semaphore wake-up belongs to this process or was left over from an earlier, unexpected exit.
        let deadline = Date().addingTimeInterval(timeout)
        while running.isRunning, Date() < deadline {
            _ = exitSignal.wait(timeout: .now() + 0.05)
        }
        if !running.isRunning { return true }

        // powermetrics ignored SIGTERM; do not leave it behind.
        kill(running.processIdentifier, SIGKILL)
        let killDeadline = Date().addingTimeInterval(0.5)
        while running.isRunning, Date() < killDeadline {
            _ = exitSignal.wait(timeout: .now() + 0.05)
        }
        return !running.isRunning
    }

    private var isStopped: Bool {
        terminationLock.lock()
        defer { terminationLock.unlock() }
        return stopped
    }

    deinit {
        stop()
    }
}
