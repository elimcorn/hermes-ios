import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var models: [ModelEntry] = []
    @Published private(set) var serverURL: String = ""
    @Published private(set) var hasToken = false
    @Published var selectedID: String?
    @Published private(set) var streaming: Set<String> = []
    @Published var lastError: String?
    @Published var notice: String?
    @Published private(set) var appearance: AppAppearance = .system
    @Published private(set) var modelHealth: [String: ModelHealth] = [:]
    @Published private(set) var defaultModelID: String?

    var preferredScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func setAppearance(_ value: AppAppearance) {
        appearance = value
        persist()
    }

    private let client = HermesClient()
    private var tasks: [String: Task<Void, Never>] = [:]
    private var lastActivity: [String: Date] = [:]
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private static let serverTokenAccount = "hermes.server.token"

    private struct PersistedState: Codable {
        var conversations: [Conversation]
        var models: [ModelEntry]
        var serverURL: String
        var selectedID: String?
        var appearance: String?
        var modelHealth: [String: ModelHealth]?
        var defaultModelID: String?
    }

    static var isDemoMode: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiDemo")
    }

    init() {
        if Self.isDemoMode {
            loadDemo()
            return
        }
        load()
        if !needsSetup {
            if selectedID == nil || conversations.first(where: { $0.id == selectedID }) == nil {
                selectedID = activeConversations.first?.id
            }
            if conversations.isEmpty {
                startNewConversation()
            }
        }
    }

    // MARK: - Derived

    var needsSetup: Bool {
        if Self.isDemoMode { return false }
        return serverURL.isEmpty || !hasToken
    }

    var currentConversation: Conversation? {
        guard let selectedID else { return nil }
        return conversations.first { $0.id == selectedID }
    }

    var activeConversations: [Conversation] {
        conversations.filter { !$0.archived }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var archivedConversations: [Conversation] {
        conversations.filter { $0.archived }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// The model new conversations start with; falls back to the first entry when
    /// the saved default was deleted.
    var effectiveDefaultModel: ModelEntry? {
        if let id = defaultModelID, let match = models.first(where: { $0.id == id }) {
            return match
        }
        return models.first
    }

    func isStreaming(_ conversationID: String) -> Bool {
        streaming.contains(conversationID)
    }

    func model(for conversation: Conversation) -> ModelEntry? {
        if let id = conversation.modelID, let match = models.first(where: { $0.id == id }) {
            return match
        }
        return effectiveDefaultModel
    }

    // MARK: - Connection

    func connect(urlString: String, token: String) async -> String? {
        let address = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HermesClient.endpointURL(base: address, path: "/v1/models") != nil else {
            return "API 地址格式不正确"
        }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return "请填写访问密钥" }

        do {
            let entries = try await fetchEntries(base: address, token: secret)
            guard Keychain.set(secret, account: Self.serverTokenAccount) else {
                return "无法保存访问密钥"
            }
            serverURL = address
            hasToken = true
            applyGatewayEntries(entries)
            if conversations.isEmpty {
                startNewConversation()
            } else if selectedID == nil {
                selectedID = activeConversations.first?.id
            }
            persist()
            return nil
        } catch {
            return (error as? HermesError)?.message ?? error.localizedDescription
        }
    }

    private func fetchEntries(base: String, token: String) async throws -> [ModelEntry] {
        do {
            return try await client.fetchModelOptions(base: base, token: token)
        } catch {
            return try await client.fetchModels(base: base, token: token)
        }
    }

    /// Reconnecting must not keep the previous server's providers around, and must
    /// never throw away locally added endpoints.
    private func applyGatewayEntries(_ entries: [ModelEntry]) {
        let custom = models.filter { $0.isCustom }
        models = entries + custom
        let valid = Set(models.map { $0.id })
        for index in conversations.indices {
            if let id = conversations[index].modelID, !valid.contains(id) {
                conversations[index].modelID = nil
            }
        }
        if let id = defaultModelID, !valid.contains(id) {
            defaultModelID = models.first?.id
        }
        if defaultModelID == nil {
            defaultModelID = models.first?.id
        }
        modelHealth = modelHealth.filter { valid.contains($0.key) }
    }

    func testConnection(urlString: String, token: String) async -> String {
        let address = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        var secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.isEmpty, let saved = Keychain.value(account: Self.serverTokenAccount) {
            secret = saved
        }
        guard !secret.isEmpty else { return "请先填写访问密钥" }
        do {
            let code = try await client.probeConnection(base: address, token: secret)
            return "连接正常（HTTP \(code)）"
        } catch {
            return (error as? HermesError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Conversations

    func select(_ conversationID: String) {
        selectedID = conversationID
        persist()
    }

    @discardableResult
    func startNewConversation() -> Conversation {
        let conversation = Conversation(modelID: effectiveDefaultModel?.id)
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
        persist()
        return conversation
    }

    func delete(_ conversation: Conversation) {
        tasks[conversation.id]?.cancel()
        tasks[conversation.id] = nil
        streaming.remove(conversation.id)
        conversations.removeAll { $0.id == conversation.id }
        if selectedID == conversation.id {
            selectedID = activeConversations.first?.id ?? conversations.first?.id
        }
        persist()
    }

    func archive(_ conversation: Conversation) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].archived = true
        if selectedID == conversation.id {
            selectedID = activeConversations.first?.id
        }
        persist()
    }

    func unarchive(_ conversation: Conversation) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].archived = false
        conversations[index].updatedAt = Date()
        selectedID = conversations[index].id
        persist()
    }

    func rename(_ conversation: Conversation, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].title = String(trimmed.prefix(24))
        conversations[index].updatedAt = Date()
        persist()
    }

    /// Switching the model is a per-conversation action: it never touches other
    /// conversations, and it never interrupts the turn that is already streaming.
    func setModel(_ entry: ModelEntry, for conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        guard conversations[index].modelID != entry.id else { return }
        conversations[index].modelID = entry.id
        persist()
    }

    func setDefaultModel(_ entry: ModelEntry) {
        defaultModelID = entry.id
        persist()
    }

    func moveModelToTop(_ entry: ModelEntry) {
        guard let index = models.firstIndex(where: { $0.id == entry.id }), index > 0 else { return }
        let item = models.remove(at: index)
        models.insert(item, at: 0)
        persist()
    }

    // MARK: - Model management

    func addCustomModel(name: String, modelID: String, baseURL: String, key: String) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)

        guard HermesClient.chatURL(base: address) != nil else { return "API 地址格式不正确" }
        guard !secret.isEmpty else { return "请填写 Key" }

        // The model id is what the endpoint is asked for; the name is only a label.
        let finalModel = model.isEmpty ? (title.isEmpty ? "default" : title) : model
        let provider = title.isEmpty ? finalModel : title
        let display = title.isEmpty ? ModelDisplay.pretty(finalModel) : ModelDisplay.pretty(title)

        let account = "custom.\(UUID().uuidString)"
        guard Keychain.set(secret, account: account) else { return "无法保存 Key" }

        let entry = ModelEntry(id: "custom|\(UUID().uuidString)",
                               provider: provider,
                               model: finalModel,
                               displayName: display,
                               baseURL: address,
                               keychainAccount: account)
        models.append(entry)
        if models.count == 1 {
            defaultModelID = entry.id
        }
        persist()
        return nil
    }

    func updateCustomModel(_ entry: ModelEntry,
                           name: String,
                           modelID: String,
                           baseURL: String,
                           key: String) -> String? {
        guard entry.isCustom else { return "服务器下发的模型由网关管理，不能编辑" }
        guard let index = models.firstIndex(where: { $0.id == entry.id }) else { return "这个模型已经不存在" }

        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HermesClient.chatURL(base: address) != nil else { return "API 地址格式不正确" }

        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var account = entry.keychainAccount
        if !secret.isEmpty {
            let target = account ?? "custom.\(UUID().uuidString)"
            guard Keychain.set(secret, account: target) else { return "无法保存 Key" }
            account = target
        }

        let finalModel = model.isEmpty ? entry.model : model
        models[index].provider = title.isEmpty ? entry.provider : title
        models[index].model = finalModel
        models[index].displayName = title.isEmpty ? entry.displayName : ModelDisplay.pretty(title)
        models[index].baseURL = address
        models[index].keychainAccount = account
        persist()
        return nil
    }

    func deleteModel(_ entry: ModelEntry) {
        // A turn still running on this model has to stop instead of failing later.
        for index in conversations.indices where conversations[index].modelID == entry.id {
            let id = conversations[index].id
            conversations[index].modelID = nil
            cancelStream(id)
        }

        models.removeAll { $0.id == entry.id }
        modelHealth[entry.id] = nil
        if let account = entry.keychainAccount { Keychain.delete(account: account) }

        if defaultModelID == entry.id {
            defaultModelID = models.first?.id
        }
        persist()
    }

    // MARK: - Chat

    func send(text: String, attachments: [ChatAttachment] = []) {
        guard let conversationID = selectedID,
              let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }

        // A stalled turn must never swallow the next message: cancel it and start over.
        if streaming.contains(conversationID) {
            cancelStream(conversationID)
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }

        lastError = nil
        let userMessage = ChatMessage(role: .user, text: trimmed, attachments: attachments)
        conversations[index].messages.append(userMessage)
        if conversations[index].title == "新对话", !trimmed.isEmpty {
            conversations[index].title = String(trimmed.prefix(14))
        }
        conversations[index].updatedAt = Date()

        startStream(conversationID: conversationID)
    }

    /// Re-send the last user message after a transport failure. The pending agent
    /// turn is repeated server-side, so this stays manual instead of automatic.
    func retry(_ conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              !streaming.contains(conversationID) else { return }
        while let last = conversations[index].messages.last, last.role == .assistant,
              last.failed || last.text.isEmpty {
            conversations[index].messages.removeLast()
        }
        guard conversations[index].messages.last?.role == .user else { return }
        startStream(conversationID: conversationID)
    }

    private func startStream(conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              !streaming.contains(conversationID) else { return }

        let selected = model(for: conversations[index])
        let chain = ModelChain.ordered(models,
                                       current: selected,
                                       isUnavailable: { [weak self] entry in
                                           self?.isUnavailable(entry) ?? false
                                       })
        guard let first = chain.first else {
            lastError = "尚未配置可用模型"
            persist()
            return
        }

        var candidates: [(entry: ModelEntry, endpoint: ChatEndpoint)] = []
        for entry in chain {
            if let endpoint = endpoint(for: entry, conversation: conversations[index]) {
                candidates.append((entry, endpoint))
            }
        }
        guard !candidates.isEmpty else {
            lastError = first.isCustom ? "该模型的 Key 已丢失，请重新添加" : "尚未连接 Hermes 服务器"
            persist()
            return
        }

        // The selection itself is never mutated by a failover; the user keeps the
        // model they picked and only sees "本次顺延" plus the served model per bubble.
        if let selected, first.id != selected.id {
            notice = "\(selected.displayName) 暂不可用，本次改用 \(first.displayName)"
        }

        let history = payloadMessages(conversations[index].messages)
        let assistant = ChatMessage(role: .assistant, text: "")
        conversations[index].messages.append(assistant)
        streaming.insert(conversationID)
        lastActivity[conversationID] = Date()
        persist()

        tasks[conversationID] = Task { [weak self] in
            guard let self else { return }
            var failure: String?
            var answered: ModelEntry?

            outer: for (position, candidate) in candidates.enumerated() {
                if Task.isCancelled { break }
                var received = false
                var retriedTransport = false
                var failedHere = false

                while true {
                    if Task.isCancelled { break outer }
                    do {
                        for try await event in self.client.streamChat(endpoint: candidate.endpoint,
                                                                      messages: history) {
                            switch event {
                            case let .delta(chunk):
                                if !received { received = true }
                                self.append(chunk, to: conversationID, messageID: assistant.id)
                            case let .usage(prompt, completion):
                                self.updateUsage(conversationID: conversationID, prompt: prompt, completion: completion)
                            case let .served(name):
                                self.setServedModel(name, conversationID: conversationID, messageID: assistant.id)
                            case .done:
                                break
                            }
                        }
                        failure = nil
                        answered = candidate.entry
                        self.recordHealth(candidate.entry, state: "ok", cooldown: 0)
                        break
                    } catch is CancellationError {
                        failure = nil
                        break outer
                    } catch {
                        failure = (error as? HermesError)?.message ?? error.localizedDescription
                        // A partial answer must not be replayed on another model.
                        if received { break }
                        let verdict = Self.classify(failure ?? "")
                        self.recordHealth(candidate.entry, state: verdict.0, cooldown: verdict.1)
                        if !retriedTransport, Self.isTransportDrop(error) {
                            retriedTransport = true
                            self.notice = "连接中断，正在重试"
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            continue
                        }
                        failedHere = true
                        break
                    }
                }

                if answered != nil || Task.isCancelled { break }
                if failedHere, position < candidates.count - 1 {
                    self.notice = "\(candidate.entry.displayName) 不可用，本次改用 \(candidates[position + 1].entry.displayName)"
                    continue
                }
                break
            }

            if answered == nil, failure == nil, !Task.isCancelled {
                failure = "没有可用的模型"
            }
            self.finish(conversationID: conversationID, messageID: assistant.id, failure: failure)
        }
    }

    // MARK: - Model health

    /// Remembers which model actually answered the last turn, so the picker can
    /// show what is being used right now.
    func lastServedModel(for conversation: Conversation) -> ModelEntry? {
        guard let name = conversation.messages.last(where: { $0.role == .assistant })?.servedModel else {
            return nil
        }
        return models.first { $0.model == name || ModelDisplay.pretty($0.model) == ModelDisplay.pretty(name) }
    }

    func health(for entry: ModelEntry) -> ModelHealth? {
        guard let health = modelHealth[entry.id] else { return nil }
        if let until = health.until, until < Date() { return nil }
        return health
    }

    func isUnavailable(_ entry: ModelEntry) -> Bool {
        guard let health = health(for: entry) else { return false }
        return health.state == "limited" || health.state == "unauth"
    }

    private func recordHealth(_ entry: ModelEntry, state: String, cooldown: TimeInterval) {
        if state == "ok" {
            modelHealth[entry.id] = nil
        } else {
            modelHealth[entry.id] = ModelHealth(
                state: state,
                until: cooldown > 0 ? Date().addingTimeInterval(cooldown) : nil
            )
        }
        persist()
    }

    private static func classify(_ message: String) -> (String, TimeInterval) {
        let text = message.lowercased()
        if text.contains("429") || text.contains("at capacity") || text.contains("rate limit")
            || text.contains("usage is used up") || text.contains("额度") {
            return ("limited", 600)
        }
        // Only real auth failures; a bare "auth" substring also matches "author".
        if text.contains("401") || text.contains("unauthorized") || text.contains("invalid_api_key")
            || text.contains("invalid api key") || text.contains("not logged") {
            return ("unauth", 3600)
        }
        return ("failed", 300)
    }

    private func setServedModel(_ name: String, conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        if conversations[conversationIndex].messages[messageIndex].servedModel == nil {
            conversations[conversationIndex].messages[messageIndex].servedModel = name
        }
    }

    /// Retry the failed turn on the next model that is not known to be down.
    func retryWithAvailableModel(_ conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let current = model(for: conversations[index])
        let chain = ModelChain.ordered(models,
                                       current: current,
                                       isUnavailable: { [weak self] entry in
                                           self?.isUnavailable(entry) ?? false
                                       })
        if let next = chain.first(where: { $0.id != current?.id }) ?? chain.first {
            conversations[index].modelID = next.id
            notice = "已改用 \(next.displayName)"
            persist()
        }
        retry(conversationID)
    }

    /// 1001/1005 style drops are worth one silent retry before the model gets marked failed.
    private static func isTransportDrop(_ error: Error) -> Bool {
        let message = (error as? HermesError)?.message ?? error.localizedDescription
        return message.contains("-1005") || message.contains("-1001")
            || message.contains("连接中断") || message.contains("请求超时")
    }

    // MARK: - App lifecycle

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            beginBackgroundWork()
        case .active:
            endBackgroundWork()
            resumeInterruptedTurns()
        default:
            break
        }
    }

    /// iOS suspends sockets in the background; ask for the extra ~30s so short
    /// app switches do not kill a running turn.
    private func beginBackgroundWork() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "hermes.stream") { [weak self] in
            self?.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// After coming back, a turn whose stream died silently is re-run once when it
    /// produced no text; partial answers are only flagged, never replayed.
    private func resumeInterruptedTurns() {
        let stale = streaming.filter { id in
            guard let last = lastActivity[id] else { return true }
            return Date().timeIntervalSince(last) > 8
        }
        for id in stale {
            guard let conversation = conversations.first(where: { $0.id == id }) else { continue }
            let partial = conversation.messages.last.map { $0.role == .assistant && !$0.text.isEmpty } ?? false
            cancelStream(id)
            if partial {
                markLastAssistantFailed(id)
                notice = "连接已中断，可点重试"
            } else {
                retry(id)
            }
        }
    }

    private func markLastAssistantFailed(_ conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let last = conversations[index].messages.indices.last,
              conversations[index].messages[last].role == .assistant else { return }
        conversations[index].messages[last].failed = true
        persist()
    }

    func stopStreaming(_ conversationID: String) {
        cancelStream(conversationID)
    }

    private func cancelStream(_ conversationID: String) {
        tasks[conversationID]?.cancel()
        tasks[conversationID] = nil
        streaming.remove(conversationID)
        if let index = conversations.firstIndex(where: { $0.id == conversationID }) {
            conversations[index].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
        }
        persist()
    }

    private func append(_ chunk: String, to conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        conversations[conversationIndex].messages[messageIndex].text += chunk
        conversations[conversationIndex].updatedAt = Date()
        lastActivity[conversationID] = Date()
    }

    private func updateUsage(conversationID: String, prompt: Int, completion: Int) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].promptTokens = prompt
        conversations[index].completionTokens = completion
    }

    private func finish(conversationID: String, messageID: String, failure: String?) {
        streaming.remove(conversationID)
        tasks[conversationID] = nil
        lastActivity[conversationID] = nil
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else {
            persist()
            return
        }
        let text = conversations[conversationIndex].messages[messageIndex].text
        if let failure {
            conversations[conversationIndex].messages[messageIndex].failed = true
            if text.isEmpty {
                conversations[conversationIndex].messages[messageIndex].text = "发送失败：\(failure)"
            }
            lastError = failure
        } else if text.isEmpty {
            conversations[conversationIndex].messages[messageIndex].text = "（没有返回内容）"
        }
        conversations[conversationIndex].updatedAt = Date()
        persist()
    }

    private func endpoint(for entry: ModelEntry, conversation: Conversation) -> ChatEndpoint? {
        if let base = entry.baseURL {
            guard let account = entry.keychainAccount,
                  let token = Keychain.value(account: account),
                  let url = HermesClient.chatURL(base: base) else { return nil }
            return ChatEndpoint(url: url, token: token, provider: nil,
                                model: entry.model,
                                sessionKey: conversation.sessionKey(for: entry.id))
        }
        guard let token = Keychain.value(account: Self.serverTokenAccount),
              let url = HermesClient.chatURL(base: serverURL) else { return nil }
        return ChatEndpoint(url: url, token: token, provider: entry.provider,
                            model: entry.model,
                            sessionKey: conversation.sessionKey(for: entry.id))
    }

    private func payloadMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        messages.compactMap { message -> [String: Any]? in
            var text = message.text
            for attachment in message.attachments where attachment.kind == .file {
                if let body = attachment.textBody, !body.isEmpty {
                    text += "\n\n[文件 \(attachment.name)]\n\(body)"
                } else {
                    text += "\n\n[文件 \(attachment.name)]"
                }
            }
            var imageParts: [[String: Any]] = []
            for attachment in message.attachments where attachment.kind == .image {
                guard let data = attachment.data else { continue }
                imageParts.append(["type": "image_url",
                                   "image_url": ["url": "data:image/jpeg;base64,\(data.base64EncodedString())"]])
            }
            if imageParts.isEmpty {
                guard !text.isEmpty else { return nil }
                return ["role": message.role.rawValue, "content": text]
            }
            var parts: [[String: Any]] = []
            if !text.isEmpty { parts.append(["type": "text", "text": text]) }
            parts.append(contentsOf: imageParts)
            return ["role": message.role.rawValue, "content": parts]
        }
    }

    // MARK: - Persistence

    private static var dataDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HermesPanel", isDirectory: true)
    }

    private static var stateFile: URL {
        dataDirectory.appendingPathComponent("state.json")
    }

    private func loadDemo() {
        models = [
            .seeded(provider: "alpha", model: "deepseek-v4-1-flash-1017", displayName: "DeepSeek V4.1"),
            .seeded(provider: "beta", model: "deepseek-v4-1-flash-1017", displayName: "DeepSeek V4.1"),
            .seeded(provider: "gamma", model: "DeepSeek-V4.1-Flash", displayName: "DeepSeek V4.1"),
            .seeded(provider: "delta", model: "DeepSeek-V4.1-Flash", displayName: "DeepSeek V4.1")
        ]
        defaultModelID = models.first?.id
        serverURL = "https://api.example.com:8443"
        hasToken = true

        var main = Conversation(title: "上下文面板", modelID: models.first?.id)
        let yesterday = Date().addingTimeInterval(-86_400)
        main.messages = [
            ChatMessage(role: .user, text: "先按定稿布局把骨架搭起来。", date: yesterday),
            ChatMessage(role: .assistant,
                        text: "骨架已就位：侧栏、标题栏、输入栏三段结构都能跑。",
                        date: yesterday.addingTimeInterval(60)),
            ChatMessage(role: .user, text: "按这份需求把面板做出来。"),
            ChatMessage(role: .assistant,
                        text: "已按定稿布局实现：左侧窄竖条对话栏，标题栏显示对话标题与上下文用量，输入栏保留模型药丸。")
        ]
        main.promptTokens = 12_000
        main.completionTokens = 400

        var others = ["模型切换测试", "长按菜单", "归档与设置", "接口调试", "会话列表"].map {
            Conversation(title: $0, modelID: models.first?.id)
        }
        for index in others.indices {
            others[index].updatedAt = Date().addingTimeInterval(-Double(index + 1) * 600)
        }
        var archived = Conversation(title: "旧对话归档", modelID: models.first?.id)
        archived.archived = true
        archived.updatedAt = Date().addingTimeInterval(-86_400)
        conversations = [main] + others + [archived]
        selectedID = main.id
    }

    private func persist() {
        if Self.isDemoMode { return }
        let state = PersistedState(conversations: conversations,
                                   models: models,
                                   serverURL: serverURL,
                                   selectedID: selectedID,
                                   appearance: appearance.rawValue,
                                   modelHealth: modelHealth,
                                   defaultModelID: defaultModelID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        do {
            try FileManager.default.createDirectory(at: Self.dataDirectory, withIntermediateDirectories: true)
            var directory = Self.dataDirectory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            try data.write(to: Self.stateFile, options: .atomic)
        } catch {
            lastError = "本地存储失败"
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.stateFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let state = try? decoder.decode(PersistedState.self, from: data) else { return }
        conversations = state.conversations
        models = state.models
        serverURL = state.serverURL
        selectedID = state.selectedID
        appearance = AppAppearance(rawValue: state.appearance ?? "system") ?? .system
        modelHealth = state.modelHealth ?? [:]
        defaultModelID = state.defaultModelID
        hasToken = Keychain.value(account: Self.serverTokenAccount) != nil
    }
}
