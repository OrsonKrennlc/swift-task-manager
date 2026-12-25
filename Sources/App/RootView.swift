import SwiftUI
import TaskManagerCore

struct RootView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection
    @Environment(\.openSettings) private var openSettings
    @State private var performanceExpanded = false

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
        }
        .navigationTitle(model.page.title)
        .toolbar {
            rangeToolbarItem
            statusToolbarItem
        }
    }

    @ToolbarContentBuilder
    private var rangeToolbarItem: some ToolbarContent {
        if helper.serviceState == .enabled && model.page != .process {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) {
                    rangeMenu
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) {
                    rangeMenu
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var statusToolbarItem: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .primaryAction) {
                statusBadge
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) {
                statusBadge
            }
        }
    }

    private var rangeMenu: some View {
        Menu {
            ForEach(HistoryWindow.allCases) { window in
                Button {
                    model.setHistoryWindow(window)
                } label: {
                    if window == model.selectedRange {
                        Label(window.label, systemImage: "checkmark")
                    } else {
                        Text(window.label)
                    }
                }
            }
        } label: {
            ToolbarCapsuleLabel(text: model.selectedRange.label,
                                dotColor: nil,
                                showsChevron: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.trailing, 8)
        .help(L10n.t("曲线显示的时间范围"))
        .accessibilityLabel(Text(L10n.t("时间范围")))
    }

    private var performanceChildren: [SidebarPage] {
        SidebarPage.allCases.filter { page in
            guard page != .overview, page != .process else { return false }
            if page == .battery {
                return model.latest?.power.battery != nil || model.latest == nil
            }
            return true
        }
    }

    private var sidebar: some View {
        List(selection: $model.page) {
            Section {
                HStack(spacing: 4) {
                    Label(L10n.t("性能"), systemImage: SidebarPage.overview.symbol)
                    Spacer(minLength: 4)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            performanceExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(performanceExpanded ? 90 : 0))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t(performanceExpanded ? "收起" : "展开"))
                    .accessibilityLabel(Text(L10n.t(performanceExpanded ? "收起" : "展开")))
                }
                .contentShape(Rectangle())
                .tag(SidebarPage.overview)

                if performanceExpanded {
                    ForEach(performanceChildren) { page in
                        Label(page.title, systemImage: page.symbol)
                            .padding(.leading, 18)
                            .tag(page)
                    }
                }

                Label(SidebarPage.process.title, systemImage: SidebarPage.process.symbol)
                    .tag(SidebarPage.process)
            }
        }
        .listStyle(.sidebar)
        .onAppear {
            if model.page != .overview, model.page != .process {
                performanceExpanded = true
            }
        }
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
        Group {
            if helper.samplingState == .running {
                Menu {
                    ForEach(SampleRate.allCases) { rate in
                        Button {
                            model.setSampleRate(rate)
                        } label: {
                            if rate == model.sampleRate {
                                Label(intervalLabel(rate), systemImage: "checkmark")
                            } else {
                                Text(intervalLabel(rate))
                            }
                        }
                    }
                } label: {
                    ToolbarCapsuleLabel(text: intervalLabel(model.sampleRate),
                                        dotColor: statusColor,
                                        showsChevron: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .help(L10n.t("采样间隔"))
                .accessibilityLabel(Text(L10n.f("采样状态：%@", [statusText])))
            } else {
                ToolbarCapsuleLabel(text: statusText,
                                    dotColor: statusColor,
                                    showsChevron: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(L10n.f("采样状态：%@", [statusText])))
            }
        }
        .padding(.trailing, 12)
    }

    private func intervalLabel(_ rate: SampleRate) -> String {
        let compact = rate.localizedLabel.replacingOccurrences(of: " ", with: "")
        return L10n.f("每%@采样", [compact])
    }

    private var statusText: String {
        switch helper.samplingState {
        case .running:
            return intervalLabel(model.sampleRate)
        case .starting:
            return L10n.t("正在启动")
        case .idle:
            return L10n.t("已暂停")
        case .failed:
            return L10n.t("已中断")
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

/// Compact glass capsule matching the design canvas: 24pt high, 6pt horizontal padding,
/// optional 7pt status dot, 13pt medium label and 10pt semibold up/down chevrons.
private struct ToolbarCapsuleLabel: View {
    let text: String
    let dotColor: Color?
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 0) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.leading, dotColor == nil ? 0 : 5)
            if showsChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background {
            Capsule(style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .blendMode(.plusLighter)
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(0.05), radius: 7, x: 0, y: 5)
                .shadow(color: Color.black.opacity(0.04), radius: 0.5, x: 0, y: 0)
        }
        .contentShape(Capsule())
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
