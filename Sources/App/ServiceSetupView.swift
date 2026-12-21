import SwiftUI
import TaskManagerCore

/// Shown in the detail column until the privileged helper is approved and enabled.
struct ServiceSetupView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection

    var body: some View {
        Group {
            switch helper.serviceState {
            case .requiresApproval:
                approvalView
            case .notRegistered:
                registrationView
            case .unavailable(let message):
                unavailableView(message)
            case .enabled:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var approvalView: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)
            VStack(spacing: 8) {
                Text(L10n.t("请在“登录项与扩展”中允许 TaskManager"))
                    .font(.title2.weight(.semibold))
                Text(L10n.t("TaskManager 使用一个按需运行的特权助手读取 powermetrics 的功耗与频率数据。系统需要你手动批准一次。"))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }
            VStack(alignment: .leading, spacing: 10) {
                step(1, L10n.t("点击下方按钮打开“系统设置 › 通用 › 登录项与扩展”。"))
                step(2, L10n.t("在“允许在后台运行”列表中找到 TaskManager，打开右侧的开关。"))
                step(3, L10n.t("返回这里，点击“重新检查”。"))
            }
            .padding(16)
            .frame(maxWidth: 480, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 12) {
                Button(L10n.t("打开“登录项与扩展”")) {
                    helper.openLoginItemsSettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button(L10n.t("重新检查")) {
                    helper.refreshServiceState()
                    model.reconcileSampling()
                }
                .controlSize(.large)
            }
            if let error = helper.lastError {
                Text(error.resolve())
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(40)
    }

    private var registrationView: some View {
        ContentUnavailableView {
            Label(L10n.t("需要注册后台服务"), systemImage: "shield")
        } description: {
            Text(L10n.t("采样功能依赖按需启动的特权助手。点击下方按钮完成注册，之后可能需要在系统设置中批准。"))
        } actions: {
            Button(L10n.t("注册后台服务")) {
                model.registerService()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func unavailableView(_ message: LocalizedText) -> some View {
        ContentUnavailableView {
            Label(L10n.t("后台服务不可用"), systemImage: "xmark.shield")
        } description: {
            Text(message.resolve())
        } actions: {
            Button(L10n.t("重试")) {
                helper.refreshServiceState()
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
