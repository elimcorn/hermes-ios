import SwiftUI
import UIKit

struct CellFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The conversation list, shown as a drawer from the leading edge.
/// Supports R-06 pinning & batch management (with 5-second undo) and R-07
/// debounced full-text search with scope/archived toggles and server grouping.
struct ConversationDrawer: View {
    @EnvironmentObject private var store: AppStore
    let width: CGFloat
    let frames: [String: CGRect]
    let onSelect: (String) -> Void
    let onSelectSearchHit: ((ConversationSearchHit) -> Void)?
    let onNew: () -> Void
    let onLongPress: (Conversation, CGRect) -> Void
    let onOpenServer: (ServerSession) -> Void
    let onForkServer: (ServerSession) -> Void

    init(width: CGFloat,
         frames: [String: CGRect],
         onSelect: @escaping (String) -> Void,
         onSelectSearchHit: ((ConversationSearchHit) -> Void)? = nil,
         onNew: @escaping () -> Void,
         onLongPress: @escaping (Conversation, CGRect) -> Void,
         onOpenServer: @escaping (ServerSession) -> Void,
         onForkServer: @escaping (ServerSession) -> Void) {
        self.width = width
        self.frames = frames
        self.onSelect = onSelect
        self.onSelectSearchHit = onSelectSearchHit
        self.onNew = onNew
        self.onLongPress = onLongPress
        self.onOpenServer = onOpenServer
        self.onForkServer = onForkServer
    }

    @State private var searchQuery = ""
    @State private var debouncedQuery = ""
    @State private var debounceTask: Task<Void, Never>?
    @State private var searchScope: ConversationSearch.Scope = .titleAndBody
    @State private var includeArchived = false

    // R-06 Batch selection mode
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var confirmBatchDelete = false

    @State private var renameTarget: ServerSession?
    @State private var renameText = ""
    @State private var deleteTarget: ServerSession?

    private var trimmedQuery: String {
        debouncedQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchGroups: [AppStore.ServerSearchGroup] {
        store.searchAcrossBackends(query: debouncedQuery,
                                   scope: searchScope,
                                   includeArchived: includeArchived)
    }

    private var allSelectableIDs: Set<String> {
        Set(store.activeConversations.map(\.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if !selectMode {
                Button(action: onNew) {
                    HStack(spacing: 7) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("新建对话")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cellBG)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .accessibilityIdentifier("drawer.new")
                .accessibilityLabel("新建对话")

                searchBar
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchControls
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
            }

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
                .padding(.top, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !trimmedQuery.isEmpty {
                        searchResultsContent
                    } else {
                        normalListContent
                    }

                    if trimmedQuery.isEmpty, !selectMode, store.supportsServerSessions {
                        serverSection
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }

            if let undo = store.undoBanner {
                undoToast(undo)
            }

            if selectMode {
                batchActionBar
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebarBG.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.hairline).frame(width: 1)
        }
        .onChange(of: searchQuery) { _, newValue in
            debounceTask?.cancel()
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                debouncedQuery = ""
                return
            }
            debounceTask = Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { debouncedQuery = newValue }
            }
        }
        .task {
            await store.refreshServerSessions()
        }
        .confirmationDialog("删除选中的 \(selectedIDs.count) 个对话？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.batchDelete(selectedIDs)
                selectedIDs.removeAll()
                selectMode = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后可在 5 秒内撤销。")
        }
        .alert("重命名会话", isPresented: renameBinding) {
            TextField("会话标题", text: $renameText)
            Button("保存") {
                guard let target = renameTarget else { return }
                let title = renameText
                renameTarget = nil
                Task { await store.renameServerSession(sessionID: target.id, title: title) }
            }
            Button("取消", role: .cancel) { renameTarget = nil }
        }
        .alert("删除服务器会话？", isPresented: deleteBinding) {
            Button("删除", role: .destructive) {
                guard let target = deleteTarget else { return }
                deleteTarget = nil
                Task { await store.deleteServerSession(sessionID: target.id) }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("会话会从服务器彻底删除，Telegram、CLI 和桌面端都将看不到它。")
        }
    }

    // MARK: - Header & Batch Mode (R-06)

    private var headerBar: some View {
        HStack(spacing: 6) {
            Text(selectMode ? "已选 \(selectedIDs.count) 项" : "对话")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 6)
            if !selectMode, let backend = store.activeBackend {
                Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("drawer.server")
            }
            if trimmedQuery.isEmpty && !store.activeConversations.isEmpty {
                Button(selectMode ? "完成" : "选择") {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        selectMode.toggle()
                        selectedIDs.removeAll()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
                .accessibilityIdentifier("drawer.selectMode")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var batchActionBar: some View {
        let allSelected = !allSelectableIDs.isEmpty && selectedIDs == allSelectableIDs
        return HStack(spacing: 10) {
            Button(allSelected ? "取消全选" : "全选") {
                if allSelected {
                    selectedIDs.removeAll()
                } else {
                    selectedIDs = allSelectableIDs
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.accent)

            Spacer(minLength: 4)

            Button {
                store.batchArchive(selectedIDs)
                selectedIDs.removeAll()
                selectMode = false
            } label: {
                Label("归档", systemImage: "archivebox")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selectedIDs.isEmpty ? Theme.textSecondary : Theme.textPrimary)
            }
            .disabled(selectedIDs.isEmpty)

            Button {
                confirmBatchDelete = true
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selectedIDs.isEmpty ? Theme.textSecondary : Theme.danger)
            }
            .disabled(selectedIDs.isEmpty)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.card)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private func undoToast(_ undo: AppStore.UndoDeleteBanner) -> some View {
        HStack(spacing: 8) {
            Text(undo.message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("撤销") {
                store.undoLastDelete()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .buttonStyle(.plain)
            .accessibilityIdentifier("drawer.undoDelete")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    // MARK: - Normal list with Pinned Section (R-06)

    @ViewBuilder
    private var normalListContent: some View {
        let pinned = store.pinnedConversations
        let regular = store.unpinnedConversations

        if !pinned.isEmpty {
            sectionLabel("已置顶")
            ForEach(pinned) { conversation in
                conversationRow(conversation, snippet: nil, showArchivedBadge: false)
            }
            if !regular.isEmpty {
                sectionLabel("全部对话")
            }
        }

        ForEach(regular) { conversation in
            conversationRow(conversation, snippet: nil, showArchivedBadge: false)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.textSecondary.opacity(0.8))
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    // MARK: - Search Results Grouped by Server (R-07)

    @ViewBuilder
    private var searchResultsContent: some View {
        if searchGroups.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.textSecondary.opacity(0.65))
                Text("没有找到与“\(trimmedQuery)”相关的对话")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 28)
            .accessibilityIdentifier("drawer.search.empty")
        } else {
            ForEach(searchGroups) { group in
                if searchGroups.count > 1 || group.backendID != store.activeBackendID {
                    sectionLabel(group.backendName)
                }
                ForEach(group.hits) { hit in
                    DrawerRow(conversation: hit.conversation,
                              selected: group.backendID == store.activeBackendID && store.selectedID == hit.conversation.id,
                              highlightQuery: trimmedQuery,
                              snippet: hit.snippet,
                              showArchivedBadge: hit.isArchived)
                        .onTapGesture {
                            if let onSelectSearchHit {
                                onSelectSearchHit(hit)
                            } else {
                                store.openSearchHit(hit)
                                onSelect(hit.conversation.id)
                            }
                        }
                }
            }
        }
    }

    private func conversationRow(_ conversation: Conversation, snippet: String?, showArchivedBadge: Bool) -> some View {
        let isChecked = selectedIDs.contains(conversation.id)
        return DrawerRow(conversation: conversation,
                         selected: !selectMode && store.selectedID == conversation.id,
                         highlightQuery: trimmedQuery,
                         snippet: snippet,
                         showArchivedBadge: showArchivedBadge,
                         selectMode: selectMode,
                         checked: isChecked)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: CellFramePreferenceKey.self,
                        value: [conversation.id: proxy.frame(in: .named("root"))]
                    )
                }
            )
            .onTapGesture {
                if selectMode {
                    if isChecked { selectedIDs.remove(conversation.id) }
                    else { selectedIDs.insert(conversation.id) }
                } else {
                    onSelect(conversation.id)
                }
            }
            .onLongPressGesture(minimumDuration: 0.35) {
                guard !selectMode else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if let frame = frames[conversation.id] {
                    onLongPress(conversation, frame)
                }
            }
    }

    // MARK: - Search bar & R-07 controls

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            TextField("搜索对话标题或内容", text: $searchQuery)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("drawer.search")
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    debouncedQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
                .accessibilityIdentifier("drawer.search.clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inputBG)
        )
    }

    private var searchControls: some View {
        HStack(spacing: 6) {
            ForEach(ConversationSearch.Scope.allCases) { scope in
                Button {
                    searchScope = scope
                } label: {
                    Text(scope.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(searchScope == scope ? Color.white : Theme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(searchScope == scope ? Theme.accent : Theme.inputBG)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Button {
                includeArchived.toggle()
            } label: {
                Text("含归档")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(includeArchived ? Color.white : Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(includeArchived ? Theme.accent : Theme.inputBG)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("drawer.search.includeArchived")
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    // MARK: - Server sessions

    @ViewBuilder
    private var serverSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("服务器会话")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Text("与 Telegram / CLI 共用")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    Task { await store.refreshServerSessions() }
                } label: {
                    if store.serverSessionsLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 16, height: 16)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("drawer.server.refresh")
                .accessibilityLabel("刷新服务器会话")
            }
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 4)

            if let error = store.serverSessionsError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .lineLimit(3)
            } else if store.serverSessions.isEmpty {
                Text(store.serverSessionsLoading ? "正在读取…" : "服务器上还没有会话")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
            } else {
                ForEach(store.serverSessions) { session in
                    let boundID = boundConversationID(for: session.id)
                    ServerSessionRow(session: session,
                                     bound: boundID != nil,
                                     selected: boundID != nil && boundID == store.selectedID)
                        .onTapGesture { onOpenServer(session) }
                        .contextMenu {
                            Button {
                                renameTarget = session
                                renameText = session.title ?? session.displayTitle
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            Button {
                                onForkServer(session)
                            } label: {
                                Label("创建分支", systemImage: "arrow.triangle.branch")
                            }
                            Button(role: .destructive) {
                                deleteTarget = session
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
            }
        }
    }

    private func boundConversationID(for sessionID: String) -> String? {
        store.conversations.first(where: { $0.serverSessionID == sessionID })?.id
    }
}

struct ServerSessionRow: View {
    let session: ServerSession
    let bound: Bool
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "server.rack")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(bound ? Theme.accent : Theme.textSecondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayTitle)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if bound {
                Text("已打开")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.cellSelected : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityIdentifier("drawer.server.\(session.id)")
        .accessibilityLabel("服务器会话 \(session.displayTitle)")
    }

    private var subtitle: String {
        var parts: [String] = [session.sourceLabel]
        if let count = session.messageCount, count > 0 {
            parts.append("\(count) 条消息")
        }
        if !session.timeText.isEmpty {
            parts.append(session.timeText)
        }
        return parts.joined(separator: " · ")
    }
}

struct DrawerRow: View {
    let conversation: Conversation
    let selected: Bool
    var highlightQuery: String = ""
    var snippet: String? = nil
    var showArchivedBadge: Bool = false
    var selectMode: Bool = false
    var checked: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            if selectMode {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(checked ? Theme.accent : Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if conversation.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.accent)
                    }
                    Text(Self.highlighted(conversation.title,
                                          query: highlightQuery,
                                          fontSize: 14,
                                          baseWeight: selected ? .semibold : .regular,
                                          baseColor: selected ? Theme.textPrimary : Theme.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if showArchivedBadge {
                        Text("已归档")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.stroke.opacity(0.1)))
                    }
                }
                if let snippet, !snippet.isEmpty {
                    Text(Self.highlighted(snippet,
                                          query: highlightQuery,
                                          fontSize: 11.5,
                                          baseWeight: .regular,
                                          baseColor: Theme.textSecondary.opacity(0.8)))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, snippet == nil ? 0 : 7)
        .frame(minHeight: 42)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.cellSelected : Color.clear)
        )
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 22)
            }
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("drawer.row.\(conversation.title)")
        .accessibilityLabel("对话 \(conversation.title)")
    }

    private static func highlighted(_ text: String,
                                    query: String,
                                    fontSize: CGFloat,
                                    baseWeight: Font.Weight,
                                    baseColor: Color) -> AttributedString {
        var result = AttributedString(text)
        result.font = .system(size: fontSize, weight: baseWeight)
        result.foregroundColor = baseColor
        guard !query.isEmpty else { return result }
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let range = text.range(of: query, options: .caseInsensitive, range: cursor..<text.endIndex) {
            if let lower = AttributedString.Index(range.lowerBound, within: result),
               let upper = AttributedString.Index(range.upperBound, within: result) {
                result[lower..<upper].foregroundColor = Theme.accent
                result[lower..<upper].font = .system(size: fontSize, weight: .semibold)
            }
            cursor = range.upperBound
        }
        return result
    }
}

/// Actions for a local conversation: pin/unpin (R-06), rename, archive, and delete.
struct ConversationMenuCard: View {
    var isPinned: Bool = false
    var onTogglePin: (() -> Void)? = nil
    let onRename: () -> Void
    let onDelete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let onTogglePin {
                row(title: isPinned ? "取消置顶" : "置顶",
                    icon: isPinned ? "pin.slash" : "pin",
                    color: Theme.accent,
                    action: onTogglePin)
                divider
            }

            row(title: "重命名",
                icon: "pencil",
                color: Theme.textPrimary,
                action: onRename)

            divider

            row(title: "归档",
                icon: "archivebox",
                color: Theme.textSecondary,
                action: onArchive)

            divider

            row(title: "删除",
                icon: "trash",
                color: Theme.danger,
                action: onDelete)
        }
        .frame(width: 150)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.stroke.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.leading, 12)
    }

    private func row(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.\(title)")
    }
}
