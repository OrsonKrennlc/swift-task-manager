import Foundation

/// A compact, chart-friendly projection of one snapshot. History keeps these instead of full snapshots so a long
/// window stays small and Swift Charts has flat values to plot.
public struct MetricPoint: Identifiable, Hashable, Sendable {
    public var id: UInt64 { sequence }
    public var sequence: UInt64
    public var date: Date

    public var cpuUsage: Double?
    public var cpuFrequencyMHz: Double?
    public var cpuPower: Double?
    public var gpuPower: Double?
    public var anePower: Double?
    public var combinedPower: Double?

    public var gpuActive: Double?
    public var gpuFrequencyMHz: Double?

    public var memoryUsed: Double?
    public var memoryRatio: Double?
    public var memoryApp: Double?
    public var memoryWired: Double?
    public var memoryCompressed: Double?
    public var memoryCached: Double?
    public var memoryTotal: Double?

    public var diskRead: Double?
    public var diskWrite: Double?
    public var diskReadOps: Double?
    public var diskWriteOps: Double?

    public var netIn: Double?
    public var netOut: Double?
    public var netPacketsIn: Double?
    public var netPacketsOut: Double?

    public var batteryPercent: Double?

    public init(snapshot: PerformanceSnapshot) {
        sequence = snapshot.sequence
        date = snapshot.date
        let power = snapshot.power
        cpuUsage = power.cpuUsage
        cpuFrequencyMHz = power.averageCPUFrequencyMHz
        cpuPower = power.cpuPower
        gpuPower = power.gpuPower
        anePower = power.anePower
        combinedPower = power.combinedPower
        gpuActive = power.gpu?.activeRatio
        gpuFrequencyMHz = power.gpu?.frequencyMHz
        if let memory = snapshot.memory {
            memoryUsed = Double(memory.used)
            memoryRatio = memory.usageRatio
            memoryApp = Double(memory.app)
            memoryWired = Double(memory.wired)
            memoryCompressed = Double(memory.compressed)
            memoryCached = Double(memory.cached)
            memoryTotal = Double(memory.total)
        }
        if let disk = power.disk {
            diskRead = disk.readBytesPerSecond
            diskWrite = disk.writeBytesPerSecond
            diskReadOps = disk.readOpsPerSecond
            diskWriteOps = disk.writeOpsPerSecond
        }
        if let network = power.network {
            netIn = network.bytesInPerSecond
            netOut = network.bytesOutPerSecond
            netPacketsIn = network.packetsInPerSecond
            netPacketsOut = network.packetsOutPerSecond
        }
        batteryPercent = power.battery?.percentCharge
    }
}

/// Bounded, time-ordered history of metric points.
public struct MetricsHistory: Sendable {
    public private(set) var points: [MetricPoint] = []
    public let maxDuration: TimeInterval

    public init(maxDuration: TimeInterval = 15 * 60) {
        self.maxDuration = maxDuration
    }

    public mutating func append(_ point: MetricPoint) {
        if let last = points.last, point.sequence <= last.sequence { return }
        points.append(point)
        prune(relativeTo: point.date)
    }

    public mutating func removeAll() {
        points.removeAll(keepingCapacity: true)
    }

    private mutating func prune(relativeTo now: Date) {
        let cutoff = now.addingTimeInterval(-maxDuration)
        guard let firstValid = points.firstIndex(where: { $0.date >= cutoff }) else {
            points.removeAll(keepingCapacity: true)
            return
        }
        if firstValid > 0 {
            points.removeFirst(firstValid)
        }
    }

    /// Points inside the visible window, optionally averaged down to at most `maxPoints` buckets so chart
    /// rendering cost stays flat no matter how long the window or how fast the sample rate.
    public func visible(now: Date, window: TimeInterval, maxPoints: Int = 240) -> [MetricPoint] {
        let cutoff = now.addingTimeInterval(-window)
        let visible = points.filter { $0.date >= cutoff }
        guard visible.count > maxPoints, maxPoints > 1 else { return visible }

        let bucketSize = Double(visible.count) / Double(maxPoints)
        var result: [MetricPoint] = []
        result.reserveCapacity(maxPoints)
        var index = 0
        while index < visible.count {
            let end = min(visible.count, index + Int(bucketSize.rounded()))
            let slice = visible[index..<max(end, index + 1)]
            result.append(Self.average(slice))
            index = max(end, index + 1)
        }
        return result
    }

    /// Averages a contiguous slice. The averaged point keeps the slice's middle timestamp.
    static func average(_ slice: ArraySlice<MetricPoint>) -> MetricPoint {
        let count = Double(slice.count)
        let middle = slice[slice.index(slice.startIndex, offsetBy: slice.count / 2)]
        func mean(_ keyPath: KeyPath<MetricPoint, Double?>) -> Double? {
            let values = slice.compactMap { $0[keyPath: keyPath] }
            guard !values.isEmpty else { return nil }
            return values.reduce(0, +) / Double(values.count)
        }
        var point = MetricPoint(sequence: middle.sequence, date: middle.date)
        point.cpuUsage = mean(\.cpuUsage)
        point.cpuFrequencyMHz = mean(\.cpuFrequencyMHz)
        point.cpuPower = mean(\.cpuPower)
        point.gpuPower = mean(\.gpuPower)
        point.anePower = mean(\.anePower)
        point.combinedPower = mean(\.combinedPower)
        point.gpuActive = mean(\.gpuActive)
        point.gpuFrequencyMHz = mean(\.gpuFrequencyMHz)
        point.memoryUsed = mean(\.memoryUsed)
        point.memoryRatio = mean(\.memoryRatio)
        point.memoryApp = mean(\.memoryApp)
        point.memoryWired = mean(\.memoryWired)
        point.memoryCompressed = mean(\.memoryCompressed)
        point.memoryCached = mean(\.memoryCached)
        point.memoryTotal = middle.memoryTotal
        point.diskRead = mean(\.diskRead)
        point.diskWrite = mean(\.diskWrite)
        point.diskReadOps = mean(\.diskReadOps)
        point.diskWriteOps = mean(\.diskWriteOps)
        point.netIn = mean(\.netIn)
        point.netOut = mean(\.netOut)
        point.netPacketsIn = mean(\.netPacketsIn)
        point.netPacketsOut = mean(\.netPacketsOut)
        point.batteryPercent = middle.batteryPercent
        _ = count
        return point
    }
}

extension MetricPoint {
    /// Memberwise initializer used for averaging; all metrics start as nil.
    /// Memory-only point, used for samples that arrive between powermetrics ticks.
    public init(sequence: UInt64, date: Date, memory: MemorySample) {
        self.init(sequence: sequence, date: date)
        memoryUsed = Double(memory.used)
        memoryRatio = memory.usageRatio
        memoryApp = Double(memory.app)
        memoryWired = Double(memory.wired)
        memoryCompressed = Double(memory.compressed)
        memoryCached = Double(memory.cached)
        memoryTotal = Double(memory.total)
    }

    /// Memberwise initializer used for averaging; all metrics start as nil.
    public init(sequence: UInt64, date: Date) {
        self.sequence = sequence
        self.date = date
        self.cpuUsage = nil
        self.cpuFrequencyMHz = nil
        self.cpuPower = nil
        self.gpuPower = nil
        self.anePower = nil
        self.combinedPower = nil
        self.gpuActive = nil
        self.gpuFrequencyMHz = nil
        self.memoryUsed = nil
        self.memoryRatio = nil
        self.memoryApp = nil
        self.memoryWired = nil
        self.memoryCompressed = nil
        self.memoryCached = nil
        self.memoryTotal = nil
        self.diskRead = nil
        self.diskWrite = nil
        self.diskReadOps = nil
        self.diskWriteOps = nil
        self.netIn = nil
        self.netOut = nil
        self.netPacketsIn = nil
        self.netPacketsOut = nil
        self.batteryPercent = nil
    }
}
