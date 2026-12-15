import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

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
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false
    @State private var showSteer = false
    @State private var steerText = ""
    @State private var steerError: String?
    @State private var steering = false
    @State private var editingMessage: ChatMessage?
    @State private var editDraft = ""
    @State private var sharePayload: SharePayload?
    @State private var showContextBreakdown = false
    @StateObject private var voice = VoiceInputController()
    /// True while the list should follow new content. Only the user changes it:
    /// a growing message must not be mistaken for "scrolled up".
    @State private var isNearBottom = true
    @State private var distanceBox = DistanceBox()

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
        return name.count > 12 ? String(name.prefix(12)) + "…" : name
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
    private var pickerTotalHeight: CGFloat {
        let search: CGFloat = store.models.count > 8 ? 36 : 0
        return 28 + search + 1 + pickerContentHeight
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
            Rectangle().fill(Theme.hairline).frame(height: 1)
            messageList
        }
        .background(Theme.chatBG)
        .overlay(alignment: .top) { errorBanner }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in loadPhoto(item) }
        .onChange(of: conversation?.id) { _, _ in
            closeModelPicker()
            pending = []
            voice.stopPreservingDraft()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                voice.stopPreservingDraft()
            }
        }
        .onChange(of: voice.errorMessage) { _, message in
            if let message, !message.isEmpty {
                store.notice = message
                voice.errorMessage = nil
            }
        }
        .alert("需要语音与麦克风权限", isPresented: $voice.showPermissionAlert) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(voice.permissionAlertMessage)
        }
        .fileImporter(isPresented: $showFilePicker,
                      allowedContentTypes: [.data, .text, .image],
                      allowsMultipleSelection: true) { result in
            loadFiles(result)
        }
        .sheet(isPresented: $showSteer) { steerSheet }
        .sheet(isPresented: $showContextBreakdown) { contextBreakdownSheet }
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
        .sheet(item: $editingMessage) { target in editMessageSheet(target) }
        .sheet(item: $sharePayload) { payload in
            ActivityShareSheet(text: payload.text)
                .ignoresSafeArea()
        }
    }

    // MARK: - Steer

    private var steerSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("插入指令")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("模型会在下一步看到这句话，用来纠偏，不会中断当前回合。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("例如：先别改文件，只检查一下", text: $steerText, axis: .vertical)
                .font(.system(size: 14))
                .lineLimit(2...5)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inputBG)
                )
                .tint(Theme.accent)
                .disabled(steering)
            if let steerError, !steerError.isEmpty {
                Text(steerError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.danger)
            }
            Spacer(minLength: 0)
            HStack {
                Button("取消") {
                    showSteer = false
                }
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                .disabled(steering)
                Spacer()
                Button {
                    let text = steerText
                    steering = true
                    steerError = nil
                    Task {
                        let error = await store.steer(conversationID: conversation?.id ?? "", text: text)
                        steering = false
                        if let error {
                            steerError = error
                        } else {
                            steerText = ""
                            showSteer = false
                        }
                    }
                } label: {
                    Text(steering ? "发送中…" : "发送")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Theme.accent))
                }
                .disabled(steering || steerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(steerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
        }
        .padding(18)
        .presentationDetents([.height(260)])
        .presentationDragIndicator(.visible)
        .onAppear {
            steerText = ""
            steerError = nil
        }
    }

    private func editMessageSheet(_ target: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑并重发")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("修改后将重新发送这条消息，并清除它之后的回复。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("输入新内容", text: $editDraft, axis: .vertical)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3...8)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inputBG)
                )
                .tint(Theme.accent)
            Spacer(minLength: 0)
            HStack {
                Button("取消") {
                    editingMessage = nil
                }
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    let updated = editDraft
                    editingMessage = nil
                    if let conversation {
                        isNearBottom = true
                        store.editAndResend(conversationID: conversation.id,
                                            messageID: target.id,
                                            newText: updated)
                    }
                } label: {
                    Text("重新发送")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Theme.accent))
                }
                .disabled(editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
        }
        .padding(18)
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .onAppear {
            editDraft = target.text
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
                AvatarView(size: 30)
                Text(conversation?.title ?? "新对话")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("chat.title")
                Button {
                    showContextBreakdown = true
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
            .frame(maxWidth: 210)
            .padding(.top, 2)

            HStack(spacing: 0) {
                if showsDrawerButton {
                    Button {
                        Keyboard.dismiss()
                        withAnimation(.easeOut(duration: 0.22)) { drawerOpen = true }
                    } label: {
                        HamburgerButton()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("drawer.button")
                    .accessibilityLabel("对话列表")
                }

                Spacer(minLength: 8)

                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.button")
                .accessibilityLabel("设置")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 82)
        .background(
            LinearGradient(colors: [Theme.barBG, Theme.barBG.opacity(0.96)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - Messages

    private var messageList: some View {
        GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let conversation {
                            ForEach(Array(conversation.messages.enumerated()), id: \.element.id) { index, message in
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
                                            editDraft = message.text
                                            editingMessage = message
                                        }
                                        : nil,
                                    onShareMessage: {
                                        let formatted = ConversationExport.markdown(for: message, textOverride: liveText)
                                        sharePayload = SharePayload(text: formatted)
                                    },
                                    onExportConversation: {
                                        let formatted = ConversationExport.markdown(for: conversation)
                                        sharePayload = SharePayload(text: formatted)
                                    },
                                    baseURL: store.serverURL,
                                    authToken: store.activeAuthToken,
                                    highlighted: store.highlightedMessageID == message.id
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
                .onChange(of: store.scrollToMessageNonce) { _, _ in
                    guard let targetID = store.highlightedMessageID else { return }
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
            if !pending.isEmpty { pendingStrip }

            if voice.isListening || voice.isFinalizing {
                voiceStatusStrip
            }

            if let conversation, isStreaming, store.hasActiveRun(conversation.id) {
                HStack(spacing: 0) {
                    Button {
                        inputFocused = false
                        showSteer = true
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

            HStack(alignment: .bottom, spacing: 8) {
                if attachmentsAllowed {
                    Menu {
                        Button {
                            showPhotoPicker = true
                        } label: {
                            Label("照片", systemImage: "photo")
                        }
                        Button {
                            showFilePicker = true
                        } label: {
                            Label("文件", systemImage: "folder")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Theme.accent))
                    }
                    .accessibilityLabel("添加图片或文件")
                } else {
                    Button {
                        store.notice = "服务器会话暂不支持图片或文件，只能发送文字"
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Theme.accent.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("当前服务器会话暂不支持附件")
                }

                TextField("消息", text: $draft, axis: .vertical)
                    .accessibilityIdentifier("chat.input")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.inputBG)
                    )
                    .tint(Theme.accent)
                    .simultaneousGesture(
                        TapGesture().onEnded { closeModelPicker() }
                    )
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("收起键盘") { inputFocused = false }
                                .font(.system(size: 15, weight: .medium))
                        }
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
                    HStack(spacing: 3) {
                        Text(pillTitle)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: showModelPicker ? "chevron.down" : "chevron.up")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Theme.inputBG))
                    .overlay(Capsule().stroke(Theme.stroke.opacity(0.06), lineWidth: 1))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .accessibilityIdentifier("model.pill")
                .accessibilityLabel("当前模型 \(activeModel?.label ?? "未选择")")

                Button {
                    toggleVoiceInput()
                } label: {
                    Image(systemName: voice.isListening ? "stop.circle.fill" : "mic.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(voice.isListening ? .white : Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(
                            Circle().fill(voice.isListening ? Theme.danger : Theme.inputBG)
                        )
                }
                .buttonStyle(.plain)
                .disabled(isStreaming || voice.isFinalizing)
                .opacity(isStreaming || voice.isFinalizing ? 0.45 : 1)
                .accessibilityLabel(voice.isListening ? "停止语音输入" : "语音输入")
                .accessibilityIdentifier("voice.mic")

                Button(action: sendOrStop) {
                    Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(
                            Circle().fill(canSend || isStreaming ? Theme.accent : Theme.accent.opacity(0.35))
                        )
                }
                .disabled((!canSend && !isStreaming) || voice.isFinalizing)
                .accessibilityLabel(isStreaming ? "停止" : "发送")
                .accessibilityIdentifier("chat.send")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.barBG)
        .overlay(alignment: .topTrailing) {
            if showModelPicker {
                modelPicker
                    .frame(width: pickerWidth)
                    .padding(.trailing, 10)
                    .padding(.bottom, 6)
                    .offset(y: -(pickerTotalHeight + 6))
                    .transition(.opacity)
            }
        }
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

    private var pendingStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pending) { attachment in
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
        isNearBottom = true
        let sent = store.send(text: draft, attachments: pending)
        guard sent else { return }
        draft = ""
        store.clearDraft(for: store.selectedID)
        pending = []
        closeModelPicker()
        inputFocused = false
        Keyboard.dismiss()
        DispatchQueue.main.async { Keyboard.dismiss() }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task { @MainActor in
            if let data = try? await item.loadTransferable(type: Data.self),
               let prepared = ImagePrep.prepare(data) {
                pending.append(ChatAttachment(name: "图片.jpg", kind: .image, data: prepared))
                warnIfOversized(prepared)
            }
            photoItem = nil
        }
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
    // MARK: - R-12 Context Usage Breakdown Sheet

    private var contextBreakdownSheet: some View {
        let info = ContextLimits.breakdown(
            conversation: conversation,
            draftText: draft,
            draftAttachments: pending,
            model: activeModel
        )
        return VStack(spacing: 0) {
            DarkHeader(title: "上下文占用详情", trailingTitle: "完成", onTrailing: { showContextBreakdown = false })

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(activeModel?.displayName ?? "当前模型")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text(String(format: "%.1f%%", info.usagePercent))
                                .font(.body.weight(.semibold))
                                .foregroundStyle(info.usagePercent > 80 ? Theme.warning : Theme.accent)
                        }
                        ProgressView(value: min(1.0, info.usagePercent / 100.0))
                            .tint(info.usagePercent > 80 ? Theme.warning : Theme.accent)
                        Text("窗口上限：\(ContextLimits.grouped(info.limit)) tokens（\(ContextLimits.kValue(info.limit))）")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))

                    if info.hasActualUsage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("最近一轮服务端实际用量")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                            breakdownRow("输入（Prompt）", tokens: info.actualPromptTokens)
                            breakdownRow("输出（Completion）", tokens: info.actualCompletionTokens)
                            Divider().background(Theme.hairline)
                            breakdownRow("合计", tokens: info.actualTotal, bold: true)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("本地分项构成")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Text("估算")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        }
                        breakdownRow("系统提示与工具定义（估算）", tokens: info.systemEstimate)
                        breakdownRow("历史消息（估算）", tokens: info.historyEstimate)
                        breakdownRow("附件与图片（估算）", tokens: info.attachmentsEstimate)
                        breakdownRow("当前输入草稿（估算）", tokens: info.draftEstimate)
                        Divider().background(Theme.hairline)
                        breakdownRow("估算总计", tokens: info.estimatedTotal, bold: true)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))

                    Text("本地分项基于字符数与图片规则粗略估算，仅供提前预估窗口占用；准确消耗以服务端实际返回的 usage 为准。")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 4)
                }
                .padding(14)
            }
        }
        .background(Theme.bg)
        .presentationDetents([.medium, .large])
    }

    private func breakdownRow(_ label: String, tokens: Int, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(bold ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text("\(ContextLimits.grouped(tokens))")
                .font(bold ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(bold ? Theme.textPrimary : Theme.textSecondary)
        }
    }

    private func warnIfOversized(_ data: Data) {
        guard data.count > 1_200_000 else { return }
        let size = String(format: "%.1f", Double(data.count) / 1_048_576)
        store.notice = "图片已压缩到 \(size) MB，仍可能发送失败"
    }
}

/// Two bars in a circle, matching the Muse-style button in the approved design.
private struct HamburgerButton: View {
    var body: some View {
        VStack(spacing: 5) {
            Capsule().fill(Theme.textPrimary).frame(width: 15, height: 1.8)
            Capsule().fill(Theme.textPrimary).frame(width: 15, height: 1.8)
        }
        .frame(width: 34, height: 34)
        .background(Circle().fill(Theme.inputBG))
        .contentShape(Circle())
    }
}

enum ImagePrep {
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


private struct SharePayload: Identifiable {
    let id = UUID()
    let text: String
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
