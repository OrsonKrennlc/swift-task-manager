import SwiftUI
import Charts
import TaskManagerCore

// MARK: - Overview

struct OverviewView: View {
    @EnvironmentObject private var model: MonitorModel

    private let columns = [GridItem(.adaptive(minimum: 290, maximum: 520), spacing: 14)]

    var body: some View {
        ScrollView {
            let points = model.points()
            let latest = model.latest
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                CPUTile(points: points, latest: latest)
                GPUTile(points: points, latest: latest)
                MemoryTile(points: points, latest: latest)
                DiskTile(points: points, latest: latest)
                NetworkTile(points: points, latest: latest)
                PowerTile(points: points, latest: latest)
                ThermalTile(latest: latest, temperature: latest?.temperatureC)
                SamplingTile(latest: latest)
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private func recentValues(_ points: [MetricPoint], _ keyPath: KeyPath<MetricPoint, Double?>, limit: Int = 48) -> [Double] {
    points.suffix(limit).compactMap { $0[keyPath: keyPath] }
}

/// Per-point sum of two optional series (for example disk read + write), so the sparkline shows one time-ordered
/// total instead of two series concatenated end to end.
private func recentSums(_ points: [MetricPoint],
                        _ first: KeyPath<MetricPoint, Double?>,
                        _ second: KeyPath<MetricPoint, Double?>,
                        limit: Int = 48) -> [Double] {
    points.suffix(limit).compactMap { point in
        let a = point[keyPath: first]
        let b = point[keyPath: second]
        guard a != nil || b != nil else { return nil }
        return (a ?? 0) + (b ?? 0)
    }
}

private struct OverviewTile<Content: View>: View {
    let title: String
    let symbol: String
    let color: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }
}

private struct CPUTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: "CPU", symbol: "cpu", color: Palette.cpu) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("总占用"),
                    value: Fmt.percent(latest?.power.cpuUsage),
                    caption: L10n.f("平均 %@", [Fmt.frequency(latest?.power.averageCPUFrequencyMHz)])
                )
                Sparkline(values: recentValues(points, \.cpuUsage), color: Palette.cpu, maximum: 1)
                    .frame(width: 110, height: 36)
            }
            if let clusters = latest?.power.clusters, !clusters.isEmpty {
                VStack(spacing: 6) {
                    ForEach(clusters, id: \.name) { cluster in
                        HStack(spacing: 8) {
                            Text(cluster.name.replacingOccurrences(of: "-Cluster", with: ""))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .leading)
                            RatioBar(ratio: cluster.usage, color: Palette.cpu)
                            Text(Fmt.percent(cluster.usage))
                                .font(.caption.monospacedDigit())
                                .frame(width: 38, alignment: .trailing)
                            Text(Fmt.frequency(cluster.frequencyMHz))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }
}

private struct GPUTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: "GPU", symbol: "sparkles.rectangle.stack", color: Palette.gpu) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("活跃度"),
                    value: Fmt.percent(latest?.power.gpu?.activeRatio),
                    caption: "\(Fmt.frequency(latest?.power.gpu?.frequencyMHz)) · \(Fmt.watts(latest?.power.gpuPower))"
                )
                Sparkline(values: recentValues(points, \.gpuActive), color: Palette.gpu, maximum: 1)
                    .frame(width: 110, height: 36)
            }
        }
    }
}

private struct MemoryTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: L10n.t("内存"), symbol: "memorychip", color: Palette.memory) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("已使用"),
                    value: Fmt.percent(latest?.memory?.usageRatio),
                    caption: "\(Fmt.bytes(latest?.memory?.used)) / \(Fmt.bytes(latest?.memory?.total))"
                )
                Sparkline(values: recentValues(points, \.memoryRatio), color: Palette.memory, maximum: 1)
                    .frame(width: 110, height: 36)
            }
            if let memory = latest?.memory {
                MemoryCompositionBar(memory: memory)
                HStack(spacing: 12) {
                    Label(L10n.f("App %@", [Fmt.bytes(memory.app)]), systemImage: "square.fill").foregroundStyle(Palette.memory)
                    Label(L10n.f("联动 %@", [Fmt.bytes(memory.wired)]), systemImage: "square.fill").foregroundStyle(.purple)
                    Label(L10n.f("压缩 %@", [Fmt.bytes(memory.compressed)]), systemImage: "square.fill").foregroundStyle(.orange)
                }
                .font(.caption2)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DiskTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: L10n.t("磁盘"), symbol: "internaldrive", color: Palette.disk) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("读写合计"),
                    value: Fmt.byteRate((latest?.power.disk?.readBytesPerSecond ?? 0) + (latest?.power.disk?.writeBytesPerSecond ?? 0)),
                    caption: L10n.f("读 %@ · 写 %@", [Fmt.byteRate(latest?.power.disk?.readBytesPerSecond), Fmt.byteRate(latest?.power.disk?.writeBytesPerSecond)])
                )
                Sparkline(
                    values: recentSums(points, \.diskRead, \.diskWrite),
                    color: Palette.disk
                )
                .frame(width: 110, height: 36)
            }
        }
    }
}

private struct NetworkTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: L10n.t("网络"), symbol: "network", color: Palette.network) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("吞吐"),
                    value: Fmt.byteRate((latest?.power.network?.bytesInPerSecond ?? 0) + (latest?.power.network?.bytesOutPerSecond ?? 0)),
                    caption: "↓ \(Fmt.byteRate(latest?.power.network?.bytesInPerSecond)) · ↑ \(Fmt.byteRate(latest?.power.network?.bytesOutPerSecond))"
                )
                Sparkline(
                    values: recentSums(points, \.netIn, \.netOut),
                    color: Palette.network
                )
                .frame(width: 110, height: 36)
            }
        }
    }
}

private struct PowerTile: View {
    let points: [MetricPoint]
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: L10n.t("功耗"), symbol: "bolt", color: Palette.power) {
            HStack(alignment: .bottom, spacing: 12) {
                MetricReadout(
                    title: L10n.t("整机估算"),
                    value: Fmt.watts(latest?.power.combinedPower),
                    caption: powerBreakdown(latest?.power),
                    captionSingleLine: true
                )
                Sparkline(values: recentValues(points, \.combinedPower), color: Palette.power)
                    .frame(width: 110, height: 36)
            }
        }
    }
}

/// One-line power breakdown with a single trailing unit, so the caption does not wrap mid-value.
private func powerBreakdown(_ power: PowerSample?) -> String {
    func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return value >= 10 ? String(format: "%.1f", value) : String(format: "%.2f", value)
    }
    guard let power else { return "CPU — · GPU — · ANE —" }
    return "CPU \(number(power.cpuPower)) · GPU \(number(power.gpuPower)) · ANE \(number(power.anePower)) W"
}

private struct ThermalTile: View {
    let latest: PerformanceSnapshot?
    let temperature: Double?

    var body: some View {
        OverviewTile(title: L10n.t("热压力"), symbol: "thermometer.medium", color: Palette.thermal) {
            let pressure = latest?.power.thermal
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(thermalLabel(pressure))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.thermalColor(pressure))
                Spacer()
                Image(systemName: "thermometer.sun")
                    .font(.title2)
                    .foregroundStyle(Palette.thermalColor(pressure))
            }
            Text(L10n.f("CPU 温度 %@", [Fmt.temperature(temperature)]))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(L10n.t("由 powermetrics 报告的系统热压力等级。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func thermalLabel(_ pressure: ThermalPressure?) -> String {
        switch pressure {
        case .nominal: L10n.t("正常")
        case .moderate: L10n.t("中等")
        case .heavy: L10n.t("偏高")
        case .trapping: L10n.t("严重")
        case .sleeping: L10n.t("休眠")
        default: "—"
        }
    }
}

private struct SamplingTile: View {
    let latest: PerformanceSnapshot?

    var body: some View {
        OverviewTile(title: L10n.t("采样"), symbol: "waveform.path.ecg", color: .secondary) {
            MetricReadout(
                title: L10n.t("样本窗口"),
                value: latest.map { String(format: "%.2f", $0.power.elapsed) } ?? "—",
                unit: L10n.t("秒"),
                caption: latest.map { L10n.f("时间 %@ · 序列 #%@", [Fmt.clock($0.date), "\($0.sequence)"]) } ?? L10n.t("等待首个样本")
            )
            Text(L10n.t("性能数据来自 powermetrics 与内核计数器；进程列表位于侧栏的“进程”页，可结束当前用户的普通进程。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Proportional stacked bar of memory composition.
struct MemoryCompositionBar: View {
    let memory: MemorySample

    var body: some View {
        GeometryReader { proxy in
            let total = max(Double(memory.total), 1)
            let segments: [(Double, Color)] = [
                (Double(memory.app) / total, Palette.memory),
                (Double(memory.wired) / total, .purple),
                (Double(memory.compressed) / total, .orange),
                (Double(memory.cached) / total, .blue.opacity(0.55)),
                (Double(memory.free) / total, Color.primary.opacity(0.08)),
            ]
            HStack(spacing: 1) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Rectangle()
                        .fill(segment.1)
                        .frame(width: max(0, proxy.size.width * segment.0))
                }
            }
            .clipShape(Capsule(style: .continuous))
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

// MARK: - CPU

struct CPUPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let power = model.latest?.power
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], alignment: .leading, spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("总占用"), value: Fmt.percent(power?.cpuUsage), color: Palette.cpu, symbol: "cpu")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("平均频率"), value: Fmt.frequency(power?.averageCPUFrequencyMHz), color: Palette.cpu, symbol: "speedometer")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("CPU 功耗"), value: Fmt.watts(power?.cpuPower), color: Palette.cpu, symbol: "bolt")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("温度"), value: Fmt.temperature(model.temperatureC), color: Palette.thermal, symbol: "thermometer.medium")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("逻辑核心"), value: "\(power?.clusters.reduce(0) { $0 + $1.cores.count } ?? model.machine.logicalCPUs)", color: Palette.cpu, symbol: "square.grid.2x2")
                    }
                }

                SectionTitle(title: L10n.t("占用率"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [.init(id: "cpu", name: L10n.t("CPU 占用"), color: Palette.cpu, value: \.cpuUsage)],
                    yMaximum: 1,
                    yUnit: "%",
                    formatValue: { Fmt.percent($0) },
                    formatAxis: { "\(Int($0 * 100))%" }
                )
                .card()

                if let clusters = power?.clusters, !clusters.isEmpty {
                    SectionTitle(title: L10n.t("核心集群"), subtitle: L10n.t("性能核与能效核分别报告频率与占用"))
                    ForEach(clusters, id: \.name) { cluster in
                        ClusterCard(cluster: cluster)
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct ClusterCard: View {
    let cluster: CPUClusterSample

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label(clusterTitle, systemImage: clusterSymbol)
                    .font(.headline)
                    .foregroundStyle(Palette.cpu)
                Text(L10n.f("%@ 核", ["\(cluster.cores.count)"]))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L10n.f("占用 %@ · %@", [Fmt.percent(cluster.usage), Fmt.frequency(cluster.frequencyMHz)]))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            RatioBar(ratio: cluster.usage, color: Palette.cpu, height: 8)
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("各核心"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    CoreGrid(cores: cluster.cores, color: Palette.cpu)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ResidencyChart(buckets: cluster.residency, color: Palette.cpu, title: L10n.t("频率驻留"))
                    .frame(width: 300)
            }
            HStack(spacing: 16) {
                StatRow(label: L10n.t("最低频率"), value: Fmt.frequency(cluster.minFrequencyMHz))
                StatRow(label: L10n.t("最高频率"), value: Fmt.frequency(cluster.maxFrequencyMHz))
            }
            .frame(maxWidth: 420)
        }
        .card()
    }

    private var clusterTitle: String {
        let trimmed = cluster.name.replacingOccurrences(of: "-Cluster", with: "")
        switch trimmed {
        case "P": return L10n.t("性能核（P-Cluster）")
        case "E": return L10n.t("能效核（E-Cluster）")
        default: return cluster.name
        }
    }

    private var clusterSymbol: String {
        cluster.name.hasPrefix("P") ? "bolt.fill" : "leaf.fill"
    }
}

private struct MetricCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .card(padding: 14)
    }
}

// MARK: - GPU

struct GPUPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let gpu = model.latest?.power.gpu
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("活跃度"), value: Fmt.percent(gpu?.activeRatio), color: Palette.gpu, symbol: "sparkles.rectangle.stack")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("当前频率"), value: Fmt.frequency(gpu?.frequencyMHz), color: Palette.gpu, symbol: "speedometer")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("GPU 功耗"), value: Fmt.watts(model.latest?.power.gpuPower), color: Palette.gpu, symbol: "bolt")
                    }
                }

                SectionTitle(title: L10n.t("活跃度"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [.init(id: "gpu", name: L10n.t("GPU 活跃度"), color: Palette.gpu, value: \.gpuActive)],
                    yMaximum: 1,
                    yUnit: "%",
                    formatValue: { Fmt.percent($0) },
                    formatAxis: { "\(Int($0 * 100))%" }
                )
                .card()

                SectionTitle(title: L10n.t("频率驻留"), subtitle: L10n.t("GPU 在采样窗口内停留在各频率档位的时间比例"))
                ResidencyChart(buckets: gpu?.residency ?? [], color: Palette.gpu, title: L10n.t("GPU 频率档位"))
                    .card()
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Memory

struct MemoryPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let memory = model.latest?.memory
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("已使用"), value: Fmt.percent(memory?.usageRatio), caption: "\(Fmt.bytes(memory?.used)) / \(Fmt.bytes(memory?.total))", color: Palette.memory, symbol: "memorychip")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("App 内存"), value: Fmt.bytes(memory?.app), color: Palette.memory, symbol: "app.dashed")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("联动内存"), value: Fmt.bytes(memory?.wired), color: .purple, symbol: "lock.fill")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("已压缩"), value: Fmt.bytes(memory?.compressed), color: .orange, symbol: "archivebox")
                    }
                }

                SectionTitle(title: L10n.t("内存占用"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [.init(id: "mem", name: L10n.t("已用内存"), color: Palette.memory, value: \.memoryRatio)],
                    yMaximum: 1,
                    yUnit: "%",
                    formatValue: { Fmt.percent($0) },
                    formatAxis: { "\(Int($0 * 100))%" }
                )
                .card()

                SectionTitle(title: L10n.t("内存构成"), subtitle: L10n.t("数据直接来自 Mach 内核计数器，每收到一个样本刷新一次"))
                VStack(alignment: .leading, spacing: 14) {
                    if let memory {
                        MemoryCompositionBar(memory: memory)
                            .frame(height: 12)
                        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
                            GridRow {
                                CompositionLegend(color: Palette.memory, label: L10n.t("App 内存"), value: Fmt.bytes(memory.app))
                                CompositionLegend(color: .purple, label: L10n.t("联动内存"), value: Fmt.bytes(memory.wired))
                                CompositionLegend(color: .orange, label: L10n.t("已压缩"), value: Fmt.bytes(memory.compressed))
                            }
                            GridRow {
                                CompositionLegend(color: .blue.opacity(0.55), label: L10n.t("可缓存"), value: Fmt.bytes(memory.cached))
                                CompositionLegend(color: Color.primary.opacity(0.2), label: L10n.t("空闲"), value: Fmt.bytes(memory.free))
                                CompositionLegend(color: .clear, label: L10n.t("交换空间"), value: "\(Fmt.bytes(memory.swapUsed)) / \(Fmt.bytes(memory.swapTotal))")
                            }
                        }
                    } else {
                        Text(L10n.t("暂无内存数据。"))
                            .foregroundStyle(.secondary)
                    }
                }
                .card()

                HStack(spacing: 14) {
                    MetricCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("内存压力"))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(pressureLabel(memory?.pressure))
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(pressureColor(memory?.pressure))
                        }
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("交换空间"), value: "\(Fmt.bytes(memory?.swapUsed)) / \(Fmt.bytes(memory?.swapTotal))", color: .secondary, symbol: "arrow.left.arrow.right.square")
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func pressureLabel(_ pressure: MemoryPressure?) -> String {
        switch pressure {
        case .normal: L10n.t("正常")
        case .warning: L10n.t("偏高")
        case .critical: L10n.t("严重")
        default: "—"
        }
    }

    private func pressureColor(_ pressure: MemoryPressure?) -> Color {
        switch pressure {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        default: .secondary
        }
    }
}

private struct CompositionLegend: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

// MARK: - Disk

struct DiskPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let disk = model.latest?.power.disk
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("读取"), value: Fmt.byteRate(disk?.readBytesPerSecond), caption: Fmt.ops(disk?.readOpsPerSecond), color: Palette.disk, symbol: "arrow.down.circle")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("写入"), value: Fmt.byteRate(disk?.writeBytesPerSecond), caption: Fmt.ops(disk?.writeOpsPerSecond), color: Palette.disk, symbol: "arrow.up.circle")
                    }
                }

                SectionTitle(title: L10n.t("磁盘吞吐"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [
                        .init(id: "read", name: L10n.t("读取"), color: Palette.disk, value: \.diskRead),
                        .init(id: "write", name: L10n.t("写入"), color: .blue, value: \.diskWrite),
                    ],
                    yUnit: "B/s",
                    formatValue: { Fmt.compactRate($0) },
                    formatAxis: { Fmt.rateAxis($0) }
                )
                .card()
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Network

struct NetworkPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let network = model.latest?.power.network
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("下载"), value: Fmt.byteRate(network?.bytesInPerSecond), caption: Fmt.packetRate(network?.packetsInPerSecond), color: Palette.network, symbol: "arrow.down.circle")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("上传"), value: Fmt.byteRate(network?.bytesOutPerSecond), caption: Fmt.packetRate(network?.packetsOutPerSecond), color: Palette.network, symbol: "arrow.up.circle")
                    }
                }

                SectionTitle(title: L10n.t("网络吞吐"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [
                        .init(id: "in", name: L10n.t("下载"), color: Palette.network, value: \.netIn),
                        .init(id: "out", name: L10n.t("上传"), color: .purple, value: \.netOut),
                    ],
                    yUnit: "B/s",
                    formatValue: { Fmt.compactRate($0) },
                    formatAxis: { Fmt.rateAxis($0) }
                )
                .card()
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Power

struct PowerPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let power = model.latest?.power
            VStack(alignment: .leading, spacing: 18) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 14)], alignment: .leading, spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("整机估算"), value: Fmt.watts(power?.combinedPower), caption: "CPU + GPU + ANE", color: Palette.power, symbol: "bolt.fill")
                    }
                    MetricCard {
                        MetricReadout(title: "CPU", value: Fmt.watts(power?.cpuPower), color: Palette.cpu, symbol: "cpu")
                    }
                    MetricCard {
                        MetricReadout(title: "GPU", value: Fmt.watts(power?.gpuPower), color: Palette.gpu, symbol: "sparkles.rectangle.stack")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("神经网络引擎"), value: Fmt.watts(power?.anePower), color: .teal, symbol: "brain")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("风扇转速"), value: Fmt.fanRPM(model.fanRPM), unit: "RPM", color: Palette.fan, symbol: Symbol.resolve("fanblades", "wind"))
                    }
                }

                SectionTitle(title: L10n.t("功耗曲线"), subtitle: L10n.f("最近 %@，单位瓦特", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [
                        .init(id: "cpu", name: "CPU", color: Palette.cpu, value: \.cpuPower),
                        .init(id: "gpu", name: "GPU", color: Palette.gpu, value: \.gpuPower),
                        .init(id: "ane", name: "ANE", color: .teal, value: \.anePower),
                    ],
                    yUnit: "W",
                    formatValue: { Fmt.watts($0) },
                    formatAxis: { String(format: "%.1f W", $0) }
                )
                .card()

                Text(L10n.t("功耗为 powermetrics 报告的芯片内部电源轨读数，不含屏幕、存储与主板其他部件的功耗。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Battery

struct BatteryPageView: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        ScrollView {
            let points = model.points()
            let battery = model.latest?.power.battery
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    MetricCard {
                        MetricReadout(title: L10n.t("电量"), value: Fmt.percent(battery?.percentCharge.map { $0 / 100 }), color: Palette.battery, symbol: "battery.75percent")
                    }
                    MetricCard {
                        MetricReadout(title: L10n.t("整机估算功耗"), value: Fmt.watts(model.latest?.power.combinedPower), color: Palette.power, symbol: "bolt")
                    }
                }

                SectionTitle(title: L10n.t("电量曲线"), subtitle: L10n.f("最近 %@", [model.selectedRange.label]))
                SeriesChart(
                    points: points,
                    series: [.init(id: "battery", name: L10n.t("电量"), color: Palette.battery, value: \.batteryPercent)],
                    yMaximum: 100,
                    yUnit: "%",
                    formatValue: { String(format: "%.0f%%", $0) },
                    formatAxis: { "\(Int($0))%" }
                )
                .card()

                Text(L10n.t("powermetrics 仅提供当前电量百分比，不包含充电状态与循环次数。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
