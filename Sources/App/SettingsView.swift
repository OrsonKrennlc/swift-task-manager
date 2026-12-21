import SwiftUI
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
        .frame(width: 500, height: 500)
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

            Section {
                Toggle(L10n.t("窗口隐藏时继续采样"), isOn: Binding(get: { model.keepSamplingInBackground }, set: { model.setKeepSamplingInBackground($0) }))
            } header: {
                Text(L10n.t("后台行为"))
            } footer: {
                Text(L10n.t("关闭时，窗口最小化、被完全遮挡或 App 隐藏后会立即停止采样；后台助手在空闲约 10 秒后退出，期间重新显示窗口可直接恢复。开启后只要 App 仍在运行就持续采样。无论哪种设置，完全退出 App 都会停止 powermetrics 并让后台助手退出。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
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
                    Text(L10n.t("助手仅提供采样控制与只读快照接口，不包含任何进程管理功能。它由 launchd 在 App 连接时启动：采样停止后会在空闲约 10 秒后退出，App 退出时立即退出。移除后台服务不会删除 App。"))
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

    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.t("版本")) {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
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
                Text(L10n.t("一个轻量的性能监视器：CPU、GPU、内存、磁盘、网络、功耗、电池与热压力。界面只展示汇总数据，不列出进程，也不提供任何结束任务或修改系统设置的功能。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.top, 4)
    }
}
