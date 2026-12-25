import SwiftUI
import AppKit
import TaskManagerCore

// MARK: - Process page

struct ProcessListView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection

    @State private var searchText = ""
    @State private var selection: Set<Int32> = []
    @State private var sortOrder: [KeyPathComparator<ProcessEntry>] = [
        KeyPathComparator(\ProcessEntry.cpuCoresSortValue, order: .reverse),
    ]
    @State private var showInspector = false
    @State private var details: ProcessDetails?
    @State private var detailsPID: Int32?
    @State private var pendingTermination: [ProcessEntry] = []
    @State private var skippedProtectedCount = 0
    @State private var showTerminateConfirm = false
    @State private var notice: ProcessNotice?
    @State private var isTerminating = false

    private static let refreshIntervalMilliseconds = 1000

    private var snapshot: ProcessSnapshot? { helper.processSnapshot }
    private var entries: [ProcessEntry] { snapshot?.entries ?? [] }
    private var logicalCPUs: Int { max(snapshot?.logicalCPUs ?? model.machine.logicalCPUs, 1) }

    private var filteredEntries: [ProcessEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched: [ProcessEntry]
        if query.isEmpty {
            matched = entries
        } else {
            matched = entries.filter { entry in
                entry.name.localizedCaseInsensitiveContains(query)
                    || String(entry.pid).contains(query)
                    || entry.userName.localizedCaseInsensitiveContains(query)
                    || (entry.executablePath?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        // Sort explicitly as well: Table's initial `sortOrder` highlights the column header but does not
        // reorder rows until the user clicks a header on some macOS versions.
        return matched.sorted(using: sortOrder)
    }

    var body: some View {
        Group {
            if helper.processStreamingUnsupported {
                unsupportedView
            } else {
                content
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { syncProcessStreaming() }
        .onDisappear { helper.stopProcessStreaming() }
        .onChange(of: helper.serviceState) { _, _ in
            syncProcessStreaming()
        }
        .onChange(of: model.isWindowVisible) { _, _ in
            syncProcessStreaming()
        }
        .alert(L10n.t("结束任务？"), isPresented: $showTerminateConfirm) {
            Button(L10n.t("取消"), role: .cancel) {
                pendingTermination = []
                skippedProtectedCount = 0
            }
            Button(L10n.t("结束任务"), role: .destructive) {
                performTermination()
            }
        } message: {
            Text(terminationPrompt)
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text(L10n.t("好"))))
        }
    }

    /// Process snapshots are only pushed while the process page is enabled and the window is actually
    /// visible; hiding or fully occluding the window stops the helper's process timer like sampling.
    private func syncProcessStreaming() {
        if helper.serviceState == .enabled, model.isWindowVisible {
            helper.startProcessStreaming(intervalMilliseconds: Self.refreshIntervalMilliseconds)
        } else {
            helper.stopProcessStreaming()
        }
    }

    private var unsupportedView: some View {
        ContentUnavailableView {
            Label(L10n.t("进程列表需要较新的后台助手。"), systemImage: "exclamationmark.triangle")
        } description: {
            Text(L10n.t("当前后台助手尚未提供进程接口。请先在设置 › 后台服务中移除，再重新注册后台服务。"))
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if snapshot == nil {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L10n.t("等待进程数据…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                processTable
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.t("搜索进程"), text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("清除"))
                    .accessibilityLabel(Text(L10n.t("清除")))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
            }
            .frame(maxWidth: 260)

            Spacer(minLength: 8)

            Text(countText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(L10n.f("CPU 占用：%@", [model.processCPUDisplay.title]))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                showInspector.toggle()
            } label: {
                Image(systemName: Symbol.resolve("sidebar.right", "info.circle"))
            }
            .buttonStyle(.borderless)
            .help(L10n.t("详情"))
            .accessibilityLabel(Text(L10n.t("详情")))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func cpuText(for entry: ProcessEntry) -> String {
        Fmt.processCPU(entry.cpuCores, logicalCPUs: logicalCPUs, mode: model.processCPUDisplay)
    }

    private var countText: String {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.f("共 %@ 个进程", ["\(entries.count)"])
        }
        return L10n.f("显示 %@ / %@ 个进程", ["\(filteredEntries.count)", "\(entries.count)"])
    }

    private var nameColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("进程名"), value: \.name) { entry in
            ProcessNameCell(entry: entry)
        }
        .width(min: 170, ideal: 220, max: 360)
    }

    private var pidColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("PID"), value: \.pid) { entry in
            Text(verbatim: String(entry.pid))
                .monospacedDigit()
        }
        .width(min: 56, ideal: 64, max: 80)
    }

    private var userColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("用户"), value: \.userName) { entry in
            Text(entry.userName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .width(min: 60, ideal: 80, max: 120)
    }

    private var cpuColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("CPU %"), value: \.cpuCoresSortValue) { entry in
            Text(cpuText(for: entry))
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 62, ideal: 72, max: 90)
    }

    private var memoryColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("内存"), value: \.memoryFootprintSortValue) { entry in
            Text(entry.memoryFootprint.map { Fmt.bytes($0) } ?? "—")
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .width(min: 70, ideal: 80, max: 96)
    }

    private var stateColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("状态"), value: \.stateSortOrder) { entry in
            let state = displayedState(for: entry)
            Text(stateLabel(state))
                .foregroundStyle(stateColor(state))
                .lineLimit(1)
        }
        .width(min: 52, ideal: 60, max: 76)
    }

    /// macOS 27 reports SRUN for sleeping processes through both libproc and sysctl. Until they use CPU
    /// in the sample window, ordinary non-stopped processes are shown as sleeping.
    private func displayedState(for entry: ProcessEntry) -> ProcessState {
        if entry.state == .runnable, (entry.cpuCores ?? 0) < 0.0005 { return .sleeping }
        return entry.state
    }

    private var startColumn: some TableColumnContent<ProcessEntry, KeyPathComparator<ProcessEntry>> {
        TableColumn(L10n.t("启动时间"), value: \.startDateSortValue) { entry in
            Text(Fmt.processStartCompact(entry.startDate))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .width(min: 92, ideal: 104, max: 120)
    }

    private var processTable: some View {
        Table(filteredEntries, selection: $selection, sortOrder: $sortOrder) {
            nameColumn
            pidColumn
            userColumn
            cpuColumn
            memoryColumn
            stateColumn
            startColumn
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds()
        .contextMenu(forSelectionType: Int32.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            if ids.count == 1, let pid = ids.first {
                showInspector = true
                selection = [pid]
            }
        }
        .inspector(isPresented: $showInspector) {
            inspectorContent
                .inspectorColumnWidth(min: 210, ideal: 240, max: 300)
        }
        .onChange(of: selection) { _, newValue in
            if newValue.count == 1 { showInspector = true }
            updateDetails(for: newValue)
        }
        .onChange(of: helper.processSnapshot) { _, newValue in
            guard let newValue else { return }
            let existing = Set(newValue.entries.map(\.pid))
            let pruned = selection.intersection(existing)
            if pruned != selection { selection = pruned }
            if let pid = detailsPID, !existing.contains(pid) {
                details = nil
                detailsPID = nil
            }
        }
        .overlay {
            if snapshot != nil, filteredEntries.isEmpty {
                ContentUnavailableView {
                    Label(L10n.t("没有匹配的进程"), systemImage: "magnifyingglass")
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<Int32>) -> some View {
        let selected = entries.filter { ids.contains($0.pid) }
        Button(L10n.t("结束任务")) {
            requestTermination(for: selected)
        }
        .disabled(selected.isEmpty || isTerminating)

        Divider()

        Button(L10n.t("复制 PID")) {
            copyToPasteboard(selected.map { String($0.pid) }.joined(separator: "\n"))
        }
        .disabled(selected.isEmpty)

        Button(L10n.t("复制路径")) {
            let paths = selected.compactMap(\.executablePath)
            if !paths.isEmpty {
                copyToPasteboard(paths.joined(separator: "\n"))
            }
        }
        .disabled(selected.allSatisfy { $0.executablePath == nil })
    }

    @ViewBuilder
    private var inspectorContent: some View {
        if selection.count == 1, let pid = selection.first, let entry = entries.first(where: { $0.pid == pid }) {
            ProcessInspectorView(
                entry: entry,
                details: detailsPID == pid ? details : nil,
                entries: entries,
                logicalCPUs: logicalCPUs,
                cpuDisplayMode: model.processCPUDisplay
            )
        } else if selection.count > 1 {
            ContentUnavailableView {
                Label(L10n.f("已选择 %@ 个进程", ["\(selection.count)"]), systemImage: "square.stack.3d.up")
            } description: {
                Text(L10n.t("选择单个进程查看详情。"))
            }
        } else {
            ContentUnavailableView {
                Label(L10n.t("未选择进程"), systemImage: Symbol.resolve("sidebar.right", "info.circle"))
            } description: {
                Text(L10n.t("选中进程后可在此查看路径、命令行与 CPU 时间。"))
            }
        }
    }

    private func updateDetails(for selection: Set<Int32>) {
        guard selection.count == 1, let pid = selection.first else {
            details = nil
            detailsPID = nil
            return
        }
        detailsPID = pid
        details = nil
        helper.fetchProcessDetails(pid: pid) { fetched in
            guard detailsPID == pid else { return }
            details = fetched
        }
    }

    private var terminationPrompt: String {
        let base: String
        if pendingTermination.count == 1, let entry = pendingTermination.first {
            base = L10n.f("确定要结束 %@ (PID %@) 吗？会先发送 SIGTERM，超时后再发送 SIGKILL。", [entry.name, "\(entry.pid)"])
        } else {
            base = L10n.f("确定要结束所选的 %@ 个进程吗？会先发送 SIGTERM，超时后再发送 SIGKILL。", ["\(pendingTermination.count)"])
        }
        guard skippedProtectedCount > 0 else { return base }
        return base + "\n" + L10n.f("将跳过 %@ 个受保护的进程。", ["\(skippedProtectedCount)"])
    }

    private func requestTermination(for selected: [ProcessEntry]) {
        guard !selected.isEmpty else { return }
        let terminable = selected.filter(\.canTerminate)
        let protected = selected.filter { !$0.canTerminate }
        guard !terminable.isEmpty else {
            notice = ProcessNotice(
                title: L10n.t("无法结束进程"),
                message: protectionMessage(protected.first?.protectionReason)
            )
            return
        }
        pendingTermination = terminable
        skippedProtectedCount = protected.count
        showTerminateConfirm = true
    }

    private func performTermination() {
        let targets = pendingTermination
        pendingTermination = []
        skippedProtectedCount = 0
        guard !targets.isEmpty else { return }
        isTerminating = true
        var failures: [String] = []

        func terminateNext(_ index: Int) {
            guard index < targets.count else {
                isTerminating = false
                selection.subtract(targets.map(\.pid))
                if !failures.isEmpty {
                    notice = ProcessNotice(title: L10n.t("无法结束进程"), message: failures.joined(separator: "\n"))
                }
                return
            }
            let entry = targets[index]
            helper.terminateProcess(pid: entry.pid) { response in
                if let failure = terminationFailureMessage(entry: entry, response: response) {
                    failures.append(failure)
                }
                terminateNext(index + 1)
            }
        }
        terminateNext(0)
    }

    private func terminationFailureMessage(entry: ProcessEntry, response: ProcessTerminationResponse) -> String? {
        switch response.outcome {
        case .terminated, .killed:
            return nil
        case .notFound:
            return L10n.f("%@ (PID %@)：进程已不存在。", [entry.name, "\(entry.pid)"])
        case .notPermitted:
            return L10n.f("%@ (PID %@)：%@", [entry.name, "\(entry.pid)", protectionMessage(response.reason ?? entry.protectionReason)])
        case .invalidPID, .failed:
            return L10n.f("%@ (PID %@)：%@", [entry.name, "\(entry.pid)", response.message ?? L10n.t("结束进程失败。")])
        }
    }

    private func protectionMessage(_ reason: ProcessProtectionReason?) -> String {
        switch reason {
        case .systemProcess:
            return L10n.t("系统进程受保护，无法结束。")
        case .notCurrentUser:
            return L10n.t("该进程属于其他用户，无法结束。")
        case .taskManagerComponent:
            return L10n.t("TaskManager 自身组件受保护，无法结束。")
        case .none:
            return L10n.t("该进程受保护，无法结束。")
        }
    }

    private func stateLabel(_ state: ProcessState) -> String {
        switch state {
        case .runnable: L10n.t("运行中")
        case .sleeping: L10n.t("睡眠")
        case .stopped: L10n.t("已停止")
        case .zombie: L10n.t("僵尸")
        case .creating: L10n.t("创建中")
        case .unknown: L10n.t("未知")
        }
    }

    private func stateColor(_ state: ProcessState) -> Color {
        switch state {
        case .runnable: .green
        case .stopped: .orange
        case .zombie: .red
        case .creating: .yellow
        case .sleeping, .unknown: .secondary
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct ProcessNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private struct ProcessNameCell: View {
    let entry: ProcessEntry

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(entry.canTerminate ? Color.secondary : Color.orange)
                .frame(width: 14)
            Text(entry.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if let kind = entry.kind {
                Text(kindLabel(kind))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
        }
    }

    private var icon: String {
        if !entry.canTerminate { return Symbol.resolve("lock.fill", "lock") }
        switch entry.state {
        case .runnable: return "bolt.fill"
        case .sleeping: return "moon.fill"
        case .stopped: return "pause.fill"
        case .zombie: return "xmark"
        default: return "circle.fill"
        }
    }

    private func kindLabel(_ kind: ProcessKind) -> String {
        switch kind {
        case .taskManager: L10n.t("主程序")
        case .helper: L10n.t("后台助手")
        case .powermetrics: "powermetrics"
        }
    }
}

private struct ProcessInspectorView: View {
    let entry: ProcessEntry
    let details: ProcessDetails?
    let entries: [ProcessEntry]
    let logicalCPUs: Int
    let cpuDisplayMode: ProcessCPUDisplayMode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Text(entry.name)
                        .font(.headline)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    if !entry.canTerminate {
                        Label(L10n.t("受保护"), systemImage: Symbol.resolve("lock.fill", "lock"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }

                Divider()

                LabeledContent("PID") {
                    Text(verbatim: String(entry.pid))
                        .monospacedDigit()
                        .textSelection(.enabled)
                }
                LabeledContent(L10n.t("用户")) {
                    Text(entry.userName)
                        .textSelection(.enabled)
                }
                LabeledContent(L10n.t("状态")) {
                    Text(stateLabel)
                }
                LabeledContent("CPU %") {
                    Text(Fmt.processCPU(entry.cpuCores, logicalCPUs: logicalCPUs, mode: cpuDisplayMode))
                        .monospacedDigit()
                }
                LabeledContent(L10n.t("内存")) {
                    Text(entry.memoryFootprint.map { Fmt.bytes($0) } ?? "—")
                        .monospacedDigit()
                }
                LabeledContent(L10n.t("父进程")) {
                    Text(parentDescription)
                        .textSelection(.enabled)
                }
                LabeledContent(L10n.t("线程数")) {
                    Text("\(entry.threadCount)")
                        .monospacedDigit()
                }
                LabeledContent(L10n.t("CPU 时间")) {
                    Text(Fmt.cpuTime(entry.totalCPUTimeSeconds))
                        .monospacedDigit()
                }
                LabeledContent(L10n.t("启动时间")) {
                    Text(Fmt.processStart(entry.startDate))
                        .monospacedDigit()
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("路径"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(entry.executablePath ?? "—")
                        .font(.callout)
                        .textSelection(.enabled)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("命令行"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(commandLine)
                        .font(.callout)
                        .textSelection(.enabled)
                }

                if !entry.canTerminate {
                    Divider()
                    Text(protectionReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var displayedState: ProcessState {
        if entry.state == .runnable, (entry.cpuCores ?? 0) < 0.0005 { return .sleeping }
        return entry.state
    }

    private var stateLabel: String {
        switch displayedState {
        case .runnable: L10n.t("运行中")
        case .sleeping: L10n.t("睡眠")
        case .stopped: L10n.t("已停止")
        case .zombie: L10n.t("僵尸")
        case .creating: L10n.t("创建中")
        case .unknown: L10n.t("未知")
        }
    }

    private var parentDescription: String {
        guard entry.parentPID > 1 else { return "—" }
        if let parent = entries.first(where: { $0.pid == entry.parentPID }) {
            return "\(parent.name) (PID \(String(parent.pid)))"
        }
        return "PID \(String(entry.parentPID))"
    }

    private var commandLine: String {
        guard let details, !details.arguments.isEmpty else { return "—" }
        return details.arguments.joined(separator: " ")
    }

    private var protectionReason: String {
        switch entry.protectionReason {
        case .systemProcess: L10n.t("系统进程受保护，无法结束。")
        case .notCurrentUser: L10n.t("该进程属于其他用户，无法结束。")
        case .taskManagerComponent: L10n.t("TaskManager 自身组件受保护，无法结束。")
        case .none: L10n.t("该进程受保护，无法结束。")
        }
    }
}
