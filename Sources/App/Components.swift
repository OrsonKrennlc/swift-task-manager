import SwiftUI
import Charts
import TaskManagerCore

/// A single headline value with an optional unit and caption.
struct MetricReadout: View {
    let title: String
    let value: String
    var unit: String?
    var caption: String?
    var color: Color = .primary
    var symbol: String?
    /// Keeps the caption on one line, shrinking slightly when the column is narrow.
    var captionSingleLine = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(title)
            } icon: {
                if let symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(color)
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(captionSingleLine ? 1 : nil)
                    .minimumScaleFactor(captionSingleLine ? 0.75 : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A compact label/value row for detail cards.
struct StatRow: View {
    let label: String
    let value: String
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .monospacedDigit()
                .foregroundStyle(color)
                .multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}

/// A labelled horizontal meter for a 0...1 ratio.
struct RatioBar: View {
    let ratio: Double?
    var color: Color = .accentColor
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                Capsule(style: .continuous)
                    .fill(color)
                    .frame(width: max(0, min(1, ratio ?? 0)) * proxy.size.width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Time-series area/line chart with one or two series. Handles empty and missing data honestly.
struct SeriesChart: View {
    struct Series: Identifiable {
        let id: String
        let name: String
        let color: Color
        let value: (MetricPoint) -> Double?
    }

    let points: [MetricPoint]
    let series: [Series]
    var yMaximum: Double?
    var yUnit: String = ""
    var formatValue: (Double) -> String = { String(format: "%.1f", $0) }
    var formatAxis: (Double) -> String = { String(format: "%.0f", $0) }
    var height: CGFloat = 220

    private var hasData: Bool {
        points.contains { point in
            series.contains { $0.value(point) != nil }
        }
    }

    private var domainMax: Double {
        if let yMaximum { return yMaximum }
        let values = points.flatMap { point in series.compactMap { $0.value(point) } }
        return (values.max() ?? 1).niceAxisMaximum(minimum: 1)
    }

    var body: some View {
        Group {
            if points.isEmpty || !hasData {
                ContentUnavailableView {
                    Label(L10n.t("暂无数据"), systemImage: "waveform.path.ecg")
                } description: {
                    Text(L10n.t("等待采样数据。收到第一个样本后曲线会出现在这里。"))
                }
                .frame(height: height)
            } else {
                chart
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    private var chart: some View {
        let xDomain = xDomain
        return Chart {
            ForEach(series) { item in
                ForEach(points) { point in
                    if let value = item.value(point) {
                        AreaMark(
                            x: .value(L10n.t("时间"), point.date),
                            y: .value(item.name, value),
                            series: .value(L10n.t("序列"), item.id),
                            stacking: .unstacked
                        )
                        .foregroundStyle(LinearGradient(colors: [item.color.opacity(0.28), item.color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    }
                }
                ForEach(points) { point in
                    if let value = item.value(point) {
                        LineMark(
                            x: .value(L10n.t("时间"), point.date),
                            y: .value(item.name, value),
                            series: .value(L10n.t("序列"), item.id)
                        )
                        .foregroundStyle(item.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    }
                }
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: 0...domainMax)
        .chartXAxis {
            AxisMarks(preset: .aligned, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel(format: .dateTime.hour().minute().second(), orientation: .horizontal)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(formatAxis(number))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartLegend(position: .top, alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ForEach(series) { item in
                    HStack(spacing: 5) {
                        Circle().fill(item.color).frame(width: 7, height: 7)
                        Text(item.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(height: height)
        .animation(nil, value: points.last?.sequence)
    }

    private var xDomain: ClosedRange<Date> {
        let end = points.last?.date ?? Date()
        let start = max(points.first?.date ?? end, end.addingTimeInterval(-windowSeconds))
        if end.timeIntervalSince(start) < 1 { return start.addingTimeInterval(-1)...end }
        return start...end
    }

    private var windowSeconds: TimeInterval {
        guard let first = points.first?.date, let last = points.last?.date else { return 60 }
        return max(30, last.timeIntervalSince(first))
    }

    private var accessibilitySummary: String {
        let latest = points.last.map { point in
            series.compactMap { item in
                item.value(point).map { "\(item.name) \(formatValue($0))\(yUnit)" }
            }.joined(separator: L10n.t("，"))
        } ?? ""
        return latest.isEmpty ? L10n.t("暂无数据") : L10n.f("最新：%@", [latest])
    }
}

/// A compact sparkline for overview tiles. Draws without axes to stay light.
struct Sparkline: View {
    let values: [Double]
    var color: Color
    var maximum: Double?

    var body: some View {
        GeometryReader { proxy in
            let maxValue = maximum ?? max((values.max() ?? 1) * 1.15, 0.0001)
            let count = values.count
            if count >= 2 {
                let stepX = proxy.size.width / CGFloat(count - 1)
                let points = values.enumerated().map { index, value in
                    CGPoint(x: CGFloat(index) * stepX, y: proxy.size.height * (1 - CGFloat(max(0, min(1, value / maxValue)))))
                }
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        for point in points { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))

                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() { path.addLine(to: point) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
            } else {
                Rectangle().fill(Color.clear)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Hardware CPU/GPU occupancy bar grid used on CPU and GPU pages.
struct CoreGrid: View {
    let cores: [CPUCoreSample]
    let color: Color

    private let columns = [GridItem(.adaptive(minimum: 116, maximum: 180), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(cores, id: \.id) { core in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(L10n.f("核心 %@", ["\(core.id)"]))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Fmt.percent(core.usage))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    RatioBar(ratio: core.usage, color: color, height: 5)
                    Text(Fmt.frequency(core.frequencyMHz))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(L10n.f("核心 %@，占用 %@，频率 %@", ["\(core.id)", Fmt.percent(core.usage), Fmt.frequency(core.frequencyMHz)])))
            }
        }
    }
}

/// Frequency residency histogram (DVFM states) for a CPU cluster or the GPU.
struct ResidencyChart: View {
    let buckets: [FrequencyBucket]
    var color: Color
    var title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            if buckets.isEmpty {
                Text(L10n.t("此硬件未报告频率驻留数据。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Chart(buckets, id: \.frequency) { bucket in
                    BarMark(
                        x: .value(L10n.t("频率"), bucket.frequency),
                        y: .value(L10n.t("驻留"), bucket.ratio)
                    )
                    .foregroundStyle(color.gradient)
                    .cornerRadius(3)
                }
                .chartXScale(domain: xDomain)
                .chartYScale(domain: 0...max(0.05, (buckets.map(\.ratio).max() ?? 0.1).niceAxisMaximum(minimum: 0.05)))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel {
                            if let mhz = value.as(Double.self) {
                                Text(Fmt.shortFrequency(mhz))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel {
                            if let ratio = value.as(Double.self) {
                                Text(Fmt.percent(ratio))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(height: 120)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(L10n.f("%@，共 %@ 个频率档位", [title, "\(buckets.count)"])))
            }
        }
    }

    private var xDomain: ClosedRange<Double> {
        let frequencies = buckets.map(\.frequency)
        let low = frequencies.min() ?? 0
        let high = frequencies.max() ?? 1000
        let pad = max((high - low) * 0.08, 20)
        return (low - pad)...(high + pad)
    }
}
