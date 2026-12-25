import SwiftUI
import TaskManagerCore

struct RootView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
        }
        .navigationTitle(model.page.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if helper.serviceState == .enabled && model.page != .process {
                    Picker(L10n.t("时间范围"), selection: Binding(get: { model.selectedRange }, set: { model.setHistoryWindow($0) })) {
                        ForEach(HistoryWindow.allCases) { window in
                            Text(window.label).tag(window)
                        }
                    }
                    .pickerStyle(.menu)
                    .help(L10n.t("曲线显示的时间范围"))
                }
                statusBadge
            }
        }
    }

    private var subtitle: String {
        let device = L10n.f("%@ · %@ 核 · %@", [model.machine.model, "\(model.machine.logicalCPUs)", Fmt.bytes(model.machine.totalMemory)])
        guard let latest = model.latest else { return device }
        return L10n.f("%@ · 更新于 %@", [device, Fmt.clock(latest.date)])
    }

    private var sidebar: some View {
        List(selection: $model.page) {
            Section(L10n.t("性能")) {
                ForEach(SidebarPage.allCases) { page in
                    if page != .battery || model.latest?.power.battery != nil || model.latest == nil {
                        Label(page.title, systemImage: page.symbol)
                            .tag(page)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            ServiceStatusFooter()
                .environmentObject(model)
                .environmentObject(helper)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch helper.serviceState {
        case .enabled:
            enabledDetail
        case .notRegistered, .requiresApproval, .unavailable:
            ServiceSetupView()
                .environmentObject(model)
                .environmentObject(helper)
        }
    }

    @ViewBuilder
    private var enabledDetail: some View {
        if model.page == .process {
            // The process page has its own helper stream and stays usable while sampling is paused.
            ProcessListView()
                .environmentObject(model)
                .environmentObject(helper)
        } else {
            switch helper.samplingState {
            case .failed(let message):
                ContentUnavailableView {
                    Label(L10n.t("采样中断"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message.resolve())
                } actions: {
                    Button(L10n.t("重试")) {
                        model.reconcileSampling()
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .idle:
                ContentUnavailableView {
                    Label(L10n.t("采样已暂停"), systemImage: "pause.circle")
                } description: {
                    Text(L10n.t(model.isWindowVisible ? "后台服务尚未开始采样。" : "窗口不可见时已暂停采样以节省电量。"))
                } actions: {
                    Button(L10n.t("开始采样")) {
                        model.reconcileSampling()
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .starting where model.latest == nil:
                ContentUnavailableView {
                    Label(L10n.t("正在等待第一个样本"), systemImage: "hourglass")
                } description: {
                    Text(L10n.t("powermetrics 正在采集，首个样本会在一个采样周期后到达。"))
                }
            case .starting, .running:
                pageContent
            }
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        Group {
            switch model.page {
            case .overview:
                OverviewView()
            case .cpu:
                CPUPageView()
            case .gpu:
                GPUPageView()
            case .memory:
                MemoryPageView()
            case .disk:
                DiskPageView()
            case .network:
                NetworkPageView()
            case .power:
                PowerPageView()
            case .battery:
                BatteryPageView()
            case .process:
                ProcessListView()
                    .environmentObject(helper)
            }
        }
        .environmentObject(model)
    }

    private var statusBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(L10n.f("采样状态：%@", [statusText])))
    }

    private var statusText: String {
        switch helper.samplingState {
        case .running: L10n.f("采样中 · 每 %@", [model.sampleRate.localizedLabel])
        case .starting: L10n.t("正在启动")
        case .idle: L10n.t("已暂停")
        case .failed: L10n.t("已中断")
        }
    }

    private var statusColor: Color {
        switch helper.samplingState {
        case .running: .green
        case .starting: .yellow
        case .idle: .secondary
        case .failed: .red
        }
    }
}

/// Bottom-of-sidebar status line: service state and a shortcut to settings.
private struct ServiceStatusFooter: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            openSettings()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "gearshape")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(10)
        .help(L10n.t("打开设置"))
        .accessibilityLabel(Text(L10n.f("%@，%@。打开设置", [title, detail])))
    }

    private var icon: String {
        switch helper.serviceState {
        case .enabled: "checkmark.shield"
        case .requiresApproval: "exclamationmark.shield"
        case .notRegistered: "shield"
        case .unavailable: "xmark.shield"
        }
    }

    private var tint: Color {
        switch helper.serviceState {
        case .enabled: .green
        case .requiresApproval: .orange
        default: .secondary
        }
    }

    private var title: String {
        switch helper.serviceState {
        case .enabled: L10n.t("后台服务已启用")
        case .requiresApproval: L10n.t("等待管理员批准")
        case .notRegistered: L10n.t("后台服务未注册")
        case .unavailable: L10n.t("后台服务不可用")
        }
    }

    private var detail: String {
        switch helper.serviceState {
        case .enabled: L10n.t(model.menuBarEnabled ? "菜单栏指示器保持采样" : "窗口隐藏时暂停采样")
        case .requiresApproval: L10n.t("点击查看如何批准")
        case .notRegistered: L10n.t("点击前往设置")
        case .unavailable: L10n.t("点击查看详情")
        }
    }
}
