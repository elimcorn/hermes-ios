import SwiftUI
import UIKit

struct CellFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The conversation list, shown as a drawer from the leading edge. The chat area
/// owns the full width while this is closed.
struct ConversationDrawer: View {
    @EnvironmentObject private var store: AppStore
    let width: CGFloat
    let frames: [String: CGRect]
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onLongPress: (Conversation, CGRect) -> Void
    let onOpenServer: (ServerSession) -> Void
    let onForkServer: (ServerSession) -> Void

    @State private var searchQuery = ""
    @State private var renameTarget: ServerSession?
    @State private var renameText = ""
    @State private var deleteTarget: ServerSession?

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchHits: [ConversationSearchHit] {
        ConversationSearch.filter(store.conversations, query: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("对话")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 6)
                if let backend = store.activeBackend {
                    Text(backend.name.isEmpty ? "未命名服务器" : backend.name)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .accessibilityIdentifier("drawer.server")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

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

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
                .padding(.top, 10)

            ScrollView {
                LazyVStack(spacing: 2) {
                    if searchHits.isEmpty && !trimmedQuery.isEmpty {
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
                        ForEach(searchHits) { hit in
                            let conversation = hit.conversation
                            DrawerRow(conversation: conversation,
                                      selected: store.selectedID == conversation.id,
                                      highlightQuery: trimmedQuery,
                                      snippet: hit.snippet)
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: CellFramePreferenceKey.self,
                                            value: [conversation.id: proxy.frame(in: .named("root"))]
                                        )
                                    }
                                )
                                .onTapGesture { onSelect(conversation.id) }
                                .onLongPressGesture(minimumDuration: 0.35) {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    if let frame = frames[conversation.id] {
                                        onLongPress(conversation, frame)
                                    }
                                }
                        }
                    }

                    if trimmedQuery.isEmpty, store.supportsServerSessions {
                        serverSection
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebarBG.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.hairline).frame(width: 1)
        }
        .task {
            await store.refreshServerSessions()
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

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.highlighted(conversation.title,
                                      query: highlightQuery,
                                      fontSize: 14,
                                      baseWeight: selected ? .semibold : .regular,
                                      baseColor: selected ? Theme.textPrimary : Theme.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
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

/// Actions for a local conversation: rename, archive (grey) and delete (red).
struct ConversationMenuCard: View {
    let onRename: () -> Void
    let onDelete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(spacing: 0) {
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
