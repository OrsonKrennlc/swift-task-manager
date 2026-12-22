import Foundation
import SwiftUI
import TaskManagerCore

enum Fmt {
    private static let byteRateFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    static func percent(_ ratio: Double?, digits: Int = 0) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        return String(format: "%.\(digits)f%%", max(0, min(1, ratio)) * 100)
    }

    static func watts(_ value: Double?, digits: Int = 2) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 10 { return String(format: "%.1f W", value) }
        return String(format: "%.\(digits)f W", value)
    }

    static func frequency(_ mhz: Double?) -> String {
        guard let mhz, mhz.isFinite, mhz > 0 else { return "—" }
        if mhz >= 1000 { return String(format: "%.2f GHz", mhz / 1000) }
        return String(format: "%.0f MHz", mhz)
    }

    /// Compact axis label: two significant digits keep neighbouring frequency ticks from colliding.
    static func shortFrequency(_ mhz: Double) -> String {
        if mhz >= 1000 { return String(format: "%.2gG", mhz / 1000) }
        return String(format: "%.3gM", mhz)
    }

    static func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        return byteRateFormatter.string(fromByteCount: Int64(clamping: value))
    }

    static func byteRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite else { return "—" }
        return byteRateFormatter.string(fromByteCount: Int64(max(0, bytesPerSecond))) + "/s"
    }

    static func compactRate(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= 1_073_741_824 { return String(format: "%.1f GB/s", value / 1_073_741_824) }
        if value >= 1_048_576 { return String(format: "%.1f MB/s", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.0f KB/s", value / 1024) }
        return String(format: "%.0f B/s", value)
    }

    static func rateAxis(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value == 0 { return "0" }
        if value >= 1_073_741_824 { return String(format: "%.1fG", value / 1_073_741_824) }
        if value >= 1_048_576 { return String(format: "%.1fM", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.0fK", value / 1024) }
        return String(format: "%.0fB", value)
    }

    static func ops(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 1000 { return L10n.f("%.1fk 次/秒", value / 1000) }
        return L10n.f("%.0f 次/秒", value)
    }

    static func packetRate(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        if value >= 1000 { return L10n.f("%.1fk 个/秒", value / 1000) }
        return L10n.f("%.0f 个/秒", value)
    }

    static func temperature(_ celsius: Double?) -> String {
        guard let celsius, celsius.isFinite else { return "—" }
        return String(format: "%.0f°C", celsius)
    }

    /// Fan speed without a unit, e.g. "1200" or "0".
    static func fanRPM(_ rpm: Double?) -> String {
        guard let rpm, rpm.isFinite else { return "—" }
        return String(format: "%.0f", max(0, rpm))
    }

    /// Two-line menu bar rate, e.g. "13.8 K/s" (matches system menu bar extras).
    static func menuBarRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite else { return "—" }
        let value = max(0, bytesPerSecond)
        if value >= 1_073_741_824 { return String(format: "%.1f G/s", value / 1_073_741_824) }
        if value >= 1_048_576 { return String(format: "%.1f M/s", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.1f K/s", value / 1024) }
        return String(format: "%.0f B/s", value)
    }

    /// Very short byte-rate label for the menu bar (no "/s" suffix).
    static func shortRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite else { return "—" }
        let value = max(0, bytesPerSecond)
        if value >= 1_073_741_824 { return String(format: "%.1fG", value / 1_073_741_824) }
        if value >= 1_048_576 { return String(format: "%.1fM", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.0fK", value / 1024) }
        return String(format: "%.0fB", value)
    }

    static func clock(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: L10n.language.locale).hour().minute().second()
        return date.formatted(style)
    }
}

extension SampleRate {
    /// Localized label for pickers and the status badge. (`SampleRate.label` in Core stays language-neutral
    /// so the helper binary does not depend on the UI language.)
    var localizedLabel: String {
        switch self {
        case .fast: L10n.t("0.5 秒")
        case .normal: L10n.t("1 秒")
        case .relaxed: L10n.t("2 秒")
        case .low: L10n.t("5 秒")
        }
    }
}

extension Double {
    /// Rounds up to a friendly axis maximum (1, 2, 5 × 10ⁿ) with a little headroom.
    func niceAxisMaximum(minimum: Double = 1) -> Double {
        let value = max(self * 1.15, minimum)
        let exponent = floor(log10(value))
        let base = pow(10, exponent)
        let fraction = value / base
        let nice: Double
        switch fraction {
        case ...1: nice = 1
        case ...2: nice = 2
        case ...5: nice = 5
        default: nice = 10
        }
        return nice * base
    }
}
