import SwiftUI
import AppKit
import TaskManagerCore

struct SettingsView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label(L10n.t("通用"), systemImage: "gearshape") }
            ServiceSettings()
                .tabItem { Label(L10n.t("后台服务"), systemImage: "shield.lefthalf.filled") }
            AboutSettings()
                .tabItem { Label(L10n.t("关于"), systemImage: "info.circle") }
        }
        .frame(width: 500, height: 560)
        .environment(\.languageRevision, model.languageRevision)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        Form {
            Section {
                Picker(L10n.t("色彩模式"), selection: Binding(get: { model.appearance }, set: { model.setAppearance($0) })) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Picker(L10n.t("语言"), selection: Binding(get: { model.language }, set: { model.setLanguage($0) })) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
            } header: {
                Text(L10n.t("外观"))
            }

            Section {
                Picker(L10n.t("采样间隔"), selection: Binding(get: { model.sampleRate }, set: { model.setSampleRate($0) })) {
                    ForEach(SampleRate.allCases) { rate in
                        Text(rate.localizedLabel).tag(rate)
                    }
                }
                Picker(L10n.t("曲线时间范围"), selection: Binding(get: { model.selectedRange }, set: { model.setHistoryWindow($0) })) {
                    ForEach(HistoryWindow.allCases) { window in
                        Text(window.label).tag(window)
                    }
                }
            } header: {
                Text(L10n.t("采样"))
            } footer: {
                Text(L10n.t("较短的采样间隔能捕捉瞬时波动，但 powermetrics 的唤醒更频繁。默认 1 秒。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            MenuBarSettingsSection()
            ProcessSettingsSection()
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }
}

private struct ProcessSettingsSection: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        Section {
            Picker(L10n.t("CPU 占用口径"), selection: Binding(get: { model.processCPUDisplay }, set: { model.setProcessCPUDisplay($0) })) {
                ForEach(ProcessCPUDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
        } header: {
            Text(L10n.t("进程"))
        } footer: {
            Text(L10n.t("“占整机百分比”把全部逻辑核心合计为 100%；“占单核百分比”把单个核心满载记为 100%，与活动监视器一致。只能结束当前用户的普通进程；系统进程、其他用户的进程以及 TaskManager 自身的组件受保护。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct MenuBarSettingsSection: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        Section {
            Toggle(L10n.t("在菜单栏显示性能指示器"), isOn: Binding(get: { model.menuBarEnabled }, set: { model.setMenuBarEnabled($0) }))
            if model.menuBarEnabled {
                Picker(L10n.t("显示方式"), selection: Binding(get: { model.menuBarDisplayMode }, set: { model.setMenuBarDisplayMode($0) })) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                let slots = model.menuBarDisplayMode == .graphics ? model.menuBarGraphicsSlots : model.menuBarTextSlots
                ForEach(Array(slots.enumerated()), id: \.offset) { index, metric in
                    Picker(L10n.f("槽位 %@", ["\(index + 1)"]), selection: Binding(get: { metric }, set: { model.setMenuBarSlot(index, metric: $0, for: model.menuBarDisplayMode) })) {
                        ForEach(MenuBarMetric.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                }

                Picker(L10n.t("刷新间隔"), selection: Binding(get: { model.menuBarRefreshInterval }, set: { model.setMenuBarRefreshInterval($0) })) {
                    ForEach(MenuBarRefreshInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }

                Toggle(L10n.t("隐藏 Dock 图标"), isOn: Binding(get: { model.hideDockIcon }, set: { model.setHideDockIcon($0) }))

                HStack(spacing: 10) {
                    Text(L10n.t("预览"))
                        .foregroundStyle(.secondary)
                    MenuBarPreview()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer()
                }
            }
        } header: {
            Text(L10n.t("菜单栏"))
        } footer: {
            Text(L10n.t("开启后窗口不可见时仍会保持采样。图形模式最多 3 个槽位，文字模式最多 2 个槽位；文字模式下数值在上、标签在下，网速槽位上下两行同字号显示上传和下载。勾选“隐藏 Dock 图标”不会立即关闭窗口或隐藏 Dock 图标；关闭主窗口后 Dock 图标与主窗口一起隐藏，点击菜单栏图标只弹出弹窗，从弹窗打开主窗口时恢复 Dock 图标，关闭主窗口后再次隐藏。关闭菜单栏指示器时会自动恢复 Dock 图标。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Live preview of the menu bar readout using the current sample.
private struct MenuBarPreview: View {
    @EnvironmentObject private var model: MonitorModel

    var body: some View {
        let latest = model.latest
        if model.menuBarDisplayMode == .graphics {
            let visible = model.menuBarGraphicsSlots.filter { $0 != .none }
            if visible.isEmpty {
                Text(L10n.t("未选择指标"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 4) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { _, metric in
                        MenuBarGraphic(metric: metric, latest: latest)
                            .frame(width: 14, height: 14)
                    }
                }
            }
        } else {
            let visible = model.menuBarTextSlots.filter { $0 != .none }
            if visible.isEmpty {
                Text(L10n.t("未选择指标"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 5) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { index, metric in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.3))
                                .frame(width: 1, height: 12)
                        }
                        MenuBarText(metric: metric, latest: latest)
                    }
                }
            }
        }
    }
}

private struct MenuBarGraphic: View {
    let metric: MenuBarMetric
    let latest: PerformanceSnapshot?

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            switch metric {
            case .cpu, .gpu:
                let ink = Color.primary
                let ratio = max(0, min(1, (metric == .cpu ? latest?.power.cpuUsage : latest?.power.gpu?.activeRatio) ?? 0))
                let lineWidth: CGFloat = 1.8
                let ring = rect.insetBy(dx: lineWidth / 2 + 0.5, dy: lineWidth / 2 + 0.5)
                let hasValue = (metric == .cpu ? latest?.power.cpuUsage : latest?.power.gpu?.activeRatio) != nil
                context.stroke(Path(ellipseIn: ring), with: .color(hasValue ? ink.opacity(0.22) : Color.secondary.opacity(0.35)), lineWidth: lineWidth)
                if hasValue, ratio > 0.001 {
                    var path = Path()
                    let center = CGPoint(x: ring.midX, y: ring.midY)
                    path.addArc(center: center, radius: ring.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * ratio), clockwise: false)
                    context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                }
            case .network:
                let down = latest?.power.network?.bytesInPerSecond ?? 0
                let up = latest?.power.network?.bytesOutPerSecond ?? 0
                let available = latest?.power.network != nil
                let maxValue = max(down, up, 1)
                let barWidth: CGFloat = 3.2
                let gap: CGFloat = 2.6
                let x0 = rect.midX - (barWidth * 2 + gap) / 2
                func drawBar(_ value: Double, x: CGFloat) {
                    let fraction = available ? max(0.08, min(1, value / maxValue)) : 0.08
                    let height = max(2, (rect.height - 2) * fraction)
                    let bar = CGRect(x: x, y: rect.minY + 1, width: barWidth, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(available ? Color.primary : Color.secondary.opacity(0.35)))
                }
                drawBar(down, x: x0)
                drawBar(up, x: x0 + barWidth + gap)
            case .fan:
                let color: Color = latest?.fanRPM == nil ? Color.secondary.opacity(0.35) : .primary
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for index in 0..<4 {
                    let angle = CGFloat(index) * .pi / 2
                    let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: angle)
                    let blade = Path(ellipseIn: CGRect(x: -1.55, y: -6.65, width: 3.1, height: 4.8)).applying(transform)
                    context.fill(blade, with: .color(color))
                }
                context.fill(Path(ellipseIn: CGRect(x: center.x - 1.7, y: center.y - 1.7, width: 3.4, height: 3.4)), with: .color(color))
            case .temperature:
                let value = latest?.temperatureC
                let ink = Color.primary
                let fraction: CGFloat = value.map { CGFloat(max(0.12, min(1, ($0 - 20) / 80))) } ?? 0.12
                let stemWidth: CGFloat = 4.2
                let stemRect = CGRect(x: rect.midX - stemWidth / 2, y: rect.minY + 3.2, width: stemWidth, height: rect.height - 4.6)
                context.fill(Path(roundedRect: stemRect, cornerRadius: stemWidth / 2), with: .color(value == nil ? Color.secondary.opacity(0.25) : ink.opacity(0.25)))
                let fillHeight = max(stemWidth, stemRect.height * fraction)
                let fillRect = CGRect(x: stemRect.minX + 0.9, y: stemRect.minY + 0.9, width: stemWidth - 1.8, height: max(2, fillHeight - 1.8))
                context.fill(Path(roundedRect: fillRect, cornerRadius: (stemWidth - 1.8) / 2), with: .color(value == nil ? Color.secondary.opacity(0.5) : ink))
                let bulbRadius: CGFloat = 3.1
                let bulb = CGRect(x: rect.midX - bulbRadius, y: rect.minY + 0.6, width: bulbRadius * 2, height: bulbRadius * 2)
                context.fill(Path(ellipseIn: bulb), with: .color(value == nil ? Color.secondary.opacity(0.5) : ink))
            case .none:
                break
            }
        }
    }
}

private struct MenuBarText: View {
    let metric: MenuBarMetric
    let latest: PerformanceSnapshot?

    var body: some View {
        let lines = readout
        let isNetwork = metric == .network
        VStack(spacing: isNetwork ? 0 : 1) {
            Text(verbatim: lines.top)
                .font(.system(size: isNetwork ? 10 : 11, weight: isNetwork ? .medium : .semibold))
                .monospacedDigit()
            Text(verbatim: lines.bottom)
                .font(.system(size: isNetwork ? 10 : 8.5, weight: isNetwork ? .medium : .regular))
                .monospacedDigit()
                .opacity(isNetwork ? 1 : 0.82)
        }
        .foregroundStyle(.primary)
        .frame(width: MenuBarTextMetrics.fixedBlockWidth(for: metric), alignment: .center)
    }

    private var readout: (top: String, bottom: String) {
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
            return (
                "↑\(Fmt.menuBarRate(latest?.power.network?.bytesOutPerSecond))",
                "↓\(Fmt.menuBarRate(latest?.power.network?.bytesInPerSecond))"
            )
        case .none:
            return ("", "")
        }
    }
}

private struct ServiceSettings: View {
    @EnvironmentObject private var helper: HelperConnection
    @Environment(\.languageRevision) private var languageRevision

    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.t("状态")) {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(statusText)
                    }
                }
                LabeledContent(L10n.t("服务名称")) {
                    Text(HelperConstants.machServiceName)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent(L10n.t("运行身份")) {
                    Text(L10n.t("root · 按需启动"))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L10n.t("特权助手"))
            }

            Section {
                switch helper.serviceState {
                case .enabled:
                    Button(L10n.t("在“登录项与扩展”中查看")) {
                        helper.openLoginItemsSettings()
                    }
                    Button(L10n.t("移除后台服务…"), role: .destructive) {
                        helper.unregister()
                    }
                case .requiresApproval:
                    Button(L10n.t("打开“登录项与扩展”")) {
                        helper.openLoginItemsSettings()
                    }
                    .buttonStyle(.borderedProminent)
                case .notRegistered:
                    Button(L10n.t("注册后台服务")) {
                        helper.register()
                    }
                    .buttonStyle(.borderedProminent)
                case .unavailable:
                    Button(L10n.t("在“登录项与扩展”中查看")) {
                        helper.openLoginItemsSettings()
                    }
                }
            } footer: {
                if let error = helper.lastError {
                    Text(error.resolve())
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text(L10n.t("助手提供采样控制、只读快照、进程枚举与结束进程接口。结束进程仅限当前用户的普通进程，系统进程、其他用户进程和 TaskManager 自身组件会被拒绝；不提供任意命令执行或系统配置能力。它由 launchd 在 App 连接时启动：采样停止后会在空闲约 10 秒后退出，App 退出时立即退出。移除后台服务不会删除 App。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
        .onAppear { helper.refreshServiceState() }
    }

    private var statusText: String {
        switch helper.serviceState {
        case .enabled: L10n.t("已启用")
        case .requiresApproval: L10n.t("需要批准")
        case .notRegistered: L10n.t("未注册")
        case .unavailable: L10n.t("不可用")
        }
    }

    private var color: Color {
        switch helper.serviceState {
        case .enabled: .green
        case .requiresApproval: .orange
        default: .secondary
        }
    }
}

private struct AboutSettings: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var updater: UpdateChecker

    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.t("版本")) {
                    Text(updater.currentVersion)
                }
                LabeledContent(L10n.t("机型")) {
                    Text(model.machine.model)
                }
                LabeledContent(L10n.t("系统")) {
                    Text(L10n.f("macOS %@", [model.machine.osVersion]))
                }
                LabeledContent(L10n.t("内存")) {
                    Text(Fmt.bytes(model.machine.totalMemory))
                }
            } header: {
                Text(L10n.t("TaskManager"))
            }
            Section {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(updateStatusText)
                            .font(.callout)
                            .foregroundStyle(updateStatusColor)
                            .fixedSize(horizontal: false, vertical: true)
                        if case .updateAvailable(_, let url) = updater.state {
                            Button(L10n.t("前往下载")) {
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(.link)
                        }
                    }
                    Spacer(minLength: 0)
                    Button(L10n.t("检查更新")) {
                        updater.checkForUpdates(trigger: .settings)
                    }
                    .disabled(updater.isChecking)
                }
                Toggle(L10n.t("自动检查更新"), isOn: Binding(get: { updater.autoCheckEnabled }, set: { updater.setAutoCheckEnabled($0) }))
                if updater.autoCheckEnabled {
                    Picker(L10n.t("检查频率"), selection: Binding(get: { updater.checkInterval }, set: { updater.setCheckInterval($0) })) {
                        ForEach(UpdateCheckInterval.allCases) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                }
            } header: {
                Text(L10n.t("更新"))
            } footer: {
                Text(L10n.t("检查更新时会向 GitHub 查询最新发布版本，不会上传任何使用数据。自动检查仅在后台静默进行，发现新版本时提醒。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Text(L10n.t("一个轻量的性能监视器：CPU、GPU、内存、磁盘、网络、功耗、电池与热压力，以及进程列表。只能结束当前用户的普通进程；系统进程与 TaskManager 自身组件受保护，也不提供任意命令执行、启动项管理或修改系统设置的功能。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }

    private var updateStatusText: String {
        switch updater.state {
        case .idle:
            return L10n.t("尚未检查更新")
        case .checking:
            return L10n.t("正在检查更新…")
        case .upToDate:
            return L10n.f("当前版本 %@ 已是最新版本。", [updater.currentVersion])
        case .updateAvailable(let version, _):
            return L10n.f("发现新版本 %@", [version])
        case .failed(let message):
            return L10n.f("检查失败：%@", [message])
        }
    }

    private var updateStatusColor: Color {
        switch updater.state {
        case .updateAvailable: .accentColor
        case .failed: .red
        case .upToDate: .green
        default: .secondary
        }
    }
}
