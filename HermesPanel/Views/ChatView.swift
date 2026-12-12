import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct ChatView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var sidebarVisible: Bool
    @Binding var showSettings: Bool

    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var showModelPicker = ProcessInfo.processInfo.arguments.contains("-uiDemoPicker")
    @State private var modelQuery = ""
    @State private var pending: [ChatAttachment] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showFilePicker = false

    private let bottomAnchor = "chat.bottom"
    private let typingAnchor = "chat.typing"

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

    /// Picker rows: the list keeps the user's order so the "顺延" priority is visible.
    private var filteredModels: [ModelEntry] {
        let query = modelQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.models }
        return store.models.filter {
            $0.provider.localizedCaseInsensitiveContains(query)
                || $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.model.localizedCaseInsensitiveContains(query)
        }
    }

    private var modelGroups: [ModelGroup] {
        var order: [String] = []
        var buckets: [String: [ModelEntry]] = [:]
        for entry in filteredModels {
            if buckets[entry.provider] == nil { order.append(entry.provider) }
            buckets[entry.provider, default: []].append(entry)
        }
        return order.map { provider in
            ModelGroup(id: provider, entries: buckets[provider] ?? [])
        }
    }

    private var pillTitle: String {
        guard let name = activeModel?.displayName, !name.isEmpty else { return "模型" }
        return name.count > 11 ? String(name.prefix(11)) + "…" : name
    }

    /// Provider plus usage, because several providers can share a display name.
    private var subtitleLine: String {
        guard let activeModel else { return usageLine }
        return "\(activeModel.provider) · \(usageLine)"
    }

    private var usageLine: String {
        let used = conversation?.usedTokens ?? 0
        let limit = ContextLimits.limit(forModel: activeModel?.model ?? "")
        return ContextLimits.usageText(used: used, limit: limit)
    }

    private var scrollTick: String {
        guard let conversation else { return "" }
        return "\(conversation.id)-\(conversation.messages.count)-\(conversation.messages.last?.text.count ?? 0)"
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
        .onChange(of: conversation?.id) { _, _ in closeModelPicker() }
        .fileImporter(isPresented: $showFilePicker,
                      allowedContentTypes: [.data, .text, .image],
                      allowsMultipleSelection: true) { result in
            loadFiles(result)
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
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(conversation?.title ?? "新对话")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitleLine)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Spacer(minLength: 2)

            if isStreaming {
                Button {
                    if let conversation { store.stopStreaming(conversation.id) }
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("停止")
            }

            Menu {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarVisible.toggle() }
                } label: {
                    Label(sidebarVisible ? "隐藏对话列表" : "显示对话列表",
                          systemImage: "sidebar.left")
                }
                Button {
                    showSettings = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(
            LinearGradient(colors: [Theme.barBG, Theme.barBG.opacity(0.96)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let conversation {
                        ForEach(Array(conversation.messages.enumerated()), id: \.element.id) { index, message in
                            if showsDate(conversation, index: index) {
                                DatePill(date: message.date)
                            }
                            MessageBubble(
                                message: message,
                                isStreaming: store.isStreaming(conversation.id)
                                    && message.id == conversation.messages.last?.id,
                                isLastOfRun: isLastOfRun(conversation, index: index),
                                selectedDisplayName: activeModel?.displayName,
                                onRetry: message.failed
                                    ? { store.retry(conversation.id) }
                                    : nil,
                                onRetryWithModel: message.failed
                                    ? { store.retryWithAvailableModel(conversation.id) }
                                    : nil
                            )
                            .id(message.id)
                        }
                        if store.isStreaming(conversation.id),
                           conversation.messages.last?.text.isEmpty == true {
                            TypingBubble().id(typingAnchor)
                        }
                    }
                    Color.clear.frame(height: 1).id(bottomAnchor)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.immediately)
            .simultaneousGesture(
                TapGesture().onEnded {
                    inputFocused = false
                    closeModelPicker()
                }
            )
            .onTapGesture { inputFocused = false }
            .onChange(of: scrollTick) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            }
            .onAppear { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
            .overlay {
                if conversation == nil { emptyState }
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
            if showModelPicker { modelPicker }

            if !pending.isEmpty { pendingStrip }

            HStack(alignment: .bottom, spacing: 8) {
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

                TextField("消息", text: $draft, axis: .vertical)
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

                Button(action: sendOrStop) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(
                            Circle().fill(canSend || isStreaming ? Theme.accent : Theme.accent.opacity(0.35))
                        )
                }
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Theme.barBG)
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

    private var modelPicker: some View {
        VStack(spacing: 0) {
            searchField
            Rectangle().fill(Theme.hairline).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if modelGroups.isEmpty {
                        Text(store.models.isEmpty ? "还没有可用模型" : "没有匹配的模型")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(modelGroups) { group in
                            groupHeader(group)
                            ForEach(group.entries) { entry in
                                modelRow(entry)
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .frame(maxHeight: 300)

            pickerFooter
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.stroke.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .padding(.horizontal, 10)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            TextField("搜索模型", text: $modelQuery)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !modelQuery.isEmpty {
                Button {
                    modelQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.inputBG))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func groupHeader(_ group: ModelGroup) -> some View {
        HStack(spacing: 6) {
            Text(group.id)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Text("\(group.entries.count)")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Theme.textSecondary.opacity(0.7))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }

    private func modelRow(_ entry: ModelEntry) -> some View {
        Button {
            if let conversation {
                store.setModel(entry, for: conversation.id)
            }
            closeModelPicker()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("\(entry.model) · \(ContextLimits.limitText(forModel: entry.model))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if store.effectiveDefaultModel?.id == entry.id {
                    Text("默认")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.accent)
                }

                if let health = store.health(for: entry) {
                    Text(health.label)
                        .font(.system(size: 9))
                        .foregroundStyle(store.isUnavailable(entry) ? Theme.danger : Theme.textSecondary)
                }

                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .opacity(entry.id == activeModel?.id ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("model.row.\(entry.id)")
    }

    private var pickerFooter: some View {
        HStack(spacing: 8) {
            Text("\(store.models.count) 个模型 · 顺序即顺延优先级")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                closeModelPicker()
                showSettings = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .semibold))
                    Text("管理模型")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    // MARK: - Actions

    private func closeModelPicker() {
        showModelPicker = false
        modelQuery = ""
    }

    private func sendOrStop() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Sending mid-answer cancels the running turn and starts a new one with this
        // message; the gateway is stateless, so the history is resent either way.
        store.send(text: draft, attachments: pending)
        draft = ""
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
            }
            photoItem = nil
        }
    }

    private func loadFiles(_ result: Result<[URL], Error>) {
        guard case let .success(urls) = result else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }

            let name = url.lastPathComponent
            guard let data = try? Data(contentsOf: url) else { continue }
            let isImage = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) ?? false

            if isImage, let prepared = ImagePrep.prepare(data) {
                pending.append(ChatAttachment(name: name, kind: .image, data: prepared))
            } else {
                let snippet = String(data: data.prefix(20_000), encoding: .utf8)
                pending.append(ChatAttachment(name: name, kind: .file, data: nil, textBody: snippet))
            }
        }
    }
}

/// One provider's block inside the model picker.
private struct ModelGroup: Identifiable {
    let id: String
    let entries: [ModelEntry]
}

enum ImagePrep {
    static func prepare(_ data: Data, maxBytes: Int = 1_200_000) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        if data.count <= maxBytes { return data }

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
        return current
    }
}
