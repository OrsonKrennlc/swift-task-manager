import Foundation
import IOKit

/// Reads CPU die temperatures from the AppleSMC. Runs inside the root helper, so it needs no extra rights.
/// Sensor keys differ per chip; the tables follow Stats' well-known sensor map and fall back gracefully
/// (an unknown chip or a machine without an SMC simply returns nil).
final class SMCTemperature {
    private var connection: io_connect_t = 0
    private var formats: [String: (size: UInt32, type: UInt32)?] = [:]
    private lazy var cpuSensors: [String] = Self.cpuSensorKeys()
    private lazy var validSensors: [String] = cpuSensors.filter { value($0) != nil }

    init() {
        let device = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard device != 0 else { return }
        defer { IOObjectRelease(device) }
        if IOServiceOpen(device, mach_task_self_, 0, &connection) != KERN_SUCCESS {
            connection = 0
        }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    /// Average CPU die temperature in degrees Celsius, rounded to 1 decimal place, or nil when unavailable.
    func cpuTemperature() -> Double? {
        guard connection != 0 else { return nil }
        let sensors = validSensors
        guard !sensors.isEmpty else { return nil }
        let readings = sensors.compactMap { key -> Double? in
            guard let celsius = value(key), celsius > 5, celsius < 130 else { return nil }
            return celsius
        }
        guard !readings.isEmpty else { return nil }
        let average = readings.reduce(0, +) / Double(readings.count)
        return (average * 10).rounded() / 10
    }

    func value(_ key: String) -> Double? {
        guard connection != 0, key.utf8.count == 4 else { return nil }
        guard let format = format(of: key), let b = call(key, command: 5, size: format.size)?.suffix(32).map({ $0 }) else {
            return nil
        }
        let big = UInt16(b[0]) << 8 | UInt16(b[1])
        let type = String(decoding: withUnsafeBytes(of: format.type.bigEndian, Array.init), as: UTF8.self)
        let out: Double
        switch type {
        case "flt ": out = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
        case "ui8 ": out = Double(b[0])
        case "ui16": out = Double(big)
        case "ui32": out = Double(UInt32(big) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]))
        case "fpe2": out = Double(big) / 4
        case let t where t.hasPrefix("sp"):
            guard let bits = t.last?.hexDigitValue else { return nil }
            out = Double(Int16(bitPattern: big)) / Double(1 << bits)
        default: return nil
        }
        return out.isFinite ? out : nil
    }

    private func format(of key: String) -> (size: UInt32, type: UInt32)? {
        if let known = formats[key] { return known }
        let info = call(key, command: 9, size: 0)?.withUnsafeBytes { raw -> (size: UInt32, type: UInt32) in
            (raw.load(fromByteOffset: 28, as: UInt32.self), raw.load(fromByteOffset: 32, as: UInt32.self))
        }
        let usable = info.flatMap { $0.size > 0 && $0.size <= 32 ? $0 : nil }
        formats[key] = .some(usable)
        return usable
    }

    private func call(_ key: String, command: UInt8, size: UInt32) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: 80)
        var output = input
        var outputSize = output.count
        input.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, toByteOffset: 0, as: UInt32.self)
            raw.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
            raw[42] = command
        }
        let result = IOConnectCallStructMethod(connection, 2, input, input.count, &output, &outputSize)
        return result == KERN_SUCCESS && output[40] == 0 ? output : nil
    }

    private static func cpuSensorKeys() -> [String] {
        let brand = sysctlString("machdep.cpu.brand_string") ?? ""
        guard brand.hasPrefix("Apple") else { return [] }
        let chip = brand.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let big = brand.hasSuffix("Pro") || brand.hasSuffix("Max") || brand.hasSuffix("Ultra")
        func keys(_ string: String) -> [String] { string.split(separator: " ").map(String.init) }
        switch chip {
        case "M1":
            return keys("Tp09 Tp0T Tp01 Tp05 Tp0D Tp0H Tp0L Tp0P Tp0X Tp0b")
        case "M2":
            return keys("Tp1h Tp1t Tp1p Tp1l Tp01 Tp05 Tp09 Tp0D Tp0X Tp0b Tp0f Tp0j")
        case "M3":
            return keys("Te05 Te0L Te0P Te0S Tf04 Tf09 Tf0A Tf0B Tf0D Tf0E Tf44 Tf49 Tf4A Tf4B Tf4D Tf4E")
        case "M4":
            return keys("Te05 Te0S Te09 Te0H Tp01 Tp05 Tp09 Tp0D Tp0V Tp0Y Tp0b Tp0e")
        case "M5":
            let rest = "Tp0O Tp0R Tp0U Tp0X Tp0a Tp0d Tp0g Tp0j Tp0m Tp0p Tp0u Tp0y"
            return keys(big ? "Tp00 Tp04 Tp08 Tp0C Tp0G Tp0K" : rest + " Tp00 Tp04 Tp08 Tp0C Tp0G Tp0K")
        case "M6":
            return keys("Te07 Te08 Te09 Te0c Te0h Te0i Tp0m Tp0L Tp0I Tp0d Tp0E Tp0G Tp0b Tp05 Tp0j Tp0g Tp09 Tp07")
        default:
            // Unknown Apple Silicon: probe a conservative generic set.
            return keys("Tp09 Tp0T Tp01 Tp05 Tp0D Tp0H Tp0L Tp0P Tp0X Tp0b Tp1h Tp1t Tp1p Tp1l Te05 Te0S")
        }
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
