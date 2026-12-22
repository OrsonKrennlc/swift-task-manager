import AppKit
import SwiftUI
import Combine
import TaskManagerCore

/// Owns the menu bar status item: compact graphics or text readouts, and a popover with the current values.
@MainActor
final class MenuBarController: NSObject {
    private let model: MonitorModel
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var lastRenderAt = Date.distantPast

    private static let graphicsSize = NSSize(width: 14, height: 14)
    private static let graphicsSpacing: CGFloat = 4

    init(model: MonitorModel) {
        self.model = model
        super.init()
        model.$menuBarEnabled
            .sink { [weak self] enabled in
                Task { @MainActor in self?.setEnabled(enabled) }
            }
            .store(in: &cancellables)
        model.$menuBarDisplayMode
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            .store(in: &cancellables)
        model.$menuBarGraphicsSlots
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            .store(in: &cancellables)
        model.$menuBarTextSlots
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            .store(in: &cancellables)
        model.$languageRevision
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            .store(in: &cancellables)
        // Sampling updates are coalesced by MonitorModel.publish(); refresh at the configured interval.
        model.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh(force: false) }
            }
            .store(in: &cancellables)
    }

    private func setEnabled(_ enabled: Bool) {
        if enabled {
            if statusItem == nil { createStatusItem() }
            refresh(force: true)
        } else if let item = statusItem {
            if let popover, popover.isShown { popover.performClose(nil) }
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            popover = nil
        }
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
            button.toolTip = "TaskManager"
        }
        statusItem = item
    }

    // MARK: Rendering

    private func refresh(force: Bool) {
        guard model.menuBarEnabled, let button = statusItem?.button else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastRenderAt) < model.menuBarRefreshInterval.seconds { return }
        lastRenderAt = now

        let latest = model.latest
        switch model.menuBarDisplayMode {
        case .graphics:
            let image = graphicsImage(latest: latest)
            button.image = image
            button.imagePosition = image == nil ? .noImage : .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
        case .text:
            button.image = nil
            button.imagePosition = .noImage
            button.attributedTitle = textTitle(latest: latest)
        }
        statusItem?.length = NSStatusItem.variableLength
        updatePopoverIfNeeded()
    }

    private func metricValue(_ metric: MenuBarMetric, latest: PerformanceSnapshot?) -> Double? {
        switch metric {
        case .none: return nil
        case .cpu: return latest?.power.cpuUsage
        case .gpu: return latest?.power.gpu?.activeRatio
        case .network:
            guard let network = latest?.power.network else { return nil }
            return (network.bytesInPerSecond) + (network.bytesOutPerSecond)
        case .temperature: return latest?.temperatureC
        }
    }

    /// Graphics mode: up to three small icons laid out tightly, no text.
    private func graphicsImage(latest: PerformanceSnapshot?) -> NSImage? {
        let slots = model.menuBarGraphicsSlots
        let visible = slots.filter { $0 != .none }
        guard !visible.isEmpty else { return nil }
        let spacing = Self.graphicsSpacing
        let width = CGFloat(visible.count) * Self.graphicsSize.width + CGFloat(visible.count - 1) * spacing
        let size = NSSize(width: width, height: Self.graphicsSize.height)
        let image = NSImage(size: size, flipped: false) { _ in
            for (index, metric) in visible.enumerated() {
                let x = CGFloat(index) * (Self.graphicsSize.width + spacing)
                let rect = NSRect(x: x, y: 0, width: Self.graphicsSize.width, height: Self.graphicsSize.height)
                Self.drawGraphics(metric: metric, value: self.metricValue(metric, latest: latest), in: rect, latest: latest)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawGraphics(metric: MenuBarMetric, value: Double?, in rect: NSRect, latest: PerformanceSnapshot?) {
        switch metric {
        case .cpu, .gpu:
            let color: NSColor = metric == .cpu ? .controlAccentColor : .systemIndigo
            let ratio = max(0, min(1, value ?? 0))
            let lineWidth: CGFloat = 1.8
            let inset = lineWidth / 2 + 0.5
            let ringRect = rect.insetBy(dx: inset, dy: inset)
            let track = NSBezierPath(ovalIn: ringRect)
            track.lineWidth = lineWidth
            (value == nil ? NSColor.tertiaryLabelColor : color.withAlphaComponent(0.22)).setStroke()
            track.stroke()
            if value != nil, ratio > 0.001 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: ringRect.midX, y: ringRect.midY),
                              radius: ringRect.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * ratio, clockwise: true)
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .round
                color.setStroke()
                arc.stroke()
            }
        case .network:
            let down = latest?.power.network?.bytesInPerSecond ?? 0
            let up = latest?.power.network?.bytesOutPerSecond ?? 0
            let available = latest?.power.network != nil
            let maxValue = max(down, up, 1)
            // Two thin vertical bars: left = download, right = upload.
            let barWidth: CGFloat = 3.2
            let gap: CGFloat = 2.6
            let total = barWidth * 2 + gap
            let x0 = rect.midX - total / 2
            let baseY = rect.minY + 1
            let fullHeight = rect.height - 2
            func bar(value: Double, x: CGFloat, color: NSColor) {
                let fraction = available ? max(0.08, min(1, value / maxValue)) : 0.08
                let height = max(2, fullHeight * CGFloat(fraction))
                let path = NSBezierPath(roundedRect: NSRect(x: x, y: baseY, width: barWidth, height: height), xRadius: 1, yRadius: 1)
                (available ? color : NSColor.tertiaryLabelColor).setFill()
                path.fill()
            }
            bar(value: down, x: x0, color: .systemBlue)
            bar(value: up, x: x0 + barWidth + gap, color: .systemPurple)
        case .temperature:
            let color = temperatureColor(value)
            // Thermometer: stem + bulb, liquid height follows the temperature (20...100 °C).
            let fraction: CGFloat
            if let value { fraction = CGFloat(max(0.12, min(1, (value - 20) / 80))) } else { fraction = 0.12 }
            let stemWidth: CGFloat = 4.2
            let stemRect = NSRect(x: rect.midX - stemWidth / 2, y: rect.minY + 3.2, width: stemWidth, height: rect.height - 4.6)
            let stem = NSBezierPath(roundedRect: stemRect, xRadius: stemWidth / 2, yRadius: stemWidth / 2)
            (value == nil ? NSColor.tertiaryLabelColor.withAlphaComponent(0.35) : color.withAlphaComponent(0.25)).setFill()
            stem.fill()
            let fillHeight = max(stemWidth, (stemRect.height) * fraction)
            let fillRect = NSRect(x: stemRect.minX + 0.9, y: stemRect.minY + 0.9, width: stemWidth - 1.8, height: max(2, fillHeight - 1.8))
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: (stemWidth - 1.8) / 2, yRadius: (stemWidth - 1.8) / 2)
            (value == nil ? NSColor.tertiaryLabelColor : color).setFill()
            fill.fill()
            let bulbRadius: CGFloat = 3.1
            let bulb = NSBezierPath(ovalIn: NSRect(x: rect.midX - bulbRadius, y: rect.minY + 0.6, width: bulbRadius * 2, height: bulbRadius * 2))
            (value == nil ? NSColor.tertiaryLabelColor : color).setFill()
            bulb.fill()
        case .none:
            break
        }
    }

    private static func temperatureColor(_ celsius: Double?) -> NSColor {
        guard let celsius else { return .tertiaryLabelColor }
        if celsius >= 90 { return .systemRed }
        if celsius >= 75 { return .systemOrange }
        return .systemGreen
    }

    /// Text mode: up to two monospaced readouts. The network slot stacks download above upload.
    private func textTitle(latest: PerformanceSnapshot?) -> NSAttributedString {
        let slots = model.menuBarTextSlots
        let visible = slots.filter { $0 != .none }
        guard !visible.isEmpty else { return NSAttributedString(string: "") }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
        ]
        let result = NSMutableAttributedString()
        for (index, metric) in visible.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: " ", attributes: attributes))
            }
            result.append(textSegment(metric: metric, latest: latest, attributes: attributes))
        }
        return result
    }

    private func textSegment(metric: MenuBarMetric, latest: PerformanceSnapshot?, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        switch metric {
        case .cpu:
            let value = latest?.power.cpuUsage
            return NSAttributedString(string: "CPU \(value.map { Fmt.percent($0) } ?? "—")", attributes: attributes)
        case .gpu:
            let value = latest?.power.gpu?.activeRatio
            return NSAttributedString(string: "GPU \(value.map { Fmt.percent($0) } ?? "—")", attributes: attributes)
        case .temperature:
            return NSAttributedString(string: Fmt.temperature(latest?.temperatureC), attributes: attributes)
        case .network:
            let down = latest?.power.network.map { Fmt.shortRate($0.bytesInPerSecond) } ?? "—"
            let up = latest?.power.network.map { Fmt.shortRate($0.bytesOutPerSecond) } ?? "—"
            // Stacked layout: download on top, upload underneath, each on its own line.
            let stacked = "↓\(down)\n↑\(up)"
            return NSAttributedString(string: stacked, attributes: attributes)
        case .none:
            return NSAttributedString(string: "", attributes: attributes)
        }
    }

    // MARK: Popover

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        let popover = self.popover ?? NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 240, height: 230)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView()
                .environmentObject(model)
                .environmentObject(model.helper)
        )
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updatePopoverIfNeeded() {
        // SwiftUI observes MonitorModel inside the popover; nothing to push here.
    }
}

/// Small summary panel shown when the menu bar indicator is clicked.
struct MenuBarPopoverView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TaskManager")
                    .font(.headline)
                Spacer()
                statusDot
            }
            Divider()
            metricRow(L10n.t("CPU 负载"), value: Fmt.percent(model.latest?.power.cpuUsage), color: Palette.cpu)
            metricRow(L10n.t("GPU 负载"), value: Fmt.percent(model.latest?.power.gpu?.activeRatio), color: Palette.gpu)
            metricRow(L10n.t("网络"), value: "↓ \(Fmt.shortRate(model.latest?.power.network?.bytesInPerSecond))  ↑ \(Fmt.shortRate(model.latest?.power.network?.bytesOutPerSecond))", color: Palette.network)
            metricRow(L10n.t("温度"), value: Fmt.temperature(model.temperatureC), color: Palette.thermal)
            metricRow(L10n.t("内存"), value: Fmt.percent(model.latest?.memory?.usageRatio), color: Palette.memory)
            Divider()
            HStack(spacing: 8) {
                Button(L10n.t("打开主窗口")) {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "TaskManager" }?.makeKeyAndOrderFront(nil)
                }
                .buttonStyle(.borderedProminent)
                Button(model.isRunning ? L10n.t("暂停") : L10n.t("继续")) {
                    if model.isRunning {
                        model.toggleSamplingPaused()
                    } else {
                        model.reconcileSampling()
                    }
                }
                Spacer()
                Button(L10n.t("退出")) {
                    NSApp.terminate(nil)
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 240)
    }

    private var statusDot: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(model.isRunning ? Color.green : Color.secondary)
                .frame(width: 7, height: 7)
            Text(model.isRunning ? L10n.t("采样中") : L10n.t("已暂停"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func metricRow(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.callout.monospacedDigit())
                .foregroundStyle(color)
        }
    }
}
