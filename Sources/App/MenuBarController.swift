import AppKit
import CoreText
import SwiftUI
import Combine
import TaskManagerCore

/// Shared font and width rules for the two-line menu bar text readout. Every metric reserves the width
/// of its widest expected value so changing digits never make the status item jump around.
enum MenuBarTextMetrics {
    static func fonts(for metric: MenuBarMetric) -> (top: NSFont, bottom: NSFont) {
        let isNetwork = metric == .network
        let top = isNetwork
            ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            : NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let bottom = isNetwork
            ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            : NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular)
        return (top, bottom)
    }

    /// Widest representative strings for each metric, used only to measure a stable block width.
    private static func template(for metric: MenuBarMetric) -> (top: String, bottom: String) {
        switch metric {
        case .cpu: return ("100%", "CPU")
        case .gpu: return ("100%", "GPU")
        case .temperature: return ("100°C", "TEMP")
        case .fan: return ("8888", "RPM")
        case .network: return ("↑1023.9 M/s", "↓1023.9 M/s")
        case .none: return ("", "")
        }
    }

    private static func lineWidth(_ string: String, font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    static func fixedBlockWidth(for metric: MenuBarMetric) -> CGFloat {
        let fonts = fonts(for: metric)
        let strings = template(for: metric)
        return ceil(max(lineWidth(strings.top, font: fonts.top), lineWidth(strings.bottom, font: fonts.bottom)))
    }
}

/// Owns the menu bar status item: compact graphics or text readouts, and a popover with the current values.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let model: MonitorModel
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var lastRenderAt = Date.distantPast
    /// A transient popover can close on mouse-down before the status button action fires; remember the
    /// close so that same click does not immediately reopen it.
    private var lastPopoverCloseAt = Date.distantPast
    /// Set by the app delegate: opens (or brings forward) the main window and shows the Dock icon.
    var onShowMainWindow: (() -> Void)?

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
            let image = textImage(latest: latest)
            button.image = image
            button.imageScaling = .scaleNone
            button.imagePosition = image == nil ? .noImage : .imageOnly
            button.attributedTitle = NSAttributedString(string: "")
            button.title = ""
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
        case .fan: return latest?.fanRPM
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
        // Template image: every graphic uses the same monochrome tint as the system menu bar extras.
        image.isTemplate = true
        return image
    }

    private static func drawGraphics(metric: MenuBarMetric, value: Double?, in rect: NSRect, latest: PerformanceSnapshot?) {
        let ink = NSColor.black
        let mutedInk = NSColor.black.withAlphaComponent(0.35)
        switch metric {
        case .cpu, .gpu:
            let ratio = max(0, min(1, value ?? 0))
            let lineWidth: CGFloat = 1.8
            let inset = lineWidth / 2 + 0.5
            let ringRect = rect.insetBy(dx: inset, dy: inset)
            let track = NSBezierPath(ovalIn: ringRect)
            track.lineWidth = lineWidth
            (value == nil ? mutedInk : ink.withAlphaComponent(0.22)).setStroke()
            track.stroke()
            if value != nil, ratio > 0.001 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: ringRect.midX, y: ringRect.midY),
                              radius: ringRect.width / 2,
                              startAngle: 90, endAngle: 90 - 360 * ratio, clockwise: true)
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .round
                ink.setStroke()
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
            func bar(value: Double, x: CGFloat) {
                let fraction = available ? max(0.08, min(1, value / maxValue)) : 0.08
                let height = max(2, fullHeight * CGFloat(fraction))
                let path = NSBezierPath(roundedRect: NSRect(x: x, y: baseY, width: barWidth, height: height), xRadius: 1, yRadius: 1)
                (available ? ink : mutedInk).setFill()
                path.fill()
            }
            bar(value: down, x: x0)
            bar(value: up, x: x0 + barWidth + gap)
        case .fan:
            let available = value != nil
            let color = available ? ink : mutedInk
            let center = NSPoint(x: rect.midX, y: rect.midY)
            // Four-blade fan with a hub.
            for index in 0..<4 {
                let rotation = NSAffineTransform()
                rotation.translateX(by: center.x, yBy: center.y)
                rotation.rotate(byDegrees: CGFloat(index) * 90)
                let t = rotation.transformStruct
                let blade = NSBezierPath(
                    roundedRect: NSRect(x: -1.55, y: 1.85, width: 3.1, height: 4.8),
                    xRadius: 1.55,
                    yRadius: 1.55
                )
                blade.transform(using: AffineTransform(
                    m11: t.m11, m12: t.m12, m21: t.m21, m22: t.m22, tX: t.tX, tY: t.tY
                ))
                color.setFill()
                blade.fill()
            }
            let hub = NSBezierPath(ovalIn: NSRect(x: center.x - 1.7, y: center.y - 1.7, width: 3.4, height: 3.4))
            color.setFill()
            hub.fill()
        case .temperature:
            // Thermometer: stem + bulb, liquid height follows the temperature (20...100 °C).
            let fraction: CGFloat
            if let value { fraction = CGFloat(max(0.12, min(1, (value - 20) / 80))) } else { fraction = 0.12 }
            let stemWidth: CGFloat = 4.2
            let stemRect = NSRect(x: rect.midX - stemWidth / 2, y: rect.minY + 3.2, width: stemWidth, height: rect.height - 4.6)
            let stem = NSBezierPath(roundedRect: stemRect, xRadius: stemWidth / 2, yRadius: stemWidth / 2)
            (value == nil ? mutedInk : ink.withAlphaComponent(0.25)).setFill()
            stem.fill()
            let fillHeight = max(stemWidth, (stemRect.height) * fraction)
            let fillRect = NSRect(x: stemRect.minX + 0.9, y: stemRect.minY + 0.9, width: stemWidth - 1.8, height: max(2, fillHeight - 1.8))
            let fill = NSBezierPath(roundedRect: fillRect, xRadius: (stemWidth - 1.8) / 2, yRadius: (stemWidth - 1.8) / 2)
            (value == nil ? mutedInk : ink).setFill()
            fill.fill()
            let bulbRadius: CGFloat = 3.1
            let bulb = NSBezierPath(ovalIn: NSRect(x: rect.midX - bulbRadius, y: rect.minY + 0.6, width: bulbRadius * 2, height: bulbRadius * 2))
            (value == nil ? mutedInk : ink).setFill()
            bulb.fill()
        case .none:
            break
        }
    }

    /// Text mode: up to two compact blocks, each stacking a value over a small label and separated by
    /// a hairline divider. Drawn into a template image so the menu bar controls the colour and both
    /// lines stay inside the status item height (attributed two-line titles get clipped at the top).
    private func textImage(latest: PerformanceSnapshot?) -> NSImage? {
        let slots = model.menuBarTextSlots
        let visible = slots.filter { $0 != .none }
        guard !visible.isEmpty else { return nil }

        struct RenderedBlock {
            let topLine: CTLine
            let bottomLine: CTLine
            let topWidth: CGFloat
            let bottomWidth: CGFloat
            let topBaseline: CGFloat
            let bottomBaseline: CGFloat
        }

        let blocks: [RenderedBlock] = visible.map { metric in
            let content = textBlock(for: metric, latest: latest)
            let isNetwork = metric == .network
            // Network stacks two values rather than value + label, so both lines use the same size.
            let fonts = MenuBarTextMetrics.fonts(for: metric)
            let topAttributes: [NSAttributedString.Key: Any] = [.font: fonts.top, .foregroundColor: NSColor.black]
            let bottomAttributes: [NSAttributedString.Key: Any] = [
                .font: fonts.bottom,
                .foregroundColor: NSColor.black.withAlphaComponent(isNetwork ? 1 : 0.82),
            ]
            let topLine = CTLineCreateWithAttributedString(NSAttributedString(string: content.top, attributes: topAttributes))
            let bottomLine = CTLineCreateWithAttributedString(NSAttributedString(string: content.bottom, attributes: bottomAttributes))
            return RenderedBlock(
                topLine: topLine,
                bottomLine: bottomLine,
                topWidth: CGFloat(CTLineGetTypographicBounds(topLine, nil, nil, nil)),
                bottomWidth: CGFloat(CTLineGetTypographicBounds(bottomLine, nil, nil, nil)),
                topBaseline: isNetwork ? 13.5 : 13.2,
                bottomBaseline: 3.4
            )
        }
        // Reserve a constant width per metric so changing network digits never shift the status item.
        let blockWidths = visible.map { MenuBarTextMetrics.fixedBlockWidth(for: $0) }
        let height: CGFloat = 22
        let outerPadding: CGFloat = 5
        let separatorGap: CGFloat = 5
        let separatorWidth: CGFloat = 1
        let separatorPitch = separatorGap * 2 + separatorWidth
        let width = outerPadding * 2
            + blockWidths.reduce(0, +)
            + CGFloat(max(0, blocks.count - 1)) * separatorPitch

        let image = NSImage(size: NSSize(width: max(1, ceil(width)), height: height), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            var x = outerPadding
            for index in blocks.indices {
                let block = blocks[index]
                let blockWidth = blockWidths[index]
                context.textPosition = CGPoint(x: x + (blockWidth - block.topWidth) / 2, y: block.topBaseline)
                CTLineDraw(block.topLine, context)
                context.textPosition = CGPoint(x: x + (blockWidth - block.bottomWidth) / 2, y: block.bottomBaseline)
                CTLineDraw(block.bottomLine, context)
                if index < blocks.count - 1 {
                    let separatorX = x + blockWidth + separatorGap + separatorWidth / 2
                    let separator = NSBezierPath()
                    separator.move(to: NSPoint(x: separatorX, y: 5))
                    separator.line(to: NSPoint(x: separatorX, y: 17))
                    separator.lineWidth = separatorWidth
                    NSColor.black.withAlphaComponent(0.35).setStroke()
                    separator.stroke()
                    x += blockWidth + separatorPitch
                } else {
                    x += blockWidth
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func textBlock(for metric: MenuBarMetric, latest: PerformanceSnapshot?) -> (top: String, bottom: String) {
        switch metric {
        case .cpu:
            return (Fmt.percent(latest?.power.cpuUsage), "CPU")
        case .gpu:
            return (Fmt.percent(latest?.power.gpu?.activeRatio), "GPU")
        case .temperature:
            return (Fmt.temperature(latest?.temperatureC), "TEMP")
        case .fan:
            return (Fmt.fanRPM(latest?.fanRPM), "RPM")
        case .network:
            let up = Fmt.menuBarRate(latest?.power.network?.bytesOutPerSecond)
            let down = Fmt.menuBarRate(latest?.power.network?.bytesInPerSecond)
            // Upload on the top line, download underneath.
            return ("↑\(up)", "↓\(down)")
        case .none:
            return ("", "")
        }
    }

    // MARK: Popover

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        if Date().timeIntervalSince(lastPopoverCloseAt) < 0.25 {
            return
        }
        let popover = self.popover ?? NSPopover()
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = false
        popover.contentSize = NSSize(width: 240, height: 266)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(onShowMainWindow: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onShowMainWindow?()
            })
            .environmentObject(model)
            .environmentObject(model.helper)
        )
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverCloseAt = Date()
    }

    private func updatePopoverIfNeeded() {
        // SwiftUI observes MonitorModel inside the popover; nothing to push here.
    }
}

/// Small summary panel shown when the menu bar indicator is clicked.
struct MenuBarPopoverView: View {
    var onShowMainWindow: (() -> Void)? = nil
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
            metricRow(L10n.t("风扇转速"), value: model.fanRPM.map { "\(Fmt.fanRPM($0)) RPM" } ?? "—", color: Palette.fan)
            metricRow(L10n.t("内存"), value: Fmt.percent(model.latest?.memory?.usageRatio), color: Palette.memory)
            Divider()
            HStack(spacing: 8) {
                Button(L10n.t("打开主窗口")) {
                    onShowMainWindow?()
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
