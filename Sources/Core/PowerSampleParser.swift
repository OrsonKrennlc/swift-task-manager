import Foundation

/// Splits powermetrics' NUL-separated plist stream into complete documents.
///
/// `powermetrics -f plist -b 1` writes one XML plist per sample, each terminated by a NUL byte.
/// The reader hands us arbitrary byte chunks, so framing happens here and is independent of I/O.
public struct PlistStreamFramer: Sendable {
    private var buffer = Data()
    private let maxDocumentSize: Int

    public init(maxDocumentSize: Int = 8 * 1024 * 1024) {
        self.maxDocumentSize = maxDocumentSize
    }

    /// Appends bytes and returns every complete document found so far.
    public mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var documents: [Data] = []
        while let terminator = buffer.firstIndex(of: 0) {
            let document = Data(buffer[buffer.startIndex..<terminator])
            buffer.removeSubrange(buffer.startIndex...terminator)
            if let trimmed = trim(document) {
                documents.append(trimmed)
            }
        }
        // A runaway buffer means we lost framing; drop it rather than growing forever.
        if buffer.count > maxDocumentSize {
            buffer.removeAll(keepingCapacity: false)
        }
        return documents
    }

    /// Flushes whatever is left when the producer closed stdout.
    public mutating func finish() -> Data? {
        defer { buffer.removeAll(keepingCapacity: false) }
        return trim(buffer)
    }

    private func trim(_ data: Data) -> Data? {
        let whitespace: Set<UInt8> = [0x00, 0x09, 0x0A, 0x0D, 0x20]
        var start = data.startIndex
        var end = data.endIndex
        while start < end, whitespace.contains(data[start]) { start = data.index(after: start) }
        while end > start, whitespace.contains(data[data.index(before: end)]) { end = data.index(before: end) }
        return start < end ? Data(data[start..<end]) : nil
    }
}

public enum PowerSampleParserError: Error, Equatable {
    case notAPlist
}

/// Converts a single powermetrics plist document into a `PowerSample`.
public enum PowerSampleParser {
    public static func parse(_ data: Data) throws -> PowerSample {
        let plist: [String: Any]
        do {
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dictionary = object as? [String: Any] else { throw PowerSampleParserError.notAPlist }
            plist = dictionary
        } catch let error as PowerSampleParserError {
            throw error
        } catch {
            throw PowerSampleParserError.notAPlist
        }

        let elapsed = number(plist["elapsed_ns"]).map { $0 / 1_000_000_000 } ?? 0
        let processor = plist["processor"] as? [String: Any]

        var clusters: [CPUClusterSample] = []
        if let rawClusters = processor?["clusters"] as? [[String: Any]] {
            clusters = rawClusters.enumerated().map { index, raw in
                parseCluster(raw, fallbackIndex: index)
            }
        }

        var gpu: GPUSample?
        if let rawGPU = plist["gpu"] as? [String: Any] {
            let idle = number(rawGPU["idle_ratio"]) ?? 1
            gpu = GPUSample(
                frequencyMHz: number(rawGPU["freq_hz"]) ?? 0,
                activeRatio: clampRatio(1 - idle),
                residency: parseResidency(rawGPU["dvfm_states"])
            )
        }

        var disk: DiskSample?
        if let rawDisk = plist["disk"] as? [String: Any] {
            disk = DiskSample(
                readBytesPerSecond: number(rawDisk["rbytes_per_s"]) ?? 0,
                writeBytesPerSecond: number(rawDisk["wbytes_per_s"]) ?? 0,
                readOpsPerSecond: number(rawDisk["rops_per_s"]) ?? 0,
                writeOpsPerSecond: number(rawDisk["wops_per_s"]) ?? 0
            )
        }

        var network: NetworkSample?
        if let rawNetwork = plist["network"] as? [String: Any] {
            network = NetworkSample(
                bytesInPerSecond: number(rawNetwork["ibyte_rate"]) ?? 0,
                bytesOutPerSecond: number(rawNetwork["obyte_rate"]) ?? 0,
                packetsInPerSecond: number(rawNetwork["ipacket_rate"]) ?? 0,
                packetsOutPerSecond: number(rawNetwork["opacket_rate"]) ?? 0
            )
        }

        var battery: BatterySample?
        if let rawBattery = plist["battery"] as? [String: Any], rawBattery["percent_charge"] != nil {
            battery = BatterySample(percentCharge: number(rawBattery["percent_charge"]))
        }

        var thermal: ThermalPressure?
        if let rawThermal = plist["thermal_pressure"] as? String {
            thermal = ThermalPressure(raw: rawThermal)
        }

        let cpuPower = watts(processor?["cpu_power"])
        let gpuPower = watts(processor?["gpu_power"])
        let anePower = watts(processor?["ane_power"])
        let combined = watts(processor?["combined_power"]) ?? {
            guard cpuPower != nil || gpuPower != nil || anePower != nil else { return nil }
            return (cpuPower ?? 0) + (gpuPower ?? 0) + (anePower ?? 0)
        }()

        return PowerSample(
            elapsed: elapsed,
            cpuPower: cpuPower,
            gpuPower: gpuPower,
            anePower: anePower,
            combinedPower: combined,
            clusters: clusters,
            gpu: gpu,
            disk: disk,
            network: network,
            battery: battery,
            thermal: thermal,
            hwModel: plist["hw_model"] as? String,
            osVersion: plist["kern_osversion"] as? String
        )
    }

    private static func parseCluster(_ raw: [String: Any], fallbackIndex: Int) -> CPUClusterSample {
        let cores = (raw["cpus"] as? [[String: Any]] ?? []).enumerated().map { index, cpu in
            CPUCoreSample(
                id: number(cpu["cpu"]).map(Int.init) ?? index,
                frequencyMHz: (number(cpu["freq_hz"]) ?? 0) / 1_000_000,
                idleRatio: clampRatio(number(cpu["idle_ratio"]) ?? 1)
            )
        }
        return CPUClusterSample(
            name: (raw["name"] as? String) ?? "Cluster \(fallbackIndex + 1)",
            frequencyMHz: (number(raw["freq_hz"]) ?? 0) / 1_000_000,
            idleRatio: clampRatio(number(raw["idle_ratio"]) ?? 1),
            cores: cores.sorted { $0.id < $1.id },
            residency: parseResidency(raw["dvfm_states"])
        )
    }

    private static func parseResidency(_ raw: Any?) -> [FrequencyBucket] {
        (raw as? [[String: Any]] ?? []).compactMap { state in
            guard let frequency = number(state["freq"]), frequency > 0 else { return nil }
            // dvfm_states.freq and gpu.freq_hz are already MHz; cluster and per-core freq_hz are in Hz.
            return FrequencyBucket(frequency: frequency, ratio: clampRatio(number(state["used_ratio"]) ?? 0))
        }.sorted { $0.frequency < $1.frequency }
    }

    private static func number(_ raw: Any?) -> Double? {
        switch raw {
        case let value as Double: value.isFinite ? value : nil
        case let value as Int: Double(value)
        case let value as NSNumber: value.doubleValue.isFinite ? value.doubleValue : nil
        default: nil
        }
    }

    /// The power rails are reported in milliwatts.
    private static func watts(_ raw: Any?) -> Double? {
        guard let milliwatts = number(raw), milliwatts >= 0 else { return nil }
        return milliwatts / 1000
    }

    private static func clampRatio(_ value: Double) -> Double {
        max(0, min(1, value))
    }
}
