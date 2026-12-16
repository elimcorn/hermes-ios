import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import ChunUI

/// Reports how far the bottom sentinel sits below the viewport. Positive values
/// mean the user has scrolled up, so streaming must not yank the list back down.
private struct BottomDistanceKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}

/// Distance is written on every scroll tick; keeping it in a plain box avoids a
/// re-render per pixel while still letting gestures read the latest value.
private final class DistanceBox {
    var value: CGFloat = 0
}

struct ChatView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Binding var drawerOpen: Bool
    @Binding var showSettings: Bool
    /// Height of the whole screen's safe area, used to size the model picker
    /// instead of a hard-coded 300pt that squeezes small phones.
    let viewportHeight: CGFloat
    /// Width of the chat viewport; the model picker is ~58% of it, anchored right.
    var viewportWidth: CGFloat = 390
    /// Hidden on iPad where the conversation list is pinned beside the chat.
    var showsDrawerButton = true

    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var showModelPicker = ProcessInfo.processInfo.arguments.contains("-uiDemoPicker")
    @State private var modelQuery = ""
    @State private var pending: [ChatAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var failedPhotoNames: [String] = []
    @State private var showPhotoPicker = false
    /// C-08 (R-17): number of newest messages currently rendered when conversation exceeds 200 messages.
    @State private var visibleMessageCount = ChatPagination.pageSize
    @State private var showFilePicker = false
    /// C-09: Camera, video, and audio pickers.
    @State private var showCameraPicker = false
    @State private var showVideoPicker = false
    @State private var showAudioPicker = false
    @StateObject private var voice = VoiceInputController()
    @StateObject private var speech = SpeechSpeaker.shared
    @State private var modelPillMidX: CGFloat = 0
    /// True while the list should follow new content. Only the user changes it:
    /// a growing message must not be mistaken for "scrolled up".
    @State private var isNearBottom = true
    @State private var distanceBox = DistanceBox()
    /// C-01: In-chat message search state.
    @State private var showInChatSearch = false
    @State private var inChatSearchQuery = ""
    @State private var inChatMatchIndex = 0
    @FocusState private var inChatSearchFocused: Bool

    private let bottomAnchor = "chat.bottom"
    private let typingAnchor = "chat.typing"
    private let scrollSpace = "chat.scroll"

    private var conversation: Conversation? { store.currentConversation }

    private var activeModel: ModelEntry? {
        if let conversation { return store.model(for: conversation) }
        return store.effectiveDefaultModel
    }

    private var isStreaming: Bool {
        guard let conversation else { return false }
        return store.isStreaming(conversation.id)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty
    }

    private var attachmentsAllowed: Bool {
        conversation?.serverSessionID == nil || store.gatewayCapabilities.runsMultimodal
    }

    private var inChatMatches: [ChatMessage] {
        let q = inChatSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let conversation else { return [] }
        return conversation.messages.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    private var currentInChatMatchID: String? {
        let matches = inChatMatches
        guard !matches.isEmpty else { return nil }
        let idx = min(max(inChatMatchIndex, 0), matches.count - 1)
        return matches[idx].id
    }

    private var filteredSlashTemplates: [PromptTemplate] {
        let templates = store.sortedPromptTemplates
        guard !templates.isEmpty else { return [] }
        guard draft.hasPrefix("/") else { return [] }
        let query = String(draft.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return Array(templates.prefix(8)) }
        return templates.filter {
            $0.title.lowercased().contains(query) || $0.content.lowercased().contains(query)
        }
    }

    /// Picker rows keep the user's order so the "顺延" priority stays visible.
    private var filteredModels: [ModelEntry] {
        let query = modelQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.models }
        return store.models.filter {
            $0.provider.localizedCaseInsensitiveContains(query)
                || $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.model.localizedCaseInsensitiveContains(query)
        }
    }

    private var pillTitle: String {
        guard let name = activeModel?.displayName, !name.isEmpty else { return "模型" }
        return name.count > 10 ? String(name.prefix(10)) + "…" : name
    }

    /// The header shows the context usage only — no provider, no bot name.
    private var usageLine: String {
        let used = conversation?.usedTokens ?? 0
        return ContextLimits.usageText(used: used, limit: ContextLimits.limit(for: activeModel))
    }

    private var contextUsageFraction: Double {
        let limit = max(ContextLimits.limit(for: activeModel), 1)
        return Double(conversation?.usedTokens ?? 0) / Double(limit)
    }

    private var pickerMaxHeight: CGFloat {
        min(240, max(110, viewportHeight * 0.30))
    }

    /// The picker hugs the right edge and takes roughly 58% of the screen width.
    private var pickerWidth: CGFloat {
        max(190, min(300, viewportWidth * 0.58))
    }

    private let pickerRowHeight: CGFloat = 40

    /// Fit the card to the rows it actually has: a greedy ScrollView with only a
    /// max height used to stretch a 2-model list into a ~300 pt empty box.
    private var pickerContentHeight: CGFloat {
        let rows = filteredModels.isEmpty ? 40 : CGFloat(filteredModels.count) * pickerRowHeight + 4
        return min(rows, pickerMaxHeight)
    }

    /// Full height of the floating picker, used to lift it above the input bar
    /// without taking any layout space away from the transcript.
    private var activeReasoningEfforts: [String] {
        activeModel?.availableReasoningEfforts ?? []
    }

    private var pickerTotalHeight: CGFloat {
        let search: CGFloat = store.models.count > 8 ? 36 : 0
        let effortBar: CGFloat = activeReasoningEfforts.isEmpty ? 0 : 38
        return 28 + search + 1 + pickerContentHeight + effortBar
    }

    /// N-07 (B-09): Centers the floating picker above the model pill and clamps within safe horizontal margins.
    static func clampedPickerX(pillMidX: CGFloat, pickerWidth: CGFloat, containerWidth: CGFloat, margin: CGFloat = 10) -> CGFloat {
        let ideal = pillMidX - pickerWidth / 2
        let maxX = max(margin, containerWidth - pickerWidth - margin)
        return min(max(ideal, margin), maxX)
    }

    private var scrollTick: String {
        guard let conversation else { return "" }
        let lastID = conversation.messages.last?.id ?? ""
        let persisted = conversation.messages.last?.text.count ?? 0
        let buffered = store.streamingText[lastID]?.count ?? 0
        return "\(conversation.id)-\(conversation.messages.count)-\(persisted + buffered)"
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if showInChatSearch {
                inChatSearchBar
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            messageList
        }
        .background(Theme.chatBG)
        .overlay(alignment: .top) { errorBanner }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoItems) { _, items in loadPhotos(items) }
        .onChange(of: conversation?.id) { _, _ in
            closeModelPicker()
            pending = []
            failedPhotoNames = []
            visibleMessageCount = ChatPagination.pageSize
            showInChatSearch = false
            inChatSearchQuery = ""
            inChatMatchIndex = 0
            voice.stopPreservingDraft()
            SpeechSpeaker.shared.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                voice.stopPreservingDraft()
                SpeechSpeaker.shared.stop()
            }
        }
        .onChange(of: voice.errorMessage) { _, message in
            if let message, !message.isEmpty {
                store.notice = message
                voice.errorMessage = nil
            }
        }
        .onChange(of: voice.showPermissionAlert) { _, show in
            guard show else { return }
            let message = voice.permissionAlertMessage
            voice.showPermissionAlert = false
            AppHelper.shared.showBottomAlert(
                title: "需要语音与麦克风权限",
                message: message,
                actions: [
                    CCAlertAction(title: "去设置", role: .default) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    },
                    CCAlertAction(title: "取消", role: .secondary)
                ]
            )
        }
        .fileImporter(isPresented: $showFilePicker,
                      allowedContentTypes: [.data, .text, .image],
                      allowsMultipleSelection: true) { result in
            loadFiles(result)
        }
        .fileImporter(isPresented: $showVideoPicker,
                      allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie],
                      allowsMultipleSelection: false) { result in
            loadMediaFile(result, kind: .video)
        }
        .fileImporter(isPresented: $showAudioPicker,
                      allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav],
                      allowsMultipleSelection: false) { result in
            loadMediaFile(result, kind: .audio)
        }
        .fullScreenCover(isPresented: $showCameraPicker) {
            CameraPickerView { image in
                if let jpeg = image.jpegData(compressionQuality: 0.82) {
                    if jpeg.count > AttachmentPrep.maxBinaryReadBytes {
                        store.notice = "拍摄照片超过 5MB，请重试"
                    } else {
                        pending.append(ChatAttachment(name: "camera-\(Int(Date().timeIntervalSince1970)).jpg", kind: .image, data: jpeg))
                    }
                }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            if let saved = store.draft(for: store.selectedID) {
                draft = saved.text
            }
        }
        .onChange(of: store.selectedID) { oldID, newID in
            if let oldID {
                store.setDraft(text: draft, for: oldID)
            }
            draft = store.draft(for: newID)?.text ?? ""
        }
        .onChange(of: draft) { _, newText in
            store.setDraft(text: newText, for: store.selectedID)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                store.setDraft(text: draft, for: store.selectedID)
            }
        }
    }

    // MARK: - ChunUI Imperative Sheets

    private func presentSteerSheet() {
        let convID = conversation?.id ?? ""
        AppHelper.shared.presentSheet(.compact(276)) {
            SteerInstructionSheet(conversationID: convID)
                .environmentObject(store)
        }
    }

    private func presentEditMessageSheet(_ target: ChatMessage) {
        let convID = conversation?.id
        AppHelper.shared.presentSheet(.compact(316)) {
            EditMessageSheet(initialText: target.text) { updated in
                if let convID {
                    isNearBottom = true
                    store.editAndResend(conversationID: convID,
                                        messageID: target.id,
                                        newText: updated)
                }
            }
        }
    }

    private func presentContextBreakdownSheet() {
        let info = ContextLimits.breakdown(
            conversation: conversation,
            draftText: draft,
            draftAttachments: pending,
            model: activeModel
        )
        let modelName = activeModel?.displayName ?? "当前模型"
        AppHelper.shared.presentSheet(.half) {
            ContextBreakdownSheet(modelName: modelName, info: info)
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if let message = store.notice {
            banner(message, isError: false)
        } else if let message = store.lastError {
            banner(message, isError: true)
        }
    }

    private func banner(_ message: String, isError: Bool) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(Theme.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke((isError ? Theme.danger : Theme.accent).opacity(0.45), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            .onTapGesture {
                if isError { store.lastError = nil } else { store.notice = nil }
            }
            .task(id: message) {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if isError {
                    if store.lastError == message { store.lastError = nil }
                } else if store.notice == message {
                    store.notice = nil
                }
            }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            VStack(spacing: 2) {
                AvatarView(size: 32, isStreaming: isStreaming)
                HStack(spacing: 5) {
                    Text(conversation?.title ?? "新对话")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("chat.title")
                    if store.isShowingOfflineServerCache && conversation?.serverSessionID != nil {
                        Text("离线缓存")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.warning)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.warning.opacity(0.16)))
                            .lineLimit(1)
                    }
                }
                Button {
                    presentContextBreakdownSheet()
                } label: {
                    HStack(spacing: 3) {
                        Text(usageLine)
                            .font(.system(size: 10))
                            .foregroundStyle(contextUsageFraction > 0.8 ? Theme.warning : Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Image(systemName: "info.circle")
                            .font(.system(size: 9))
                            .foregroundStyle(contextUsageFraction > 0.8 ? Theme.warning : Theme.textSecondary.opacity(0.75))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.context.breakdown")
                if contextUsageFraction > 0.8 {
                    Button("新建对话") { store.startNewConversation() }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("chat.context.newConversation")
                }
            }
            .frame(maxWidth: 224)
            .padding(.top, 2)

            HStack(spacing: 0) {
                if showsDrawerButton {
                    Button {
                        Keyboard.dismiss()
                        withAnimation(CCMotion.reveal) { drawerOpen = true }
                    } label: {
                        HamburgerButton()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("drawer.button")
                    .accessibilityLabel("对话列表")
                }

                Spacer(minLength: 8)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showInChatSearch.toggle()
                        if !showInChatSearch {
                            inChatSearchQuery = ""
                            inChatMatchIndex = 0
                            inChatSearchFocused = false
                        } else {
                            inChatSearchFocused = true
                        }
                    }
                } label: {
                    Image(systemName: showInChatSearch ? "xmark.circle.fill" : "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(showInChatSearch ? Theme.accent : Theme.textSecondary)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.search.toggle")
                .accessibilityLabel(showInChatSearch ? "关闭会话内搜索" : "搜索本会话消息")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 84)
        .background(
            LinearGradient(colors: [Theme.barBG, Theme.barBG.opacity(0.96)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - C-01 In-Chat Search Bar

    private var inChatSearchBar: some View {
        let matches = inChatMatches
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
            TextField("搜索本会话消息…", text: $inChatSearchQuery)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .focused($inChatSearchFocused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("chat.search.input")
                .onChange(of: inChatSearchQuery) { _, _ in
                    inChatMatchIndex = max(0, inChatMatches.count - 1)
                }
            if !inChatSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(matches.isEmpty ? "0 / 0" : "第 \(min(inChatMatchIndex + 1, matches.count)) / \(matches.count) 条")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("chat.search.count")
                Button {
                    guard !matches.isEmpty else { return }
                    inChatMatchIndex = (inChatMatchIndex - 1 + matches.count) % matches.count
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(matches.isEmpty)
                .accessibilityLabel("上一条匹配")
                .accessibilityIdentifier("chat.search.prev")

                Button {
                    guard !matches.isEmpty else { return }
                    inChatMatchIndex = (inChatMatchIndex + 1) % matches.count
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(matches.isEmpty)
                .accessibilityLabel("下一条匹配")
                .accessibilityIdentifier("chat.search.next")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.cc.panel)
    }

    // MARK: - Messages

    private var messageList: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let conversation {
                            let window = ChatPagination.windowRange(
                                totalCount: conversation.messages.count,
                                visibleCount: visibleMessageCount
                            )
                            if window.lowerBound > 0 {
                                Button {
                                    let anchorID = conversation.messages[window.lowerBound].id
                                    visibleMessageCount += ChatPagination.pageSize
                                    DispatchQueue.main.async {
                                        proxy.scrollTo(anchorID, anchor: .top)
                                    }
                                } label: {
                                    Text("加载更早消息（还有 \(window.lowerBound) 条）")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.accent)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.cc.card))
                                        .overlay(Capsule().stroke(Color.cc.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .padding(.bottom, 4)
                                .accessibilityIdentifier("chat.loadEarlier")
                            }
                            ForEach(Array(window), id: \.self) { index in
                                let message = conversation.messages[index]
                                if showsDate(conversation, index: index) {
                                    DatePill(date: message.date)
                                }
                                let liveText = store.streamingText[message.id].map { message.text + $0 }
                                MessageBubble(
                                    message: message,
                                    displayText: liveText,
                                    isStreaming: store.isStreaming(conversation.id)
                                        && message.id == conversation.messages.last?.id,
                                    isLastOfRun: isLastOfRun(conversation, index: index),
                                    selectedDisplayName: activeModel?.displayName,
                                    onRetry: message.failed
                                        ? { store.retry(conversation.id) }
                                        : nil,
                                    onRetryWithModel: message.failed
                                        ? { store.retryWithAvailableModel(conversation.id) }
                                        : nil,
                                    onApproval: message.approval != nil
                                        ? { choice in
                                            store.respondApproval(conversationID: conversation.id,
                                                                  messageID: message.id,
                                                                  choice: choice)
                                        }
                                        : nil,
                                    approvalBusy: store.approvalSubmitting.contains(message.id),
                                    onQuote: { quote in draft = quote; inputFocused = true },
                                    onCopy: { store.notice = "已复制到剪贴板" },
                                    onRegenerate: message.role == .assistant
                                        ? {
                                            isNearBottom = true
                                            store.regenerate(conversationID: conversation.id, messageID: message.id)
                                        }
                                        : nil,
                                    onEdit: message.role == .user
                                        ? {
                                            presentEditMessageSheet(message)
                                        }
                                        : nil,
                                    onShareMessage: {
                                        let formatted = ConversationExport.markdown(for: message, textOverride: liveText)
                                        ChunUIBridge.presentShareSheet(items: [formatted])
                                    },
                                    onExportConversation: {
                                        let formatted = ConversationExport.markdown(for: conversation, includeImages: false)
                                        let fname = ConversationExport.filename(for: conversation, ext: "md")
                                        if let data = formatted.data(using: .utf8),
                                           let fileURL = ConversationExport.writeTempFile(data: data, filename: fname) {
                                            ChunUIBridge.presentShareSheet(items: [fileURL])
                                        } else {
                                            ChunUIBridge.presentShareSheet(items: [formatted])
                                        }
                                    },
                                    onExportJSON: {
                                        let fname = ConversationExport.filename(for: conversation, ext: "json")
                                        if let data = ConversationExport.json(for: conversation, includeImages: false),
                                           let fileURL = ConversationExport.writeTempFile(data: data, filename: fname) {
                                            ChunUIBridge.presentShareSheet(items: [fileURL])
                                        } else {
                                            store.notice = "导出 JSON 失败"
                                        }
                                    },
                                    onExportPDF: {
                                        let fname = ConversationExport.filename(for: conversation, ext: "pdf")
                                        let pdfData = ConversationExport.pdf(for: conversation, includeTools: true)
                                        if let fileURL = ConversationExport.writeTempFile(data: pdfData, filename: fname) {
                                            ChunUIBridge.presentShareSheet(items: [fileURL])
                                        } else {
                                            store.notice = "导出 PDF 失败"
                                        }
                                    },
                                    onDelete: {
                                        store.deleteMessage(conversationID: conversation.id, messageID: message.id)
                                    },
                                    onFork: {
                                        Task { await store.forkConversation(conversationID: conversation.id, upToMessageID: message.id) }
                                    },
                                    isFavorited: store.isFavorited(conversationID: conversation.id, messageID: message.id),
                                    onToggleFavorite: {
                                        store.toggleFavorite(conversationID: conversation.id, messageID: message.id)
                                    },
                                    fontScale: store.chatFontScale,
                                    baseURL: store.serverURL,
                                    authToken: store.activeAuthToken,
                                    highlighted: store.highlightedMessageID == message.id || currentInChatMatchID == message.id
                                )
                                .id(message.id)
                            }
                            if store.isStreaming(conversation.id),
                               let last = conversation.messages.last,
                               store.displayText(for: last).isEmpty {
                                TypingBubble().id(typingAnchor)
                            }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(bottomAnchor)
                            .background(
                                GeometryReader { sentinel in
                                    Color.clear.preference(
                                        key: BottomDistanceKey.self,
                                        value: sentinel.frame(in: .named(scrollSpace)).maxY - outer.size.height
                                    )
                                }
                            )
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                }
                .coordinateSpace(name: scrollSpace)
                .scrollDismissesKeyboard(.immediately)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        inputFocused = false
                        closeModelPicker()
                    }
                )
                .onTapGesture { inputFocused = false }
                .onPreferenceChange(BottomDistanceKey.self) { distance in
                    distanceBox.value = distance
                    // Coming back down re-enables following; leaving the bottom is
                    // decided by the drag gesture, not by content growth.
                    if distance < 30, !isNearBottom { isNearBottom = true }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12).onEnded { _ in
                        if distanceBox.value > 60 { isNearBottom = false }
                    }
                )
                .onChange(of: scrollTick) { _, _ in
                    // Only follow the stream when the user is already at the bottom.
                    guard isNearBottom else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(bottomAnchor, anchor: .bottom)
                    }
                }
                .onChange(of: currentInChatMatchID) { _, targetID in
                    guard let targetID, let conversation,
                          let targetIdx = conversation.messages.firstIndex(where: { $0.id == targetID }) else { return }
                    visibleMessageCount = ChatPagination.expandedVisibleCount(
                        totalCount: conversation.messages.count,
                        currentVisible: visibleMessageCount,
                        targetIndex: targetIdx
                    )
                    isNearBottom = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
                .onChange(of: store.scrollToMessageNonce) { _, _ in
                    guard let targetID = store.highlightedMessageID else { return }
                    if let conversation,
                       let targetIdx = conversation.messages.firstIndex(where: { $0.id == targetID }) {
                        visibleMessageCount = ChatPagination.expandedVisibleCount(
                            totalCount: conversation.messages.count,
                            currentVisible: visibleMessageCount,
                            targetIndex: targetIdx
                        )
                    }
                    isNearBottom = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(targetID, anchor: .center)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    // The keyboard shrinks the viewport: keep the newest message
                    // visible above the input bar, unless the user is reading history.
                    guard isNearBottom else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(bottomAnchor, anchor: .bottom)
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                        guard isNearBottom else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(bottomAnchor, anchor: .bottom)
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !isNearBottom && !showModelPicker {
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(bottomAnchor, anchor: .bottom)
                            }
                            isNearBottom = true
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Theme.card))
                                .overlay(Circle().stroke(Theme.stroke.opacity(0.10), lineWidth: 1))
                                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)
                        .padding(.bottom, 10)
                        .accessibilityLabel("回到底部")
                    }
                }
                .overlay {
                    if conversation == nil { emptyState }
                }
            }
        }
    }

    private func showsDate(_ conversation: Conversation, index: Int) -> Bool {
        guard index > 0 else { return true }
        return !Calendar.current.isDate(conversation.messages[index].date,
                                        inSameDayAs: conversation.messages[index - 1].date)
    }

    private func isLastOfRun(_ conversation: Conversation, index: Int) -> Bool {
        let message = conversation.messages[index]
        guard index + 1 < conversation.messages.count else { return true }
        let next = conversation.messages[index + 1]
        guard next.role == message.role else { return true }
        return next.date.timeIntervalSince(message.date) > 180
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text("还没有对话")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Button {
                store.startNewConversation()
            } label: {
                Text("新建对话")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    // MARK: - Input bar

    private var inputBar: some View {
        VStack(spacing: 8) {
            let queued = store.queuedMessages(for: conversation?.id)
            if !queued.isEmpty {
                offlineQueueStrip(queued)
            }

            if !pending.isEmpty || !failedPhotoNames.isEmpty { pendingStrip }

            if !filteredSlashTemplates.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(filteredSlashTemplates) { tpl in
                            Button {
                                draft = tpl.content
                                inputFocused = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "text.badge.star")
                                        .font(.system(size: 11))
                                    Text("/\(tpl.title)")
                                        .font(.system(size: 12, weight: .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Theme.accent.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .accessibilityIdentifier("chat.templates.slash")
            } else if draft.isEmpty && !store.sortedPromptTemplates.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.sortedPromptTemplates.prefix(5)) { tpl in
                            Button {
                                draft = tpl.content
                                inputFocused = true
                            } label: {
                                Text(tpl.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Color.cc.card))
                                    .overlay(Capsule().stroke(Color.cc.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .accessibilityIdentifier("chat.templates.quick")
            }

            if speech.isActive {
                speechControlStrip
            }

            if voice.isListening || voice.isFinalizing {
                voiceStatusStrip
            }

            if let conversation, isStreaming, store.hasActiveRun(conversation.id) {
                HStack(spacing: 0) {
                    Button {
                        inputFocused = false
                        presentSteerSheet()
                    } label: {
                        Label("插入指令", systemImage: "text.append")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                    }
                    .accessibilityIdentifier("chat.steer")
                    Spacer(minLength: 0)
                }
            }

            VStack(spacing: 6) {
                TextField("给 Hermes 发消息…", text: $draft, axis: .vertical)
                    .accessibilityIdentifier("chat.input")
                    .font(.system(size: max(16, store.chatFontScale.bodySize)))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2...6)
                    .focused($inputFocused)
                    .frame(minHeight: 46, alignment: .topLeading)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
                    .tint(Theme.accent)
                    .simultaneousGesture(
                        TapGesture().onEnded { closeModelPicker() }
                    )


                HStack(spacing: 8) {
                    if attachmentsAllowed {
                        Menu {
                            Button {
                                showPhotoPicker = true
                            } label: {
                                Label("照片", systemImage: "photo")
                            }
                            Button {
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    showCameraPicker = true
                                } else {
                                    store.notice = "当前设备不支持相机"
                                }
                            } label: {
                                Label("拍照", systemImage: "camera")
                            }
                            Button {
                                showVideoPicker = true
                            } label: {
                                Label("视频", systemImage: "video")
                            }
                            Button {
                                showAudioPicker = true
                            } label: {
                                Label("音频", systemImage: "waveform")
                            }
                            Button {
                                showFilePicker = true
                            } label: {
                                Label("文件", systemImage: "folder")
                            }
                            if store.models.count >= 2 {
                                Button {
                                    AppHelper.shared.presentSheet(.sheet) {
                                        CompareView().environmentObject(store)
                                    }
                                } label: {
                                    Label("双模型对比", systemImage: "rectangle.split.2x1")
                                }
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.cc.card))
                                .overlay(Circle().stroke(Color.cc.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("添加图片或文件")
                    } else {
                        // F-04: Never grey out "+" in server sessions; render full normal style and explain on tap.
                        Button {
                            store.notice = "当前网关尚未开启服务器会话多模态附件（runs_multimodal），更新网关后即可发送图片与文件"
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.cc.card))
                                .overlay(Circle().stroke(Color.cc.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("添加图片或文件")
                    }

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        // Keyboard + a tall picker would squeeze the transcript away.
                        inputFocused = false
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showModelPicker.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.accent)
                                .frame(width: 6, height: 6)
                            Text(pillTitle)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if conversation?.serverSessionID != nil && conversation?.lockedModelID != nil {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                            Image(systemName: showModelPicker ? "chevron.down" : "chevron.up")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 36)
                        .frame(maxWidth: 160)
                        .background(Capsule().fill(Color.cc.card))
                        .overlay(Capsule().stroke(Color.cc.border, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    modelPillMidX = geo.frame(in: .named("inputBar")).midX
                                }
                                .onChange(of: geo.frame(in: .named("inputBar")).midX) { _, newVal in
                                    modelPillMidX = newVal
                                }
                        }
                    )
                    .accessibilityIdentifier("model.pill")
                    .accessibilityLabel("当前模型 \(activeModel?.label ?? "未选择")")

                    Spacer(minLength: 4)

                    if inputFocused {
                        Button {
                            inputFocused = false
                        } label: {
                            PikaIcon(PikaIcon.Name.keyboardDown, size: 19, color: .cc.foreground)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.cc.card))
                                .overlay(Circle().stroke(Color.cc.border, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("收起键盘")
                        .accessibilityIdentifier("chat.keyboard.dismiss")
                    }

                    Button {
                        toggleVoiceInput()
                    } label: {
                        Image(systemName: voice.isListening ? "stop.circle.fill" : "mic.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(voice.isListening ? .white : Theme.textPrimary)
                            .frame(width: 40, height: 40)
                            .background(
                                Circle().fill(voice.isListening ? Theme.danger : Color.cc.card)
                            )
                            .overlay(
                                Circle().stroke(voice.isListening ? Color.clear : Color.cc.border, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isStreaming || voice.isFinalizing)
                    .opacity(isStreaming || voice.isFinalizing ? 0.45 : 1)
                    .accessibilityLabel(voice.isListening ? "停止语音输入" : "语音输入")
                    .accessibilityIdentifier("voice.mic")

                    Button(action: sendOrStop) {
                        Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(
                                Circle().fill(canSend || isStreaming ? Theme.accent : Theme.accent.opacity(0.35))
                            )
                            .contentShape(Rectangle())
                    }
                    .disabled((!canSend && !isStreaming) || voice.isFinalizing)
                    .accessibilityLabel(isStreaming ? "停止" : "发送")
                    .accessibilityIdentifier("chat.send")
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.inputBG)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.cc.border, lineWidth: 1)
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.barBG)
        .coordinateSpace(name: "inputBar")
        .overlay(alignment: .topLeading) {
            if showModelPicker {
                let x = Self.clampedPickerX(pillMidX: modelPillMidX,
                                            pickerWidth: pickerWidth,
                                            containerWidth: max(viewportWidth, pickerWidth + 20))
                modelPicker
                    .frame(width: pickerWidth)
                    .offset(x: x, y: -(pickerTotalHeight + 6))
                    .transition(.opacity)
            }
        }
    }

    private var speechControlStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(speech.isPaused ? "朗读已暂停" : "正在朗读")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 4)
            Button {
                speech.speakPrevious()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(speech.canStepPrevious ? Theme.textPrimary : Theme.textSecondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!speech.canStepPrevious)

            Button {
                speech.togglePause()
            } label: {
                Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)

            Button {
                speech.speakNext()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(speech.canStepNext ? Theme.textPrimary : Theme.textSecondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!speech.canStepNext)

            Button("停止") {
                speech.stop()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.danger)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.cc.card))
        .overlay(Capsule().stroke(Color.cc.border, lineWidth: 1))
    }

    private var voiceStatusStrip: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Theme.danger)
                .frame(width: 8, height: 8)
            Text(voice.isFinalizing ? "正在整理语音识别结果…" : "正在聆听…（最长 60 秒）")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 4)
            Button("取消") {
                voice.cancel()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.danger)
            .buttonStyle(.plain)
            .accessibilityIdentifier("voice.cancel")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inputBG))
    }

    private func offlineQueueStrip(_ items: [QueuedMessage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: store.isNetworkReachable ? "arrow.triangle.2.circlepath" : "wifi.slash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(items.contains(where: \.failed) ? Theme.danger : Theme.warning)
                Text("待发送队列（\(items.count) 条）")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 4)
                if store.isNetworkReachable && items.contains(where: { !$0.failed }) {
                    Button("立即发送") {
                        Task { await store.flushOfflineQueue() }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                }
            }
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Circle()
                        .fill(item.failed ? Theme.danger : Theme.warning)
                        .frame(width: 6, height: 6)
                    Text(item.summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(item.failed ? Theme.danger : Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.failed {
                        Button("重试") {
                            store.retryQueuedMessage(item.id)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                    }
                    Button {
                        store.removeQueuedMessage(item.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除待发送消息")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
        .accessibilityIdentifier("chat.offlineQueue")
    }

    private var pendingStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pending) { attachment in
                    if attachment.kind == .image, let rawData = attachment.data, let uiImage = UIImage(data: rawData) {
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.cc.border, lineWidth: 1)
                                )
                            Button {
                                pending.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.white, Color.black.opacity(0.65))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                            .accessibilityLabel("移除图片")
                        }
                        .padding(.top, 4)
                        .padding(.trailing, 4)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: attachment.kind == .image ? "photo" : "doc")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            Text(attachment.name)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if attachment.isTruncated == true {
                                Text("已截断")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Theme.warning)
                            } else if let note = attachment.placeholderNote, !note.isEmpty {
                                Text(note == "空文件" ? "空文件" : "仅文件名")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Button {
                                pending.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.inputBG))
                    }
                }
                ForEach(failedPhotoNames, id: \.self) { failedName in
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                        Text("\(failedName) 加载失败")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                        Button {
                            failedPhotoNames.removeAll { $0 == failedName }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.danger)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.danger.opacity(0.12)))
                }
            }
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Model picker

    private var modelPicker: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("选择模型")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                Button {
                    closeModelPicker()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭模型列表")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 28)

            if store.models.count > 8 {
                searchField
            }

            Rectangle().fill(Theme.glassDivider.opacity(0.12)).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if filteredModels.isEmpty {
                        Text(store.models.isEmpty ? "还没有可用模型" : "没有匹配的模型")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else {
                        ForEach(filteredModels) { entry in
                            modelRow(entry)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: pickerContentHeight)

            if !activeReasoningEfforts.isEmpty, let conv = conversation {
                Rectangle().fill(Theme.glassDivider.opacity(0.12)).frame(height: 1)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        Text("思考")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        ForEach(activeReasoningEfforts, id: \.self) { level in
                            let selected = conv.reasoningEffort == level
                            Button {
                                store.setReasoningEffort(selected ? nil : level, for: conv.id)
                            } label: {
                                Text(level)
                                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .white : Theme.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(selected ? Theme.accent : Theme.glassField.opacity(0.14)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 37)
                }
            }
        }
        // Frosted glass with scheme-aware tints so light and dark both stay readable.
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.glassTint.opacity(0.22))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.glassStroke.opacity(0.25), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .contentShape(Rectangle())
        .accessibilityIdentifier("model.picker")
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            TextField("搜索模型", text: $modelQuery)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !modelQuery.isEmpty {
                Button {
                    modelQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.glassField.opacity(0.12))
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    /// Two lines per model, matching Settings → 模型管理: name (with the
    /// reasoning tag) on top, `提供商 · model` underneath so the provider is
    /// always readable even when the name is long.
    private func modelRow(_ entry: ModelEntry) -> some View {
        Button {
            if let conversation {
                store.setModel(entry, for: conversation.id)
            }
            closeModelPicker()
        } label: {
            HStack(spacing: 6) {
                if store.isUnavailable(entry) {
                    Circle()
                        .fill(Theme.danger)
                        .frame(width: 5, height: 5)
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(entry.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if entry.reasoning == true {
                            Text("思考")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                                .layoutPriority(1)
                        }
                        if entry.fast == true {
                            Text("快速")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(Theme.online)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.online.opacity(0.14)))
                                .layoutPriority(1)
                        }
                        Text(ContextLimits.abbreviated(ContextLimits.limit(for: entry)))
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.glassField.opacity(0.12)))
                            .layoutPriority(1)
                    }
                    Text(entry.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 12)
                    .opacity(entry.id == activeModel?.id ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: pickerRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("model.row.\(entry.id)")
        .accessibilityLabel("\(entry.label)，\(entry.subtitle)")
    }

    // MARK: - Actions

    private func closeModelPicker() {
        showModelPicker = false
        modelQuery = ""
    }

    private func toggleVoiceInput() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if voice.isListening {
            Task { await voice.stopAndFinalize() }
            return
        }
        closeModelPicker()
        voice.start(initialDraft: draft) { updated in
            draft = updated
        }
    }

    private func sendOrStop() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if isStreaming {
            if let conversation { store.stopStreaming(conversation.id) }
            return
        }
        if voice.isListening {
            Task {
                await voice.stopAndFinalize()
                performSend()
            }
            return
        }
        performSend()
    }

    private func performSend() {
        if let sizeError = ImagePrep.validateBatchSize(pending) {
            store.notice = sizeError
            return
        }
        isNearBottom = true
        let sent = store.send(text: draft, attachments: pending)
        guard sent else { return }
        draft = ""
        store.clearDraft(for: store.selectedID)
        pending = []
        failedPhotoNames = []
        closeModelPicker()
        inputFocused = false
        Keyboard.dismiss()
        DispatchQueue.main.async { Keyboard.dismiss() }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let selected = items
        photoItems = []
        let existingImageCount = pending.filter { $0.kind == .image }.count
        Task { @MainActor in
            for (offset, item) in selected.enumerated() {
                let label = "图片 \(existingImageCount + offset + 1).jpg"
                if let data = try? await item.loadTransferable(type: Data.self),
                   let prepared = ImagePrep.prepare(data) {
                    pending.append(ChatAttachment(name: label, kind: .image, data: prepared))
                    warnIfOversized(prepared)
                } else {
                    failedPhotoNames.append(label)
                }
            }
            if let sizeError = ImagePrep.validateBatchSize(pending) {
                store.notice = sizeError
            }
        }
    }

    private func loadMediaFile(_ result: Result<[URL], Error>, kind: ChatAttachment.Kind) {
        guard case let .success(urls) = result, let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            store.notice = "无法读取所选媒体文件"
            return
        }
        let res = AttachmentPrep.classifyMedia(name: url.lastPathComponent, data: data, kind: kind)
        if let warning = res.warning { store.notice = warning }
        if let att = res.attachment { pending.append(att) }
    }

    private func loadFiles(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result else { return }
        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) { () -> ([ChatAttachment], [String]) in
                var attachments: [ChatAttachment] = []
                var warnings: [String] = []
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let name = url.lastPathComponent
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    if size > AttachmentPrep.maxBinaryReadBytes {
                        let result = AttachmentPrep.classifyFile(name: name, data: Data([1]), totalSize: size)
                        attachments.append(result.attachment)
                        if let warning = result.warning { warnings.append(warning) }
                        continue
                    }
                    guard let data = try? Data(contentsOf: url) else { warnings.append("文件读取失败：\(name)"); continue }
                    let isImage = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) ?? false
                    if isImage, let image = ImagePrep.prepare(data) {
                        attachments.append(ChatAttachment(name: name, kind: .image, data: image))
                    } else {
                        let result = AttachmentPrep.classifyFile(name: name, data: data)
                        attachments.append(result.attachment)
                        if let warning = result.warning { warnings.append(warning) }
                    }
                }
                return (attachments, warnings)
            }.value
            pending.append(contentsOf: prepared.0)
            if !prepared.1.isEmpty { store.notice = prepared.1.joined(separator: "；") }
        }
    }

    /// ImagePrep can give up after six passes; say so instead of failing silently.


    private func warnIfOversized(_ data: Data) {
        guard data.count > 1_200_000 else { return }
        let size = String(format: "%.1f", Double(data.count) / 1_048_576)
        store.notice = "图片已压缩到 \(size) MB，仍可能发送失败"
    }
}

/// Two bars in a circle, matching the Muse-style button in the approved design.
/// Three simple equal-length horizontal bars (C-02), ≥44x44pt hit area, no card/border.
private struct HamburgerButton: View {
    var body: some View {
        VStack(spacing: 5) {
            Capsule()
                .fill(Theme.textPrimary)
                .frame(width: 18, height: 2)
            Capsule()
                .fill(Theme.textPrimary)
                .frame(width: 18, height: 2)
            Capsule()
                .fill(Theme.textPrimary)
                .frame(width: 18, height: 2)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

/// C-08 (R-17): Pure pagination window helper for long conversations (> 200 messages).
enum ChatPagination {
    static let threshold = 200
    static let pageSize = 80

    static func windowRange(totalCount: Int, visibleCount: Int) -> Range<Int> {
        guard totalCount > threshold else { return 0..<totalCount }
        let clampedVisible = max(pageSize, visibleCount)
        let start = max(0, totalCount - clampedVisible)
        return start..<totalCount
    }

    static func expandedVisibleCount(totalCount: Int, currentVisible: Int, targetIndex: Int) -> Int {
        guard totalCount > threshold, targetIndex >= 0, targetIndex < totalCount else { return currentVisible }
        let needed = totalCount - targetIndex
        return max(currentVisible, needed)
    }
}

enum ImagePrep {
    static let maxBatchBytes: Int = 5 * 1024 * 1024

    /// C-06: Validates that combined image attachments do not exceed 5 MB, naming oversized items.
    static func validateBatchSize(_ attachments: [ChatAttachment], maxTotalBytes: Int = maxBatchBytes) -> String? {
        let images = attachments.filter { $0.kind == .image }
        guard !images.isEmpty else { return nil }
        let total = images.reduce(0) { $0 + ($1.data?.count ?? 0) }
        guard total > maxTotalBytes else { return nil }
        let totalMB = String(format: "%.1f", Double(total) / 1_048_576.0)
        let largest = images
            .sorted { ($0.data?.count ?? 0) > ($1.data?.count ?? 0) }
            .prefix(2)
            .map { "\($0.name)（\(String(format: "%.1f", Double($0.data?.count ?? 0) / 1_048_576.0))MB）" }
            .joined(separator: "、")
        return "待发图片总大小 \(totalMB) MB 超过 5 MB 上限（较大：\(largest)），请移除部分图片后重试"
    }
    static func prepare(_ data: Data, maxBytes: Int = 1_200_000) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        // The request always labels images as JPEG, so anything else (PNG, HEIC)
        // must be re-encoded; otherwise the gateway receives a mislabelled body.
        if data.count <= maxBytes { return jpegSafe(data, image: image) }

        var scale: CGFloat = 1
        var current = data
        var attempts = 0
        while current.count > maxBytes, attempts < 6 {
            attempts += 1
            scale *= 0.72
            let size = CGSize(width: Swift.max(image.size.width * scale, 64),
                              height: Swift.max(image.size.height * scale, 64))
            let renderer = UIGraphicsImageRenderer(size: size)
            let scaled = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let jpeg = scaled.jpegData(compressionQuality: 0.7) {
                current = jpeg
            }
        }
        return jpegSafe(current, image: UIImage(data: current) ?? image)
    }

    private static func jpegSafe(_ data: Data, image: UIImage) -> Data? {
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return data }
        return image.jpegData(compressionQuality: 0.9)
    }
}


private struct SteerInstructionSheet: View {
    @EnvironmentObject private var store: AppStore
    let conversationID: String

    @State private var steerText = ""
    @State private var steerError: String?
    @State private var steering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("插入指令")
                .ccText(font: .cc.baseBold, color: .cc.foreground)
            Text("模型会在下一步看到这句话，用来纠偏，不会中断当前回合。")
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
            TextField("例如：先别改文件，只检查一下", text: $steerText, axis: .vertical)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .lineLimit(2...5)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1)
                )
                .tint(Color.cc.primary)
                .disabled(steering)
            if let steerError, !steerError.isEmpty {
                Text(steerError)
                    .ccText(font: .cc.sm, color: .cc.destructive)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                CCNeoButton("取消", variant: .outline, size: .medium, fullWidth: true, disabled: steering) {
                    AppHelper.shared.dismissSheet()
                }
                CCNeoButton(
                    steering ? "发送中…" : "发送",
                    variant: .primary,
                    size: .medium,
                    fullWidth: true,
                    disabled: steering || steerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    let text = steerText
                    steering = true
                    steerError = nil
                    let error = await store.steer(conversationID: conversationID, text: text)
                    steering = false
                    if let error {
                        steerError = error
                    } else {
                        AppHelper.shared.dismissSheet()
                    }
                }
            }
        }
        .padding(18)
        .background(Color.cc.background.ignoresSafeArea())
    }
}

private struct EditMessageSheet: View {
    let onSend: @MainActor (String) -> Void
    @State private var editDraft: String

    init(initialText: String, onSend: @escaping @MainActor (String) -> Void) {
        self.onSend = onSend
        self._editDraft = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑并重发")
                .ccText(font: .cc.baseBold, color: .cc.foreground)
            Text("修改后将重新发送这条消息，并清除它之后的回复。")
                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
            TextField("输入新内容", text: $editDraft, axis: .vertical)
                .font(.cc.base)
                .foregroundStyle(Color.cc.foreground)
                .lineLimit(3...8)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.input)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1)
                )
                .tint(Color.cc.primary)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                CCNeoButton("取消", variant: .outline, size: .medium, fullWidth: true) {
                    AppHelper.shared.dismissSheet()
                }
                CCNeoButton(
                    "重新发送",
                    variant: .primary,
                    size: .medium,
                    fullWidth: true,
                    disabled: editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    let updated = editDraft
                    AppHelper.shared.dismissSheet()
                    onSend(updated)
                }
            }
        }
        .padding(18)
        .background(Color.cc.background.ignoresSafeArea())
    }
}

private struct ContextBreakdownSheet: View {
    let modelName: String
    let info: ContextBreakdown

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "上下文占用详情", trailingTitle: "完成", onTrailing: {
                AppHelper.shared.dismissSheet()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(modelName)
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                            Spacer()
                            Text(String(format: "%.1f%%", info.usagePercent))
                                .ccText(font: .cc.baseBold, color: info.usagePercent > 80 ? .cc.warning : .cc.primary)
                        }
                        ProgressView(value: min(1.0, info.usagePercent / 100.0))
                            .tint(info.usagePercent > 80 ? Color.cc.warning : Color.cc.primary)
                        Text("窗口上限：\(ContextLimits.abbreviated(info.limit))")
                            .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

                    if info.hasActualUsage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("最近一轮服务端实际用量")
                                .ccText(font: .cc.smBold, color: .cc.mutedForeground)
                            breakdownRow("输入", tokens: info.actualPromptTokens)
                            breakdownRow("输出", tokens: info.actualCompletionTokens)
                            breakdownTextRow("缓存读取", value: info.actualCacheReadTokens > 0 ? ContextLimits.abbreviated(info.actualCacheReadTokens) : "—")
                            breakdownTextRow("缓存写入", value: info.actualCacheWriteTokens > 0 ? ContextLimits.abbreviated(info.actualCacheWriteTokens) : "—")
                            breakdownTextRow("缓存命中", value: info.cacheHitText)
                            Rectangle().fill(Color.cc.border).frame(height: 0.5)
                            breakdownRow("合计", tokens: info.actualTotal, bold: true)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("本地分项构成")
                                .ccText(font: .cc.smBold, color: .cc.mutedForeground)
                            Spacer()
                            Text("估算")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.cc.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.cc.primary.opacity(0.14)))
                        }
                        breakdownRow("系统提示与工具定义（估算）", tokens: info.systemEstimate)
                        breakdownRow("历史消息（估算）", tokens: info.historyEstimate)
                        breakdownRow("附件与图片（估算）", tokens: info.attachmentsEstimate)
                        breakdownRow("当前输入草稿（估算）", tokens: info.draftEstimate)
                        Rectangle().fill(Color.cc.border).frame(height: 0.5)
                        breakdownRow("估算总计", tokens: info.estimatedTotal, bold: true)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

                    Text("本地分项基于字符数与图片规则粗略估算，仅供提前预估窗口占用；准确消耗以服务端实际返回的 usage 为准。")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .padding(.horizontal, 4)
                }
                .padding(14)
            }
        }
        .background(Color.cc.background)
    }

    private func breakdownRow(_ label: String, tokens: Int, bold: Bool = false) -> some View {
        breakdownTextRow(label, value: ContextLimits.abbreviated(tokens), bold: bold)
    }

    private func breakdownTextRow(_ label: String, value: String, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .ccText(font: bold ? .cc.smBold : .cc.sm, color: .cc.foreground)
            Spacer()
            Text(value)
                .ccText(font: bold ? .cc.smBold : .cc.sm, color: bold ? .cc.foreground : .cc.mutedForeground)
        }
    }
}
