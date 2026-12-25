import Foundation
import Darwin

// MARK: - Models

public enum ProcessState: String, Codable, Hashable, Sendable {
    case creating
    case runnable
    case sleeping
    case stopped
    case zombie
    case unknown

    public init(status: UInt32) {
        switch status {
        case 1: self = .creating   // SIDL
        case 2: self = .runnable   // SRUN
        case 3: self = .sleeping   // SSLEEP
        case 4: self = .stopped    // SSTOP
        case 5: self = .zombie     // SZOMB
        default: self = .unknown
        }
    }

    public var sortOrder: Int {
        switch self {
        case .runnable: 0
        case .sleeping: 1
        case .stopped: 2
        case .creating: 3
        case .zombie: 4
        case .unknown: 5
        }
    }
}

public enum ProcessKind: String, Codable, Hashable, Sendable {
    case taskManager
    case helper
    case powermetrics
}

public enum ProcessProtectionReason: String, Codable, Hashable, Sendable {
    case systemProcess
    case notCurrentUser
    case taskManagerComponent
}

public struct ProcessEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var parentPID: Int32
    public var uid: UInt32
    public var userName: String
    public var name: String
    public var executablePath: String?
    public var state: ProcessState
    public var threadCount: Int
    public var startDate: Date?
    /// CPU usage over the sampling window, where 1.0 is one fully busy core.
    /// nil until a baseline sample for this process exists.
    public var cpuCores: Double?
    /// Physical memory footprint in bytes (`ri_phys_footprint`), when readable.
    public var memoryFootprint: UInt64?
    public var virtualSize: UInt64?
    public var userTimeSeconds: Double
    public var systemTimeSeconds: Double
    /// Set for TaskManager's own processes so the UI can label them.
    public var kind: ProcessKind?
    public var canTerminate: Bool
    public var protectionReason: ProcessProtectionReason?

    public init(pid: Int32, parentPID: Int32, uid: UInt32, userName: String, name: String,
                executablePath: String?, state: ProcessState, threadCount: Int, startDate: Date?,
                cpuCores: Double?, memoryFootprint: UInt64?, virtualSize: UInt64?,
                userTimeSeconds: Double, systemTimeSeconds: Double, kind: ProcessKind?,
                canTerminate: Bool, protectionReason: ProcessProtectionReason?) {
        self.pid = pid
        self.parentPID = parentPID
        self.uid = uid
        self.userName = userName
        self.name = name
        self.executablePath = executablePath
        self.state = state
        self.threadCount = threadCount
        self.startDate = startDate
        self.cpuCores = cpuCores
        self.memoryFootprint = memoryFootprint
        self.virtualSize = virtualSize
        self.userTimeSeconds = userTimeSeconds
        self.systemTimeSeconds = systemTimeSeconds
        self.kind = kind
        self.canTerminate = canTerminate
        self.protectionReason = protectionReason
    }

    public var totalCPUTimeSeconds: Double { userTimeSeconds + systemTimeSeconds }
    public var stateSortOrder: Int { state.sortOrder }

    // Non-optional sort keys for SwiftUI TableColumn (Optional is not Comparable).
    public var cpuCoresSortValue: Double { cpuCores ?? -1 }
    public var memoryFootprintSortValue: UInt64 { memoryFootprint ?? 0 }
    public var startDateSortValue: Date { startDate ?? .distantPast }
}

public struct ProcessSnapshot: Codable, Hashable, Sendable {
    public var date: Date
    public var entries: [ProcessEntry]
    public var logicalCPUs: Int

    public init(date: Date = Date(), entries: [ProcessEntry], logicalCPUs: Int) {
        self.date = date
        self.entries = entries
        self.logicalCPUs = logicalCPUs
    }
}

public struct ProcessDetails: Codable, Hashable, Sendable {
    public var pid: Int32
    public var arguments: [String]

    public init(pid: Int32, arguments: [String]) {
        self.pid = pid
        self.arguments = arguments
    }
}

public enum ProcessTerminationOutcome: Int, Codable, Hashable, Sendable {
    case terminated = 0
    case killed = 1
    case notFound = 2
    case notPermitted = 3
    case invalidPID = 4
    case failed = 5
}

public struct ProcessTerminationResponse: Codable, Hashable, Sendable {
    public var outcome: ProcessTerminationOutcome
    public var reason: ProcessProtectionReason?
    public var message: String?

    public init(outcome: ProcessTerminationOutcome, reason: ProcessProtectionReason? = nil, message: String? = nil) {
        self.outcome = outcome
        self.reason = reason
        self.message = message
    }
}

/// Identity and permission context supplied by the helper when reading processes.
public struct ProcessContext: Sendable {
    public var currentUserUID: UInt32
    public var clientPID: Int32
    public var helperPID: Int32
    public var powerMetricsPID: Int32?
    public var logicalCPUs: Int

    public init(currentUserUID: UInt32, clientPID: Int32, helperPID: Int32,
                powerMetricsPID: Int32? = nil, logicalCPUs: Int) {
        self.currentUserUID = currentUserUID
        self.clientPID = clientPID
        self.helperPID = helperPID
        self.powerMetricsPID = powerMetricsPID
        self.logicalCPUs = logicalCPUs
    }
}

// MARK: - Reader

private let csRestrictFlag: UInt32 = 0x00000800

@_silgen_name("csops")
private func tm_csops(_ pid: pid_t, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

/// Reads process snapshots with libproc. Pure libproc calls; the helper runs it as root so it can read
/// every process, while unit tests can exercise it for the current user's processes.
public struct ProcessSampler {
    private struct CPUTimes {
        var userTicks: UInt64
        var systemTicks: UInt64
    }

    private struct Key: Hashable {
        var pid: Int32
        var startSec: UInt64
        var startUsec: UInt64
    }

    private struct RawProcess {
        var bsd: proc_bsdinfo
        var task: proc_taskinfo?
        var path: String?
        var rusage: (userTicks: UInt64, systemTicks: UInt64, footprint: UInt64)?
        var flags: UInt32?
        /// `extern_proc.p_stat` from sysctl. On current macOS `proc_pidinfo`'s `pbi_status` reports SRUN
        /// for sleeping processes as well, while sysctl returns the real state for the root helper.
        var kernelStatus: UInt32?

        var startSec: UInt64 { bsd.pbi_start_tvsec }
        var startUsec: UInt64 { bsd.pbi_start_tvusec }
    }

    private var previousTimes: [Key: CPUTimes] = [:]
    private var previousWallTicks: UInt64?

    public init() {}

    public mutating func reset() {
        previousTimes = [:]
        previousWallTicks = nil
    }

    public mutating func snapshot(context: ProcessContext) -> ProcessSnapshot {
        let nowTicks = mach_absolute_time()
        let elapsedTicks: UInt64
        if let previousWallTicks, nowTicks > previousWallTicks {
            elapsedTicks = nowTicks - previousWallTicks
        } else {
            elapsedTicks = 0
        }
        previousWallTicks = nowTicks
        let timebase = Self.timebase()

        let pids = Self.listPIDs()
        var newTimes: [Key: CPUTimes] = [:]
        newTimes.reserveCapacity(pids.count)
        var entries: [ProcessEntry] = []
        entries.reserveCapacity(pids.count)
        var userCache: [UInt32: String] = [:]

        for pid in pids {
            guard let raw = Self.readRaw(pid: pid) else { continue }
            let key = Key(pid: pid, startSec: raw.startSec, startUsec: raw.startUsec)
            var cpuCores: Double?
            if let rusage = raw.rusage {
                let times = CPUTimes(userTicks: rusage.userTicks, systemTicks: rusage.systemTicks)
                newTimes[key] = times
                if elapsedTicks > 0, let previous = previousTimes[key] {
                    let du = times.userTicks >= previous.userTicks ? times.userTicks - previous.userTicks : 0
                    let ds = times.systemTicks >= previous.systemTicks ? times.systemTicks - previous.systemTicks : 0
                    cpuCores = Double(du + ds) / Double(elapsedTicks)
                }
            }

            let bsd = raw.bsd
            var name = Self.cString(bsd.pbi_name)
            if name.isEmpty { name = Self.cString(bsd.pbi_comm) }
            if name.isEmpty { name = "pid" + String(pid) }

            let userName = Self.userName(uid: bsd.pbi_uid, cache: &userCache)
            let kind = Self.kind(pid: pid, path: raw.path, context: context)
            let reason = Self.protectionReason(pid: pid, uid: bsd.pbi_uid, flags: raw.flags,
                                               path: raw.path, context: context)
            let startDate: Date?
            if bsd.pbi_start_tvsec > 0 {
                startDate = Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec)
                                 + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000)
            } else {
                startDate = nil
            }

            let userSeconds = raw.rusage.map { Self.seconds(fromTicks: $0.userTicks, timebase: timebase) } ?? 0
            let systemSeconds = raw.rusage.map { Self.seconds(fromTicks: $0.systemTicks, timebase: timebase) } ?? 0
            let footprint = raw.rusage?.footprint
            let virtualSize = raw.task?.pti_virtual_size

            entries.append(ProcessEntry(
                pid: pid,
                parentPID: Int32(bsd.pbi_ppid),
                uid: bsd.pbi_uid,
                userName: userName,
                name: name,
                executablePath: raw.path,
                state: ProcessState(status: raw.kernelStatus ?? bsd.pbi_status),
                threadCount: Int(raw.task?.pti_threadnum ?? 0),
                startDate: startDate,
                cpuCores: cpuCores,
                memoryFootprint: footprint,
                virtualSize: virtualSize,
                userTimeSeconds: userSeconds,
                systemTimeSeconds: systemSeconds,
                kind: kind,
                canTerminate: reason == nil,
                protectionReason: reason
            ))
        }

        previousTimes = newTimes
        entries.sort { $0.pid < $1.pid }
        return ProcessSnapshot(date: Date(), entries: entries, logicalCPUs: context.logicalCPUs)
    }

    // MARK: Policy

    /// System locations whose SIP-restricted binaries are treated as system services. User-launched platform
    /// binaries under `/bin` or `/usr/bin` (for example `/bin/sleep` or `/usr/bin/python3`) are also
    /// CS_RESTRICT but stay terminable, matching Activity Monitor.
    private static let protectedSystemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"]

    /// Whether the helper may send a termination signal for this process on behalf of the connecting user.
    /// Only the current user's ordinary processes are allowed; system components, other users' processes,
    /// PID 0/1 and TaskManager's own app/helper/powermetrics processes are refused with a reason.
    public static func protectionReason(pid: Int32, uid: UInt32, flags: UInt32?, path: String?,
                                        context: ProcessContext) -> ProcessProtectionReason? {
        if pid <= 1 { return .systemProcess }
        if pid == context.clientPID || pid == context.helperPID
            || (context.powerMetricsPID != nil && pid == context.powerMetricsPID) {
            return .taskManagerComponent
        }
        if path == "/usr/bin/powermetrics" { return .taskManagerComponent }
        if uid != context.currentUserUID { return .notCurrentUser }
        let cs = flags ?? 0
        if (cs & csRestrictFlag) != 0 {
            guard let path else { return .systemProcess }
            if Self.protectedSystemPrefixes.contains(where: { path.hasPrefix($0) }) {
                return .systemProcess
            }
        }
        return nil
    }

    // MARK: Details

    /// Reads argv for a process via `KERN_PROCARGS2`. On-demand so process snapshots stay small.
    public static func details(pid: Int32) -> ProcessDetails? {
        guard pid > 0 else { return nil }
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        var actual = size
        guard sysctl(&mib, UInt32(mib.count), &buffer, &actual, nil, 0) == 0, actual >= 4 else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, argc < 4096 else { return nil }
        var index = 4
        while index < actual, buffer[index] != 0 { index += 1 }
        while index < actual, buffer[index] == 0 { index += 1 }
        var args: [String] = []
        args.reserveCapacity(Int(argc))
        for _ in 0..<Int(argc) {
            guard index < actual else { break }
            let start = index
            while index < actual, buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        guard !args.isEmpty else { return nil }
        return ProcessDetails(pid: pid, arguments: args)
    }

    // MARK: Termination

    /// Sends SIGTERM, waits up to `termTimeout`, then escalates to SIGKILL and waits up to `killTimeout`.
    public static func terminate(pid: Int32, context: ProcessContext,
                                 termTimeout: TimeInterval = 1.5,
                                 killTimeout: TimeInterval = 0.8) -> ProcessTerminationResponse {
        guard pid > 1 else {
            return ProcessTerminationResponse(outcome: .invalidPID, reason: .systemProcess)
        }
        guard let raw = readRaw(pid: pid) else {
            return ProcessTerminationResponse(outcome: .notFound)
        }
        if let reason = protectionReason(pid: pid, uid: raw.bsd.pbi_uid, flags: raw.flags,
                                         path: raw.path, context: context) {
            return ProcessTerminationResponse(outcome: .notPermitted, reason: reason)
        }
        if kill(pid, SIGTERM) != 0 {
            let code = errno
            if code == ESRCH { return ProcessTerminationResponse(outcome: .notFound) }
            if code == EPERM {
                return ProcessTerminationResponse(outcome: .notPermitted, reason: .notCurrentUser)
            }
            return ProcessTerminationResponse(outcome: .failed, message: String(cString: strerror(code)))
        }
        if waitForExit(pid: pid, timeout: termTimeout) {
            return ProcessTerminationResponse(outcome: .terminated)
        }
        if kill(pid, SIGKILL) != 0 {
            let code = errno
            if code == ESRCH { return ProcessTerminationResponse(outcome: .terminated) }
            return ProcessTerminationResponse(outcome: .failed, message: String(cString: strerror(code)))
        }
        if waitForExit(pid: pid, timeout: killTimeout) {
            return ProcessTerminationResponse(outcome: .killed)
        }
        return ProcessTerminationResponse(outcome: .failed, message: "process did not exit after SIGKILL")
    }

    private static func waitForExit(pid: Int32, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !isAlive(pid) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !isAlive(pid)
    }

    private static func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) != 0 {
            return errno != ESRCH
        }
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size {
            return bsd.pbi_status != 5 // SZOMB: already gone, just waiting to be reaped
        }
        return true
    }

    // MARK: Context helpers

    /// Effective UID of a process, used to identify the connecting app's user in the helper.
    public static func uid(ofPID pid: Int32) -> UInt32? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { return nil }
        return bsd.pbi_uid
    }

    /// Owner of `/dev/console`, a fallback for the current console user when the client UID is unavailable.
    public static func consoleUserUID() -> UInt32? {
        var info = stat()
        guard stat("/dev/console", &info) == 0 else { return nil }
        return info.st_uid
    }

    // MARK: libproc plumbing

    private static func listPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        let list = pids.prefix(Int(filled)).filter { $0 > 0 }
        return Array(Set(list)).sorted()
    }

    private static func readRaw(pid: pid_t) -> RawProcess? {
        var bsd = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize else { return nil }

        var task = proc_taskinfo()
        let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let taskOK = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize

        var path: String?
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
            path = String(decoding: pathBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }

        var ru = rusage_info_v2()
        let ruOK = withUnsafeMutablePointer(to: &ru) { pointer -> Int32 in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, rebound)
            }
        } == 0

        var flags: UInt32 = 0
        let flagsOK = tm_csops(pid, 0, &flags, MemoryLayout<UInt32>.size) == 0

        return RawProcess(
            bsd: bsd,
            task: taskOK ? task : nil,
            path: path,
            rusage: ruOK ? (ru.ri_user_time, ru.ri_system_time, ru.ri_phys_footprint) : nil,
            flags: flagsOK ? flags : nil,
            kernelStatus: kernelStatus(pid: pid)
        )
    }

    private static func kernelStatus(pid: pid_t) -> UInt32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0,
              size == MemoryLayout<kinfo_proc>.size else { return nil }
        let status = Int32(info.kp_proc.p_stat)
        return status > 0 ? UInt32(status) : nil
    }

    private static func kind(pid: Int32, path: String?, context: ProcessContext) -> ProcessKind? {
        if pid == context.clientPID { return .taskManager }
        if pid == context.helperPID { return .helper }
        if path == "/usr/bin/powermetrics"
            || (context.powerMetricsPID != nil && pid == context.powerMetricsPID) {
            return .powermetrics
        }
        return nil
    }

    private static func timebase() -> (numer: UInt64, denom: UInt64) {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(info.denom))
    }

    private static func seconds(fromTicks ticks: UInt64, timebase: (numer: UInt64, denom: UInt64)) -> Double {
        guard timebase.denom > 0 else { return 0 }
        return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    private static func userName(uid: UInt32, cache: inout [UInt32: String]) -> String {
        if let cached = cache[uid] { return cached }
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16384)
        let code = buffer.withUnsafeMutableBufferPointer { pointer in
            getpwuid_r(uid, &entry, pointer.baseAddress!, pointer.count, &result)
        }
        let name: String
        if code == 0, result != nil {
            name = String(cString: entry.pw_name)
        } else {
            name = String(uid)
        }
        cache[uid] = name
        return name
    }

    private static func cString<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let end = bytes.firstIndex(of: 0) ?? bytes.endIndex
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
    }
}
