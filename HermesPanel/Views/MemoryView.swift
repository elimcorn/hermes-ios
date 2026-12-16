import SwiftUI
import ChunUI

/// Memory & User Profile reader/editor backed by `GET /v1/memory` and `POST /v1/memory` (N-04 / N-05).
struct MemoryView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var selectedTarget: MemoryTarget = .memory
    @State private var searchQuery = ""

    private var currentFile: MemoryFile {
        store.memoryFile(for: selectedTarget)
    }

    private var allEntries: [MemoryEntry] {
        currentFile.rawEntries
    }

    private var trimmedSearch: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var entries: [MemoryEntry] {
        let q = trimmedSearch
        guard !q.isEmpty else { return allEntries }
        return allEntries.filter { $0.displayText.localizedCaseInsensitiveContains(q) }
    }

    private var canWrite: Bool {
        store.gatewayCapabilities.memoryWriteAPI
    }

    private var isNearCharLimit: Bool {
        Double(currentFile.charCount) >= Double(selectedTarget.softCharLimit) * 0.85
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    tabBar

                    searchBar

                    Text("记忆是网关 Agent 长期保留的事实，修改会影响后续对话。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .fixedSize(horizontal: false, vertical: true)

                    metaHeader

                    if let error = store.memoryError {
                        errorBanner(error)
                    }

                    if store.memoryLoading && !store.memoryLoaded {
                        loadingCard
                    } else if !currentFile.exists && allEntries.isEmpty {
                        emptyCard(title: "尚未创建", detail: "\(currentFile.filename) 尚未在网关创建。")
                    } else if allEntries.isEmpty {
                        emptyCard(title: "暂无记忆", detail: "当前文件没有已保存的条目。")
                    } else if entries.isEmpty {
                        emptyCard(title: "无匹配条目", detail: "未找到包含「\(trimmedSearch)」的条目。")
                    } else {
                        VStack(spacing: 10) {
                            ForEach(entries) { entry in
                                entryCard(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
            .refreshable {
                await store.refreshMemory(force: true)
            }
            .accessibilityIdentifier("memory.list")
        }
        .background(Color.cc.background.ignoresSafeArea())
        .task {
            await store.refreshMemory()
        }
    }

    // MARK: - Header & Tabs

    private var headerBar: some View {
        ZStack {
            Text("记忆")
                .ccText(font: .cc.baseBold, color: .cc.foreground)

            HStack {
                Button(action: onBack) {
                    Text("返回")
                        .ccText(font: .cc.base, color: .cc.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                if canWrite {
                    Button {
                        presentEditor(mode: .add)
                    } label: {
                        PikaIcon(PikaIcon.Name.plus, size: 18, color: .cc.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.memorySaving)
                    .accessibilityIdentifier("memory.add")
                    .accessibilityLabel("新增记忆")
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color.cc.panel)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.cc.border).frame(height: 1)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            tabButton(.memory, identifier: "memory.tab.memory")
            tabButton(.user, identifier: "memory.tab.user")
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.muted))
    }

    private func tabButton(_ target: MemoryTarget, identifier: String) -> some View {
        let active = selectedTarget == target
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedTarget = target
            }
        } label: {
            Text(target.title)
                .ccText(font: active ? .cc.baseBold : .cc.base, color: active ? .cc.foreground : .cc.mutedForeground)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? Color.cc.card : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            PikaIcon(PikaIcon.Name.search, size: 15, color: .cc.mutedForeground)
            TextField("搜索\(selectedTarget.title)条目", text: $searchQuery)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("memory.search")
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    PikaIcon(PikaIcon.Name.close, size: 14, color: .cc.mutedForeground)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private var statsText: String {
        let formattedChars = NumberFormatter.localizedString(from: NSNumber(value: currentFile.charCount), number: .decimal)
        if trimmedSearch.isEmpty {
            return "\(allEntries.count) 条 · \(formattedChars) 字"
        }
        return "匹配 \(entries.count) / \(allEntries.count) 条 · \(formattedChars) 字"
    }

    private var metaHeader: some View {
        HStack(spacing: 8) {
            Text(statsText)
                .ccText(font: .cc.sm, color: isNearCharLimit ? .cc.warning : .cc.mutedForeground)
                .lineLimit(1)
                .accessibilityIdentifier("memory.stats")
            Spacer(minLength: 4)
            if let updatedAt = currentFile.updatedAt {
                Text("北京时间 \(MemoryEntryParser.formatBeijingTime(updatedAt))")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Entry Card

    private func entryCard(_ entry: MemoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            highlightedText(entry.displayText, query: trimmedSearch)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Text("字数 \(entry.displayText.count)")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)

                Spacer(minLength: 4)

                if canWrite {
                    Button {
                        presentEditor(mode: .edit(original: entry))
                    } label: {
                        HStack(spacing: 4) {
                            PikaIcon(PikaIcon.Name.edit, size: 13, color: .cc.mutedForeground)
                            Text("编辑")
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        confirmDelete(entry)
                    } label: {
                        HStack(spacing: 4) {
                            PikaIcon(PikaIcon.Name.trash, size: 13, color: .cc.destructive)
                            Text("删除")
                                .ccText(font: .cc.sm, color: .cc.destructive)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            guard canWrite else { return }
            presentEditor(mode: .edit(original: entry))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("memory.row.\(entry.index)")
    }

    private func highlightedText(_ source: String, query: String) -> Text {
        guard !query.isEmpty else { return Text(source) }
        var attributed = AttributedString(source)
        var searchStart = source.startIndex
        while let range = source.range(of: query, options: [.caseInsensitive], range: searchStart..<source.endIndex) {
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].foregroundColor = Color.cc.primary
                attributed[attrRange].backgroundColor = Color.cc.primary.opacity(0.16)
            }
            searchStart = range.upperBound
        }
        return Text(attributed)
    }

    // MARK: - Write Actions (N-05)

    private enum EditorMode {
        case add
        case edit(original: MemoryEntry)
    }

    private func presentEditor(mode: EditorMode) {
        let target = selectedTarget
        let isAdd: Bool
        let initialDisplay: String
        let rawOldText: String?
        switch mode {
        case .add:
            isAdd = true
            initialDisplay = ""
            rawOldText = nil
        case let .edit(original):
            isAdd = false
            initialDisplay = original.displayText
            rawOldText = original.rawText
        }

        AppHelper.shared.presentSheet(.sheet) {
            MemoryEditorSheet(
                title: isAdd ? "新增\(target.title)" : "编辑\(target.title)",
                target: target,
                initialText: initialDisplay,
                onSave: { newText in
                    let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        return "内容不能为空"
                    }
                    if !isAdd && trimmed == initialDisplay {
                        // Content unchanged: close cleanly without sending a request.
                        return nil
                    }
                    // N-17: pass exact raw text between `§` delimiters as `old_text`.
                    let err = await store.writeMemory(
                        target: target,
                        action: isAdd ? .add : .patch,
                        content: trimmed,
                        oldText: rawOldText
                    )
                    if err == nil {
                        CCToastCenter.shared.show(.success, isAdd ? "已添加记忆" : "已更新记忆")
                    }
                    return err
                }
            )
            .environmentObject(store)
        }
    }

    private func confirmDelete(_ entry: MemoryEntry) {
        let target = selectedTarget
        AppHelper.shared.showBottomAlert(
            title: "删除这条\(target.title)？",
            message: "删除后将立即同步到网关，并影响后续对话。",
            actions: [
                CCAlertAction(title: "删除", role: .destructive) {
                    Task {
                        if let err = await store.writeMemory(target: target, action: .remove, oldText: entry.rawText) {
                            CCToastCenter.shared.show(.error, err)
                        } else {
                            CCToastCenter.shared.show(.success, "已删除记忆")
                        }
                    }
                }
            ]
        )
    }

    // MARK: - States

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.cc.destructive)
            Text(message)
                .ccText(font: .cc.sm, color: .cc.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("重试") {
                Task { await store.refreshMemory(force: true) }
            }
            .font(.cc.smBold)
            .foregroundStyle(Color.cc.primary)
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cc.destructive.opacity(0.35), lineWidth: 1))
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在加载记忆…")
                .ccText(font: .cc.base, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private func emptyCard(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "brain")
                .font(.system(size: 24))
                .foregroundStyle(Color.cc.mutedForeground)
            Text(title)
                .ccText(font: .cc.baseBold, color: .cc.foreground)
            Text(detail)
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }
}

/// Imperative ChunUI sheet for adding or editing a single memory entry (N-05).
/// Preserves user input on server error and disables submission while in flight.
private struct MemoryEditorSheet: View {
    let title: String
    let target: MemoryTarget
    let initialText: String
    let onSave: (String) async -> String?

    @State private var text: String
    @State private var saving = false
    @State private var errorMessage: String?

    init(title: String, target: MemoryTarget, initialText: String, onSave: @escaping (String) async -> String?) {
        self.title = title
        self.target = target
        self.initialText = initialText
        self.onSave = onSave
        _text = State(initialValue: initialText)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nearLimit: Bool {
        Double(text.count) >= Double(target.softCharLimit) * 0.85
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .ccText(font: .cc.baseBold, color: .cc.foreground)

                HStack {
                    Button("取消") {
                        AppHelper.shared.dismissSheet()
                    }
                    .font(.cc.base)
                    .foregroundStyle(Color.cc.mutedForeground)
                    .buttonStyle(.plain)
                    .disabled(saving)

                    Spacer()

                    Button {
                        submit()
                    } label: {
                        if saving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("保存")
                                .ccText(font: .cc.baseBold, color: trimmed.isEmpty ? .cc.mutedForeground : .cc.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(saving || trimmed.isEmpty)
                    .accessibilityIdentifier("memory.editor.save")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Color.cc.panel)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 1)
            }

            VStack(alignment: .leading, spacing: 12) {
                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.cc.destructive)
                        Text(errorMessage)
                            .ccText(font: .cc.sm, color: .cc.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.destructive.opacity(0.10)))
                }

                TextEditor(text: $text)
                    .font(.cc.base)
                    .foregroundStyle(Color.cc.foreground)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 180)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.input))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                    .disabled(saving)
                    .accessibilityIdentifier("memory.editor.input")

                HStack {
                    Text("单条字数 \(text.count)（\(target.title)参考上限 \(target.softCharLimit) 字）")
                        .ccText(font: .cc.sm, color: nearLimit ? .cc.warning : .cc.mutedForeground)
                    Spacer()
                }

                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .background(Color.cc.background.ignoresSafeArea())
    }

    private func submit() {
        guard !saving, !trimmed.isEmpty else { return }
        saving = true
        errorMessage = nil
        Task {
            let err = await onSave(text)
            saving = false
            if let err {
                // Keep user text intact so they can adjust and retry.
                errorMessage = err
            } else {
                AppHelper.shared.dismissSheet()
            }
        }
    }
}
