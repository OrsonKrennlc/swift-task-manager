import Foundation
import Darwin

public struct MachineInfo: Codable, Hashable, Sendable {
    public var model: String
    public var osVersion: String
    public var totalMemory: UInt64
    public var logicalCPUs: Int
    public var pageSize: UInt64

    public init(model: String, osVersion: String, totalMemory: UInt64, logicalCPUs: Int, pageSize: UInt64) {
        self.model = model
        self.osVersion = osVersion
        self.totalMemory = totalMemory
        self.logicalCPUs = logicalCPUs
        self.pageSize = pageSize
    }
}

/// Reads memory composition straight from Mach and sysctl. Needs no privileges and allocates nothing per sample
/// beyond the returned value.
public enum MemoryReader {
    public static func machineInfo() -> MachineInfo {
        MachineInfo(
            model: sysctlString("hw.model") ?? "Mac",
            osVersion: sysctlString("kern.osproductversion") ?? ProcessInfo.processInfo.operatingSystemVersionString,
            totalMemory: sysctlUInt64("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory,
            logicalCPUs: Int(sysctlUInt64("hw.logicalcpu") ?? UInt64(ProcessInfo.processInfo.processorCount)),
            pageSize: UInt64(vm_kernel_page_size)
        )
    }

    public static func read(pageSize: UInt64 = UInt64(vm_kernel_page_size)) -> MemorySample? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result: kern_return_t = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let page = pageSize
        let total = sysctlUInt64("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory

        let free = UInt64(stats.free_count) * page
        let speculative = UInt64(stats.speculative_count) * page
        let purgeable = UInt64(stats.purgeable_count) * page
        let external = UInt64(stats.external_page_count) * page
        let internalPages = UInt64(stats.internal_page_count)
        let purgeablePages = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let app = appPages * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        let cached = external + purgeable + speculative

        // Keep the composition self-consistent even if the kernel counters drift between reads.
        var used = app &+ wired &+ compressed
        if used > total { used = total }

        let swap = swapUsage()
        let pressureLevel: Int32 = sysctlInt32("kern.memorystatus_vm_pressure_level") ?? 0

        return MemorySample(
            total: total,
            app: app,
            wired: wired,
            compressed: compressed,
            cached: cached,
            free: free,
            swapTotal: swap.total,
            swapUsed: swap.used,
            pressure: MemoryPressure(level: pressureLevel)
        )
    }

    public static func swapUsage() -> (total: UInt64, used: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return (0, 0) }
        return (UInt64(usage.xsu_total), UInt64(usage.xsu_used))
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    static func sysctlInt32(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}
