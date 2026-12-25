import Foundation

/// Wire protocol between the app and the privileged helper.
/// Every type here is a property list type so it can cross an XPC boundary directly.
public enum HelperConstants {
    public static let machServiceName = "com.m1.TaskManager.helper"
    public static let daemonPlistName = "com.m1.TaskManager.helper.plist"
    public static let appBundleIdentifier = "com.m1.TaskManager"
    public static let appExecutableName = "TaskManager"
    /// Bumped whenever the helper binary changes; the app re-registers the daemon on mismatch.
    public static let helperVersion = "0.3.0"
    /// Bumped when the helper gains new capabilities. Snapshots carry it so the app can detect an older
    /// helper and degrade instead of calling selectors it does not implement.
    public static let protocolVersion = 2
}

/// One CPU frequency residency bucket reported by powermetrics.
public struct FrequencyBucket: Codable, Hashable, Sendable {
    /// MHz
    public var frequency: Double
    /// 0...1 of the sample window
    public var ratio: Double

    public init(frequency: Double, ratio: Double) {
        self.frequency = frequency
        self.ratio = ratio
    }
}

public struct CPUCoreSample: Codable, Hashable, Sendable {
    public var id: Int
    /// MHz, time-weighted average over the window
    public var frequencyMHz: Double
    /// 0...1
    public var idleRatio: Double
    /// Effective utilisation 0...1 (non-idle time)
    public var usage: Double { max(0, min(1, 1 - idleRatio)) }

    public init(id: Int, frequencyMHz: Double, idleRatio: Double) {
        self.id = id
        self.frequencyMHz = frequencyMHz
        self.idleRatio = idleRatio
    }
}

public struct CPUClusterSample: Codable, Hashable, Sendable {
    public var name: String
    /// MHz
    public var frequencyMHz: Double
    /// 0...1
    public var idleRatio: Double
    public var usage: Double { max(0, min(1, 1 - idleRatio)) }
    public var cores: [CPUCoreSample]
    public var residency: [FrequencyBucket]
    public var maxFrequencyMHz: Double { residency.map(\.frequency).max() ?? frequencyMHz }
    public var minFrequencyMHz: Double { residency.map(\.frequency).min() ?? frequencyMHz }

    public init(name: String, frequencyMHz: Double, idleRatio: Double, cores: [CPUCoreSample], residency: [FrequencyBucket]) {
        self.name = name
        self.frequencyMHz = frequencyMHz
        self.idleRatio = idleRatio
        self.cores = cores
        self.residency = residency
    }
}

public struct GPUSample: Codable, Hashable, Sendable {
    /// MHz
    public var frequencyMHz: Double
    /// 0...1, 1 - idle ratio
    public var activeRatio: Double
    public var residency: [FrequencyBucket]

    public init(frequencyMHz: Double, activeRatio: Double, residency: [FrequencyBucket]) {
        self.frequencyMHz = frequencyMHz
        self.activeRatio = activeRatio
        self.residency = residency
    }
}

public struct DiskSample: Codable, Hashable, Sendable {
    public var readBytesPerSecond: Double
    public var writeBytesPerSecond: Double
    public var readOpsPerSecond: Double
    public var writeOpsPerSecond: Double

    public init(readBytesPerSecond: Double, writeBytesPerSecond: Double, readOpsPerSecond: Double, writeOpsPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
        self.readOpsPerSecond = readOpsPerSecond
        self.writeOpsPerSecond = writeOpsPerSecond
    }
}

public struct NetworkSample: Codable, Hashable, Sendable {
    public var bytesInPerSecond: Double
    public var bytesOutPerSecond: Double
    public var packetsInPerSecond: Double
    public var packetsOutPerSecond: Double

    public init(bytesInPerSecond: Double, bytesOutPerSecond: Double, packetsInPerSecond: Double, packetsOutPerSecond: Double) {
        self.bytesInPerSecond = bytesInPerSecond
        self.bytesOutPerSecond = bytesOutPerSecond
        self.packetsInPerSecond = packetsInPerSecond
        self.packetsOutPerSecond = packetsOutPerSecond
    }
}

public enum ThermalPressure: String, Codable, Hashable, Sendable {
    case nominal = "Nominal"
    case moderate = "Moderate"
    case heavy = "Heavy"
    case trapping = "Trapping"
    case sleeping = "Sleeping"
    case unknown = "Unknown"

    public init(raw: String) {
        switch raw.lowercased() {
        case "nominal": self = .nominal
        case "moderate": self = .moderate
        case "heavy": self = .heavy
        case "trapping": self = .trapping
        case "sleeping": self = .sleeping
        default: self = .unknown
        }
    }
}

public struct BatterySample: Codable, Hashable, Sendable {
    public var percentCharge: Double?
    public init(percentCharge: Double?) { self.percentCharge = percentCharge }
}

/// Everything the helper derives from one powermetrics sample.
public struct PowerSample: Codable, Hashable, Sendable {
    /// Seconds covered by the sample window.
    public var elapsed: Double
    /// Watts. nil when powermetrics did not report the rail in this sample.
    public var cpuPower: Double?
    public var gpuPower: Double?
    public var anePower: Double?
    public var combinedPower: Double?
    public var clusters: [CPUClusterSample]
    public var gpu: GPUSample?
    public var disk: DiskSample?
    public var network: NetworkSample?
    public var battery: BatterySample?
    public var thermal: ThermalPressure?
    public var hwModel: String?
    public var osVersion: String?

    public init(elapsed: Double, cpuPower: Double?, gpuPower: Double?, anePower: Double?, combinedPower: Double?,
                clusters: [CPUClusterSample], gpu: GPUSample?, disk: DiskSample?, network: NetworkSample?,
                battery: BatterySample?, thermal: ThermalPressure?, hwModel: String?, osVersion: String?) {
        self.elapsed = elapsed
        self.cpuPower = cpuPower
        self.gpuPower = gpuPower
        self.anePower = anePower
        self.combinedPower = combinedPower
        self.clusters = clusters
        self.gpu = gpu
        self.disk = disk
        self.network = network
        self.battery = battery
        self.thermal = thermal
        self.hwModel = hwModel
        self.osVersion = osVersion
    }

    public var cpuUsage: Double? {
        let total = clusters.reduce(0) { $0 + $1.cores.count }
        guard total > 0 else { return nil }
        let totalDouble = Double(total)
        let used = clusters.reduce(0.0) { $0 + $1.cores.reduce(0.0) { $0 + $1.usage } }
        return used / totalDouble
    }

    public var averageCPUFrequencyMHz: Double? {
        let cores = clusters.flatMap(\.cores)
        guard !cores.isEmpty else { return nil }
        return cores.reduce(0.0) { $0 + $1.frequencyMHz } / Double(cores.count)
    }
}

/// A snapshot delivered over XPC: helper-owned power data plus app-collected memory data.
public struct PerformanceSnapshot: Codable, Hashable, Sendable {
    public var sequence: UInt64
    public var date: Date
    public var power: PowerSample
    public var memory: MemorySample?
    public var interval: Double
    /// CPU die temperature in degrees Celsius, read from the SMC by the helper. nil when unavailable.
    public var temperatureC: Double?
    /// Average fan speed in RPM, read from the SMC by the helper. nil when the machine has no readable fan.
    public var fanRPM: Double?
    /// Capability version of the helper that produced this snapshot. nil for helpers predating v0.3.
    public var helperProtocolVersion: Int?

    public init(sequence: UInt64, date: Date, power: PowerSample, memory: MemorySample?, interval: Double,
                temperatureC: Double? = nil, fanRPM: Double? = nil, helperProtocolVersion: Int? = nil) {
        self.sequence = sequence
        self.date = date
        self.power = power
        self.memory = memory
        self.interval = interval
        self.temperatureC = temperatureC
        self.fanRPM = fanRPM
        self.helperProtocolVersion = helperProtocolVersion
    }
}

public struct MemorySample: Codable, Hashable, Sendable {
    public var total: UInt64
    public var app: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    public var cached: UInt64
    public var free: UInt64
    public var swapTotal: UInt64
    public var swapUsed: UInt64
    public var pressure: MemoryPressure

    public var used: UInt64 { app &+ wired &+ compressed }
    public var usageRatio: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: UInt64, app: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, free: UInt64,
                swapTotal: UInt64, swapUsed: UInt64, pressure: MemoryPressure) {
        self.total = total
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
        self.free = free
        self.swapTotal = swapTotal
        self.swapUsed = swapUsed
        self.pressure = pressure
    }
}

public enum MemoryPressure: String, Codable, Hashable, Sendable {
    case normal, warning, critical, unknown

    public init(level: Int32) {
        switch level {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: self = .unknown
        }
    }
}

/// Errors reported by the helper to the app.
public enum HelperError: Int, Codable, Sendable {
    case invalidInterval = 1
    case alreadyRunning = 2
    case failedToLaunch = 3
    case notAuthorized = 4
}

/// Sample rates offered in Settings, in milliseconds.
public enum SampleRate: Int, CaseIterable, Codable, Sendable, Identifiable {
    case fast = 500
    case normal = 1000
    case relaxed = 2000
    case low = 5000

    public var id: Int { rawValue }
    public var interval: TimeInterval { Double(rawValue) / 1000 }
    public var label: String {
        switch self {
        case .fast: "0.5 秒"
        case .normal: "1 秒"
        case .relaxed: "2 秒"
        case .low: "5 秒"
        }
    }
}
