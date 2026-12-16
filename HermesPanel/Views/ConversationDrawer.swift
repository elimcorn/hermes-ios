import SwiftUI
import UIKit
import ChunUI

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
    let onOpenSettings: () -> Void

    init(width: CGFloat,
         frames: [String: CGRect],
         onSelect: @escaping (String) -> Void,
         onSelectSearchHit: ((ConversationSearchHit) -> Void)? = nil,
         onNew: @escaping () -> Void,
         onLongPress: @escaping (Conversation, CGRect) -> Void,
         onOpenServer: @escaping (ServerSession) -> Void,
         onForkServer: @escaping (ServerSession) -> Void,
         onOpenSettings: @escaping () -> Void = {}) {
        self.width = width
        self.frames = frames
        self.onSelect = onSelect
        self.onSelectSearchHit = onSelectSearchHit
        self.onNew = onNew
        self.onLongPress = onLongPress
        self.onOpenServer = onOpenServer
        self.onForkServer = onForkServer
        self.onOpenSettings = onOpenSettings
    }

    @State private var searchQuery = ""
    @State private var debouncedQuery = ""
    @State private var debounceTask: Task<Void, Never>?
    @State private var searchScope: ConversationSearch.Scope = .titleAndBody
    @State private var selectedFolder: String? = nil
    @State private var includeArchived = false

    // R-06 Batch selection mode
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []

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
                    HStack(spacing: 8) {
                        Text("新建对话")
                            .ccText(font: .cc.baseBold, color: .cc.foreground)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.cc.border, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(CCNeoPressStyle())
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .accessibilityIdentifier("drawer.new")
                .accessibilityLabel("新建对话")

                searchBar
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    searchControls
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                } else if !store.conversationFolders.isEmpty && !selectMode {
                    folderFilterBar
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
            }

            Rectangle()
                .fill(Color.cc.border)
                .frame(height: 1)
                .padding(.top, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !trimmedQuery.isEmpty {
                        searchResultsContent
                    } else {
                        normalListContent
                    }

                    if trimmedQuery.isEmpty, store.supportsServerSessions {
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
        .background(Color.cc.sidebarBg.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.cc.border).frame(width: 1)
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
                await store.searchServerSessions(query: newValue)
            }
        }
        .task {
            await store.refreshServerSessions()
        }
    }

    // MARK: - Header & Batch Mode (R-06)

    private var headerBar: some View {
        Group {
            if selectMode {
                HStack(spacing: 8) {
                    Text("已选 \(selectedIDs.count) 项")
                        .ccText(font: .cc.baseBold, color: .cc.foreground)
                    Spacer(minLength: 6)
                    Button("完成") {
                        withAnimation(CCMotion.reveal) {
                            selectMode = false
                            selectedIDs.removeAll()
                        }
                    }
                    .font(.cc.baseBold)
                    .foregroundStyle(Color.cc.primary)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("drawer.selectMode")
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
            } else {
                VStack(spacing: 8) {
                    Button(action: onOpenSettings) {
                        HStack(spacing: 8) {
                            Text("系统设置")
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.cc.border, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CCNeoPressStyle())
                    .accessibilityIdentifier("settings.button")
                    .accessibilityLabel("系统设置")

                    Button {
                        withAnimation(CCMotion.reveal) {
                            selectMode = true
                            selectedIDs.removeAll()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("管理对话")
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                            Spacer(minLength: 0)
                            if !store.activeConversations.isEmpty {
                                Text("\(store.activeConversations.count)")
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.cc.border, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CCNeoPressStyle())
                    .disabled(store.activeConversations.isEmpty && store.serverSessions.isEmpty)
                    .opacity(store.activeConversations.isEmpty && store.serverSessions.isEmpty ? 0.5 : 1)
                    .accessibilityIdentifier("drawer.selectMode")
                    .accessibilityLabel("管理对话")
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
            }
        }
    }

    private var folderFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    selectedFolder = nil
                } label: {
                    Text("全部")
                        .font(.cc.sm)
                        .foregroundStyle(selectedFolder == nil ? Color.cc.primaryForeground : Color.cc.mutedForeground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selectedFolder == nil ? Color.cc.primary : Color.cc.muted))
                }
                .buttonStyle(.plain)

                ForEach(store.conversationFolders, id: \.self) { folder in
                    Button {
                        selectedFolder = (selectedFolder == folder) ? nil : folder
                    } label: {
                        Text(folder)
                            .font(.cc.sm)
                            .foregroundStyle(selectedFolder == folder ? Color.cc.primaryForeground : Color.cc.mutedForeground)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selectedFolder == folder ? Color.cc.primary : Color.cc.muted))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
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
            .font(.cc.smBold)
            .foregroundStyle(Color.cc.primary)

            Spacer(minLength: 4)

            Button {
                let localIDs = Set(selectedIDs.filter { !$0.hasPrefix("srv:") })
                let serverIDs = selectedIDs.filter { $0.hasPrefix("srv:") }.map { String($0.dropFirst(4)) }
                if !localIDs.isEmpty { store.batchArchive(localIDs) }
                if !serverIDs.isEmpty {
                    Task {
                        for sid in serverIDs {
                            await store.toggleArchiveServerSession(sessionID: sid, archived: true)
                        }
                    }
                }
                selectedIDs.removeAll()
                selectMode = false
            } label: {
                HStack(spacing: 4) {
                    PikaIcon(PikaIcon.Name.folder, size: 14, color: selectedIDs.isEmpty ? .cc.mutedForeground : .cc.foreground)
                    Text("归档")
                        .ccText(font: .cc.smBold, color: selectedIDs.isEmpty ? .cc.mutedForeground : .cc.foreground)
                }
            }
            .disabled(selectedIDs.isEmpty)

            Button {
                let ids = selectedIDs
                let localIDs = Set(ids.filter { !$0.hasPrefix("srv:") })
                let serverIDs = ids.filter { $0.hasPrefix("srv:") }.map { String($0.dropFirst(4)) }
                AppHelper.shared.showBottomAlert(
                    title: "删除选中的 \(ids.count) 个对话？",
                    message: serverIDs.isEmpty ? "删除后可在 5 秒内撤销。" : "含 \(serverIDs.count) 个服务器会话，将从服务器一并删除。",
                    actions: [
                        CCAlertAction(title: "删除", role: .destructive) {
                            if !localIDs.isEmpty { store.batchDelete(localIDs) }
                            if !serverIDs.isEmpty {
                                Task {
                                    for sid in serverIDs {
                                        await store.deleteServerSession(sessionID: sid)
                                    }
                                }
                            }
                            selectedIDs.removeAll()
                            selectMode = false
                        }
                    ]
                )
            } label: {
                HStack(spacing: 4) {
                    PikaIcon(PikaIcon.Name.trash, size: 14, color: selectedIDs.isEmpty ? .cc.mutedForeground : .cc.destructive)
                    Text("删除")
                        .ccText(font: .cc.smBold, color: selectedIDs.isEmpty ? .cc.mutedForeground : .cc.destructive)
                }
            }
            .disabled(selectedIDs.isEmpty)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.cc.card)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.cc.border).frame(height: 1)
        }
    }

    private func undoToast(_ undo: AppStore.UndoDeleteBanner) -> some View {
        HStack(spacing: 8) {
            Text(undo.message)
                .ccText(font: .cc.sm, color: .cc.foreground)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("撤销") {
                store.undoLastDelete()
            }
            .font(.cc.smBold)
            .foregroundStyle(Color.cc.primary)
            .buttonStyle(.plain)
            .accessibilityIdentifier("drawer.undoDelete")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    // MARK: - Normal list with Pinned Section (R-06)

    @ViewBuilder
    private var normalListContent: some View {
        let pinned = store.pinnedConversations
        let regular = store.unpinnedConversations
        let totalLocal = pinned.count + regular.count

        // F-03: Always-visible unified local section header matching 服务器会话
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("本地对话")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.cc.foreground)
            Text("\(totalLocal)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.cc.mutedForeground)
            Text("仅保存在本机")
                .font(.system(size: 12))
                .foregroundStyle(Color.cc.mutedForeground)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityIdentifier("drawer.section.local")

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
            .ccText(font: .cc.smBold, color: .cc.mutedForeground)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    // MARK: - Search Results Grouped by Server (R-07)

    @ViewBuilder
    private var searchResultsContent: some View {
        let serverHits = store.serverSearchResults
        if searchGroups.isEmpty && serverHits.isEmpty && !store.serverSearchLoading {
            VStack(spacing: 6) {
                PikaIcon(PikaIcon.Name.search, size: 20, color: .cc.mutedForeground)
                Text("没有找到与“\(trimmedQuery)”相关的对话")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 28)
            .accessibilityIdentifier("drawer.search.empty")
        } else {
            if !searchGroups.isEmpty {
                sectionLabel("本地对话")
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
            if store.supportsServerSessions && (store.serverSearchLoading || !serverHits.isEmpty) {
                HStack(spacing: 6) {
                    sectionLabel("服务器会话")
                    if store.serverSearchLoading {
                        ProgressView().controlSize(.mini)
                    }
                    Spacer(minLength: 0)
                }
                ForEach(serverHits) { session in
                    let boundID = boundConversationID(for: session.id)
                    ServerSessionRow(session: session,
                                     bound: boundID != nil,
                                     selected: boundID != nil && boundID == store.selectedID,
                                     snippetOverride: session.matchSnippet)
                        .onTapGesture { onOpenServer(session) }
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
                AppHelper.shared.mada(.medium)
                if let frame = frames[conversation.id] {
                    onLongPress(conversation, frame)
                }
            }
    }

    // MARK: - Search bar & R-07 controls

    private var searchBar: some View {
        HStack(spacing: 6) {
            PikaIcon(PikaIcon.Name.search, size: 14, color: .cc.mutedForeground)
            TextField("搜索对话标题或内容", text: $searchQuery)
                .font(.cc.sm)
                .foregroundStyle(Color.cc.foreground)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("drawer.search")
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    debouncedQuery = ""
                } label: {
                    PikaIcon(PikaIcon.Name.close, size: 13, color: .cc.mutedForeground)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
                .accessibilityIdentifier("drawer.search.clear")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.input)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1)
        )
    }

    private var searchControls: some View {
        HStack(spacing: 6) {
            ForEach(ConversationSearch.Scope.allCases) { scope in
                Button {
                    searchScope = scope
                } label: {
                    Text(scope.label)
                        .font(.cc.sm)
                        .foregroundStyle(searchScope == scope ? Color.cc.primaryForeground : Color.cc.mutedForeground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(searchScope == scope ? Color.cc.primary : Color.cc.muted)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Button {
                includeArchived.toggle()
            } label: {
                Text("含归档")
                    .font(.cc.sm)
                    .foregroundStyle(includeArchived ? Color.cc.primaryForeground : Color.cc.mutedForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(includeArchived ? Color.cc.primary : Color.cc.muted)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("drawer.search.includeArchived")
        }
    }

    // MARK: - Server sessions

    @ViewBuilder
    private var serverSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("服务器会话")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.cc.foreground)
                if !store.serverSessions.isEmpty {
                    Text("\(store.serverSessions.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.cc.mutedForeground)
                }
                Text(store.isShowingOfflineServerCache ? "离线缓存" : "与 Telegram / CLI 共用")
                    .font(.system(size: 12))
                    .foregroundStyle(store.isShowingOfflineServerCache ? Theme.warning : Color.cc.mutedForeground)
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
                        PikaIcon(PikaIcon.Name.refresh, size: 14, color: .cc.primary)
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
                    .ccText(font: .cc.sm, color: .cc.destructive)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .lineLimit(3)
            } else if store.serverSessions.isEmpty {
                Text(store.serverSessionsLoading ? "正在读取…" : "服务器上还没有会话")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 8)
            } else {
                ForEach(store.serverSessions) { session in
                    let boundID = boundConversationID(for: session.id)
                    let srvKey = "srv:\(session.id)"
                    let srvChecked = selectedIDs.contains(srvKey)
                    HStack(spacing: 6) {
                        if selectMode {
                            Image(systemName: srvChecked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(srvChecked ? Color.cc.primary : Color.cc.mutedForeground)
                                .padding(.leading, 6)
                        }
                        ServerSessionRow(session: session,
                                         bound: boundID != nil,
                                         selected: !selectMode && boundID != nil && boundID == store.selectedID)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selectMode {
                            if srvChecked { selectedIDs.remove(srvKey) } else { selectedIDs.insert(srvKey) }
                        } else {
                            onOpenServer(session)
                        }
                    }
                        .contextMenu {
                            Button {
                                ChunUIBridge.presentTextPrompt(
                                    title: "重命名会话",
                                    placeholder: "会话标题",
                                    initialText: session.title ?? session.displayTitle,
                                    confirmTitle: "保存"
                                ) { title in
                                    Task { await store.renameServerSession(sessionID: session.id, title: title) }
                                }
                            } label: {
                                Label("重命名", pika: PikaIcon.Name.edit)
                            }
                            Button {
                                Task { await store.togglePinServerSession(sessionID: session.id) }
                            } label: {
                                Label(session.pinned == true ? "取消置顶" : "置顶",
                                      systemImage: session.pinned == true ? "pin.slash" : "pin")
                            }
                            Button {
                                Task { await store.toggleArchiveServerSession(sessionID: session.id, archived: true) }
                            } label: {
                                Label("归档", systemImage: "archivebox")
                            }
                            Button {
                                onForkServer(session)
                            } label: {
                                Label("创建分支", systemImage: "arrow.triangle.branch")
                            }
                            Button(role: .destructive) {
                                AppHelper.shared.showBottomAlert(
                                    title: "删除服务器会话？",
                                    message: "会话会从服务器彻底删除，Telegram、CLI 和桌面端都将看不到它。",
                                    actions: [
                                        CCAlertAction(title: "删除", role: .destructive) {
                                            Task { await store.deleteServerSession(sessionID: session.id) }
                                        }
                                    ]
                                )
                            } label: {
                                Label("删除", pika: PikaIcon.Name.trash)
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
    var snippetOverride: String? = nil

    var body: some View {
        HStack(spacing: 9) {
            PikaIcon(PikaIcon.Name.save, size: 15, color: bound ? .cc.primary : .cc.mutedForeground)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if session.pinned == true {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.cc.primary)
                    }
                    Text(session.displayTitle)
                        .font(selected ? .cc.baseBold : .cc.base)
                        .foregroundStyle(selected ? Color.cc.foreground : Color.cc.mutedForeground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if session.modelLocked == true {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.cc.mutedForeground)
                    }
                }
                Text(snippetOverride ?? subtitle)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if bound {
                Text("已打开")
                    .ccText(font: .cc.smBold, color: .cc.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.cc.primary.opacity(0.14)))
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
                    .foregroundStyle(checked ? Color.cc.primary : Color.cc.mutedForeground)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if conversation.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.cc.primary)
                    }
                    Text(Self.highlighted(conversation.title,
                                          query: highlightQuery,
                                          fontSize: 15,
                                          baseWeight: selected ? .semibold : .regular,
                                          baseColor: selected ? Color.cc.foreground : Color.cc.mutedForeground))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if showArchivedBadge {
                        Text("已归档")
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.cc.muted))
                    }
                }
                if let snippet, !snippet.isEmpty {
                    Text(Self.highlighted(snippet,
                                          query: highlightQuery,
                                          fontSize: 12.5,
                                          baseWeight: .regular,
                                          baseColor: Color.cc.mutedForeground.opacity(0.85)))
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
                    .fill(Color.cc.primary)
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
                result[lower..<upper].foregroundColor = Color.cc.primary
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
    var isMuted: Bool = false
    var onToggleMute: (() -> Void)? = nil
    let onRename: () -> Void
    let onDelete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let onTogglePin {
                sfRow(title: isPinned ? "取消置顶" : "置顶",
                      icon: isPinned ? "pin.slash" : "pin",
                      color: Color.cc.primary,
                      action: onTogglePin)
                divider
            }
            if let onToggleMute {
                sfRow(title: isMuted ? "取消静音" : "通知静音",
                      icon: isMuted ? "bell" : "bell.slash",
                      color: Color.cc.foreground,
                      action: onToggleMute)
                divider
            }

            pikaRow(title: "重命名",
                    icon: PikaIcon.Name.edit,
                    color: Color.cc.foreground,
                    action: onRename)

            divider

            pikaRow(title: "归档",
                    icon: PikaIcon.Name.folder,
                    color: Color.cc.mutedForeground,
                    action: onArchive)

            divider

            pikaRow(title: "删除",
                    icon: PikaIcon.Name.trash,
                    color: Color.cc.destructive,
                    action: onDelete)
        }
        .frame(width: 156)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cc.card))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.cc.border, lineWidth: 1)
        )
        .shadow(color: Color.cc.shadow.opacity(0.24), radius: 18, y: 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.cc.border)
            .frame(height: 1)
            .padding(.leading, 12)
    }

    private func pikaRow(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                PikaIcon(icon, size: 15, color: color)
                Text(title)
                    .ccText(font: .cc.base, color: color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(CCListRowPressStyle())
        .accessibilityIdentifier("menu.\(title)")
    }

    private func sfRow(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 15)
                Text(title)
                    .ccText(font: .cc.base, color: color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(CCListRowPressStyle())
        .accessibilityIdentifier("menu.\(title)")
    }
}
