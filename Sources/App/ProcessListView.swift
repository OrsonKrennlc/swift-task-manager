import SwiftUI
import AppKit
import TaskManagerCore

// MARK: - Process page

private enum ProcessSortColumn: String, CaseIterable {
    case name
    case pid
    case user
    case cpu
    case memory
    case state
    case start

    var title: String {
        switch self {
        case .name: L10n.t("进程名")
        case .pid: "PID"
        case .user: L10n.t("用户")
        case .cpu: L10n.t("CPU %")
        case .memory: L10n.t("内存")
        case .state: L10n.t("状态")
        case .start: L10n.t("启动时间")
        }
    }

    /// Initial fixed widths; the name column takes the remaining width.
    var defaultWidth: CGFloat {
        switch self {
        case .name: 240
        case .pid: 64
        case .user: 84
        case .cpu: 72
        case .memory: 82
        case .state: 56
        case .start: 92
        }
    }

    var minWidth: CGFloat {
        switch self {
        case .name: 120
        case .pid: 50
        case .user: 56
        case .cpu: 58
        case .memory: 68
        case .state: 46
        case .start: 82
        }
    }

    /// The column immediately to the left, whose border this column's resize handle adjusts.
    var previousColumn: ProcessSortColumn? {
        switch self {
        case .name: nil
        case .pid: .name
        case .user: .pid
        case .cpu: .user
        case .memory: .cpu
        case .state: .memory
        case .start: .state
        }
    }

    var alignment: Alignment {
        switch self {
        case .name, .user, .state, .start: .leading
        case .pid, .cpu, .memory: .trailing
        }
    }

    var prefersAscending: Bool {
        switch self {
        case .cpu, .memory: false
        default: true
        }
    }
}

/// macOS 27 reports SRUN for sleeping processes through both libproc and sysctl. Treat a runnable
/// process as sleeping until it actually spends CPU time in the sample window (and would display a
/// non-zero percentage in the current CPU display mode).
private func effectiveProcessState(_ entry: ProcessEntry,
                                  logicalCPUs: Int,
                                  mode: ProcessCPUDisplayMode) -> ProcessState {
    guard entry.state == .runnable else { return entry.state }
    let cores = entry.cpuCores ?? 0
    let threshold: Double
    switch mode {
    case .wholeMachine: threshold = 0.0005 * Double(max(logicalCPUs, 1))
    case .perCore: threshold = 0.0005
    }
    return cores < threshold ? .sleeping : .runnable
}

struct ProcessListView: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var helper: HelperConnection

    @State private var searchText = ""
    @State private var selection: Set<Int32> = []
    @State private var sortKey: ProcessSortColumn = .cpu
    @State private var sortAscending = false
    @State private var anchorPID: Int32?
    @State private var showInspector = false
    @State private var details: ProcessDetails?
    @State private var detailsPID: Int32?
    @State private var pendingTermination: [ProcessEntry] = []
    @State private var skippedProtectedCount = 0
    @State private var showTerminateConfirm = false
    @State private var notice: ProcessNotice?
    @State private var isTerminating = false
    @State private var columnWidths: [ProcessSortColumn: CGFloat] = Dictionary(
        uniqueKeysWithValues: ProcessSortColumn.allCases.map { ($0, $0.defaultWidth) }
    )
    @State private var hasCustomWidths = false
    @State private var dragBaseline: [ProcessSortColumn: CGFloat]?
    @State private var draggingColumn: ProcessSortColumn?

    private static let refreshIntervalMilliseconds = 1000
    private static let topID = "process-list-top"
    private static let tableSpace = "process-table-space"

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
        return sortedEntries(matched)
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
        .inspector(isPresented: $showInspector) {
            inspectorContent
                .inspectorColumnWidth(min: 210, ideal: 240, max: 300)
        }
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

    // MARK: Sorting

    private func sortedEntries(_ list: [ProcessEntry]) -> [ProcessEntry] {
        guard list.count > 1 else { return list }
        let key = sortKey
        let ascending = sortAscending
        return list.sorted { lhs, rhs in
            let result: ComparisonResult
            switch key {
            case .name:
                result = lhs.name.localizedStandardCompare(rhs.name)
            case .pid:
                result = lhs.pid == rhs.pid ? .orderedSame : (lhs.pid < rhs.pid ? .orderedAscending : .orderedDescending)
            case .user:
                result = lhs.userName.localizedStandardCompare(rhs.userName)
            case .cpu:
                let a = lhs.cpuCores ?? -1
                let b = rhs.cpuCores ?? -1
                result = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            case .memory:
                let a = lhs.memoryFootprint ?? 0
                let b = rhs.memoryFootprint ?? 0
                result = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            case .state:
                let a = effectiveProcessState(lhs, logicalCPUs: logicalCPUs, mode: model.processCPUDisplay).sortOrder
                let b = effectiveProcessState(rhs, logicalCPUs: logicalCPUs, mode: model.processCPUDisplay).sortOrder
                result = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            case .start:
                let a = lhs.startDate ?? .distantPast
                let b = rhs.startDate ?? .distantPast
                result = a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            }
            if result == .orderedSame { return lhs.pid < rhs.pid }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    private func toggleSort(_ column: ProcessSortColumn) {
        if sortKey == column {
            sortAscending.toggle()
        } else {
            sortKey = column
            sortAscending = column.prefersAscending
        }
    }

    private func displayedState(for entry: ProcessEntry) -> ProcessState {
        effectiveProcessState(entry, logicalCPUs: logicalCPUs, mode: model.processCPUDisplay)
    }

    // MARK: Table

    private var processTable: some View {
        let rows = filteredEntries
        return GeometryReader { geometry in
            let availableWidth = geometry.size.width
            let widths = resolvedWidths(availableWidth: availableWidth)
            let totalWidth = ProcessSortColumn.allCases.reduce(CGFloat.zero) { $0 + (widths[$1] ?? 0) }
            let contentWidth = max(availableWidth, totalWidth)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    columnHeader(widths: widths, contentWidth: contentWidth, availableWidth: availableWidth)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                Color.clear
                                    .frame(height: 0)
                                    .id(Self.topID)
                                ForEach(rows.indices, id: \.self) { index in
                                    rowView(rows[index], index: index, widths: widths,
                                            contentWidth: contentWidth)
                                }
                            }
                            .padding(.bottom, 6)
                        }
                        .onChange(of: sortKey) { _, _ in
                            proxy.scrollTo(Self.topID, anchor: .top)
                        }
                        .onChange(of: sortAscending) { _, _ in
                            proxy.scrollTo(Self.topID, anchor: .top)
                        }
                    }
                    .overlay {
                        if snapshot != nil, rows.isEmpty {
                            ContentUnavailableView {
                                Label(L10n.t("没有匹配的进程"), systemImage: "magnifyingglass")
                            }
                        }
                    }
                }
                .frame(width: contentWidth, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .coordinateSpace(.named(Self.tableSpace))
        .onChange(of: selection) { _, newValue in
            if newValue.count == 1 { showInspector = true }
            updateDetails(for: newValue)
        }
        .onChange(of: helper.processSnapshot) { _, newValue in
            guard let newValue else { return }
            let existing = Set(newValue.entries.map(\.pid))
            let pruned = selection.intersection(existing)
            if pruned != selection { selection = pruned }
            if let anchor = anchorPID, !existing.contains(anchor) { anchorPID = nil }
            if let pid = detailsPID, !existing.contains(pid) {
                details = nil
                detailsPID = nil
            }
        }
    }

    // MARK: Column layout and resizing

    private func resolvedWidths(availableWidth: CGFloat) -> [ProcessSortColumn: CGFloat] {
        if hasCustomWidths {
            var widths = columnWidths
            for column in ProcessSortColumn.allCases where widths[column] == nil {
                widths[column] = column.defaultWidth
            }
            return widths
        }
        var widths = columnWidths
        let fixed = ProcessSortColumn.allCases
            .filter { $0 != .name }
            .reduce(CGFloat.zero) { $0 + (columnWidths[$1] ?? $1.defaultWidth) }
        widths[.name] = max(ProcessSortColumn.name.minWidth, availableWidth - fixed)
        return widths
    }

    private func resizeGesture(for rightColumn: ProcessSortColumn, availableWidth: CGFloat) -> some Gesture {
        // Use the fixed table coordinate space: the divider moves with the column, so a local
        // coordinate space would make the translation feed back into the width and oscillate.
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.tableSpace))
            .onChanged { value in
                if draggingColumn != rightColumn {
                    draggingColumn = rightColumn
                    dragBaseline = resolvedWidths(availableWidth: availableWidth)
                }
                guard let baseline = dragBaseline, let leftColumn = rightColumn.previousColumn else { return }
                // Only the column to the left of the divider changes width; every column to the right
                // keeps its width and moves along with the divider.
                var updated = baseline
                let baseLeft = baseline[leftColumn] ?? leftColumn.defaultWidth
                updated[leftColumn] = max(leftColumn.minWidth, baseLeft + value.translation.width)
                columnWidths = updated
                hasCustomWidths = true
            }
            .onEnded { _ in
                draggingColumn = nil
                dragBaseline = nil
            }
    }

    private func columnHeader(widths: [ProcessSortColumn: CGFloat], contentWidth: CGFloat,
                              availableWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(ProcessSortColumn.allCases, id: \.self) { column in
                headerCell(column)
                    .frame(width: widths[column], alignment: column.alignment)
                    .overlay(alignment: .leading) {
                        if column.previousColumn != nil {
                            ZStack {
                                Color.clear
                                Rectangle()
                                    .fill(Color(nsColor: .separatorColor).opacity(0.6))
                                    .frame(width: 1)
                                    .padding(.vertical, 4)
                            }
                            .frame(width: 11)
                            .offset(x: -5.5)
                            .contentShape(Rectangle())
                            .gesture(resizeGesture(for: column, availableWidth: availableWidth))
                            .onHover { inside in
                                if inside {
                                    NSCursor.resizeLeftRight.set()
                                } else {
                                    NSCursor.arrow.set()
                                }
                            }
                            .onTapGesture {}
                        }
                    }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
        .frame(height: 30)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func headerCell(_ column: ProcessSortColumn) -> some View {
        HStack(spacing: 3) {
            Text(column.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(sortKey == column ? Color.primary : Color.secondary)
                .lineLimit(1)
            if sortKey == column {
                Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: column.alignment)
        .padding(.horizontal, column == .name ? 12 : 10)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { toggleSort(column) }
    }

    private func rowView(_ entry: ProcessEntry, index: Int, widths: [ProcessSortColumn: CGFloat],
                         contentWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            rowCell(entry, column: .name, width: widths[.name] ?? ProcessSortColumn.name.minWidth)
            rowCell(entry, column: .pid, width: widths[.pid] ?? ProcessSortColumn.pid.defaultWidth)
            rowCell(entry, column: .user, width: widths[.user] ?? ProcessSortColumn.user.defaultWidth)
            rowCell(entry, column: .cpu, width: widths[.cpu] ?? ProcessSortColumn.cpu.defaultWidth)
            rowCell(entry, column: .memory, width: widths[.memory] ?? ProcessSortColumn.memory.defaultWidth)
            rowCell(entry, column: .state, width: widths[.state] ?? ProcessSortColumn.state.defaultWidth)
            rowCell(entry, column: .start, width: widths[.start] ?? ProcessSortColumn.start.defaultWidth)
        }
        .font(.callout)
        .lineLimit(1)
        .frame(width: contentWidth, alignment: .leading)
        .clipped()
        .frame(height: 28)
        .background(rowBackground(for: entry, index: index))
        .contentShape(Rectangle())
        .onTapGesture { handleRowClick(entry) }
        .contextMenu { rowContextMenu(for: entry) }
    }

    private func rowCell(_ entry: ProcessEntry, column: ProcessSortColumn, width: CGFloat) -> some View {
        rowCellContent(entry, column: column)
            .frame(maxWidth: .infinity, alignment: column.alignment)
            .padding(.horizontal, column == .name ? 12 : 10)
            .frame(width: width, alignment: column.alignment)
            .overlay(alignment: .leading) {
                if column != .name {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.4))
                        .frame(width: 1)
                        .padding(.vertical, 5)
                }
            }
    }

    @ViewBuilder
    private func rowCellContent(_ entry: ProcessEntry, column: ProcessSortColumn) -> some View {
        switch column {
        case .name:
            ProcessNameCell(entry: entry)
        case .pid:
            Text(verbatim: String(entry.pid))
                .monospacedDigit()
        case .user:
            Text(entry.userName)
                .foregroundStyle(.secondary)
        case .cpu:
            Text(cpuText(for: entry))
                .monospacedDigit()
        case .memory:
            Text(entry.memoryFootprint.map { Fmt.bytes($0) } ?? "—")
                .monospacedDigit()
        case .state:
            let state = displayedState(for: entry)
            Text(stateLabel(state))
                .foregroundStyle(stateColor(state))
        case .start:
            Text(Fmt.processStartCompact(entry.startDate))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func rowBackground(for entry: ProcessEntry, index: Int) -> Color {
        if selection.contains(entry.pid) { return Color.accentColor.opacity(0.18) }
        return index.isMultiple(of: 2) ? .clear : Color.primary.opacity(0.035)
    }

    // MARK: Selection and context menu

    private func handleRowClick(_ entry: ProcessEntry) {
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let pid = entry.pid

        if flags.contains(.shift), let anchor = anchorPID {
            let list = filteredEntries
            if let a = list.firstIndex(where: { $0.pid == anchor }),
               let b = list.firstIndex(where: { $0.pid == pid }) {
                let lower = min(a, b)
                let upper = max(a, b)
                selection = Set(list[lower...upper].map(\.pid))
                return
            }
        }

        if flags.contains(.command) {
            if selection.contains(pid) {
                selection.remove(pid)
            } else {
                selection.insert(pid)
            }
            anchorPID = pid
        } else {
            selection = [pid]
            anchorPID = pid
        }
    }

    private func contextTargets(for entry: ProcessEntry) -> [ProcessEntry] {
        if selection.contains(entry.pid), selection.count > 1 {
            return entries.filter { selection.contains($0.pid) }
        }
        return [entry]
    }

    @ViewBuilder
    private func rowContextMenu(for entry: ProcessEntry) -> some View {
        let targets = contextTargets(for: entry)
        Button(L10n.t("结束任务")) {
            requestTermination(for: targets)
        }
        .disabled(targets.isEmpty || isTerminating)

        Divider()

        Button(L10n.t("复制 PID")) {
            copyToPasteboard(targets.map { String($0.pid) }.joined(separator: "\n"))
        }
        .disabled(targets.isEmpty)

        Button(L10n.t("复制路径")) {
            let paths = targets.compactMap(\.executablePath)
            if !paths.isEmpty {
                copyToPasteboard(paths.joined(separator: "\n"))
            }
        }
        .disabled(targets.allSatisfy { $0.executablePath == nil })
    }

    // MARK: Inspector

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

    // MARK: Termination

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
                    .fixedSize()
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
        effectiveProcessState(entry, logicalCPUs: logicalCPUs, mode: cpuDisplayMode)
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
