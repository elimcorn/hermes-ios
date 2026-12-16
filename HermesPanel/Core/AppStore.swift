import Foundation
import Network
import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var models: [ModelEntry] = []
    @Published private(set) var serverURL: String = ""
    @Published private(set) var hasToken = false
    /// All gateways the user has added (desktop calls them machines) and the active one.
    @Published private(set) var backends: [Backend] = []
    @Published private(set) var activeBackendID: String = BackendStore.legacyID
    /// Server the app opens with; nil means "use whatever was active last".
    @Published private(set) var defaultBackendID: String?
    @Published var selectedID: String?
    @Published private(set) var streaming: Set<String> = []
    /// Live streaming deltas keyed by message id. Keeping chunks out of `conversations`
    /// while a reply is in flight prevents full-list re-renders on every token; text is
    /// merged once when the turn completes, fails, or stops.
    @Published private(set) var streamingText: [String: String] = [:]
    /// Message ids whose approval answer is in flight; their buttons are disabled.
    @Published private(set) var approvalSubmitting: Set<String> = []
    @Published var lastError: String?
    @Published var notice: String?
    /// Shown as a blocking alert when a corrupt state file had to be backed up on launch.
    @Published var recoveryAlert: String?
    @Published private(set) var appearance: AppAppearance = .system
    @Published private(set) var modelHealth: [String: ModelHealth] = [:]
    @Published private(set) var defaultModelID: String?
    /// Configurable number of recent user turns whose images are sent with the request.
    @Published private(set) var imageTurnBudget: Int = AppStore.defaultImageTurnBudget
    /// Per-server reachability and latency measured by `probeAllBackends()`.
    @Published private(set) var backendHealth: [String: BackendHealth] = [:]
    @Published private(set) var probingBackends = false

    /// R-06: 5-second undo banner after single or batch conversation deletion.
    struct UndoDeleteBanner: Equatable {
        let message: String
        let count: Int
    }
    @Published private(set) var undoBanner: UndoDeleteBanner?
    private var undoBuffer: [Conversation] = []
    private var undoPreviousSelectedID: String?
    private var undoClearTask: Task<Void, Never>?

    /// R-07: Message highlight & scroll trigger when jumping from full-text search.
    @Published var highlightedMessageID: String?
    @Published private(set) var scrollToMessageNonce: Int = 0
    private var highlightClearTask: Task<Void, Never>?

    /// R-08: Unsent composer drafts keyed by conversation ID.
    @Published private(set) var drafts: [String: SavedDraft] = [:]
    /// C-07 (R-13): Offline outgoing text queue & network reachability.
    @Published private(set) var queuedMessages: [QueuedMessage] = []
    @Published private(set) var isNetworkReachable: Bool = true
    @Published private(set) var flushingQueue = false
    /// C-08: Prompt templates library.
    @Published private(set) var promptTemplates: [PromptTemplate] = []
    /// C-17: Bookmarked messages.
    @Published private(set) var favorites: [FavoriteMessage] = []
    /// C-15: User-selected chat font scale.
    @Published var chatFontScale: ChatFontScale = .standard
    /// C-19: Server-side search results (`GET /api/sessions?q=...`).
    @Published private(set) var serverSearchResults: [ServerSession] = []
    @Published private(set) var serverSearchLoading = false
    /// C-06: Server sessions fetched for usage stats aggregation.
    @Published private(set) var allServerSessionsForStats: [ServerSession] = []
    @Published private(set) var usageStatsLoading = false
    /// C-18: True when displaying disk-cached server sessions while offline.
    @Published private(set) var isShowingOfflineServerCache = false
    /// N-14: Local conversation folders.
    @Published private(set) var conversationFolders: [String] = []
    /// N-11: Side-by-side multi-model comparison state.
    @Published private(set) var compareResults: [CompareModelResult] = []
    @Published private(set) var isComparing = false
    private var compareTasks: [Task<Void, Never>] = []
    /// N-24: Suggested fallback backend when current server fails.
    @Published var suggestedFallbackBackend: Backend? = nil
    /// C-05: Tracks whether model-lock failure notice has already been shown once this session.
    private var modelLockWarned = false

    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "com.hermespanel.network.monitor", qos: .utility)
    private var inFlightQueuedIDs: Set<String> = []

    var preferredScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func setAppearance(_ value: AppAppearance) {
        appearance = value
        ChunUIBridge.configure()
        persist()
    }

    func setChatFontScale(_ value: ChatFontScale) {
        guard chatFontScale != value else { return }
        chatFontScale = value
        persist()
    }

    func setImageTurnBudget(_ value: Int) {
        let clamped = min(max(value, 1), 12)
        guard clamped != imageTurnBudget else { return }
        imageTurnBudget = clamped
        persist()
    }

    private let client = HermesClient()
    /// Gateway resumable-run support and feature flags, probed once per connection.
    private var supportsRuns = false
    private var runsProbed = false
    @Published private(set) var gatewayCapabilities = GatewayCapabilities()
    /// Incremented when a notification tap requests jumping to a specific backend/chat
    /// so `RootView` closes any open drawer or sheet.
    @Published private(set) var notificationRouteNonce: Int = 0
    /// Server-side sessions (`/api/sessions`), shared with Telegram, CLI and desktop.
    @Published private(set) var serverSessions: [ServerSession] = []
    @Published private(set) var serverSessionsLoading = false
    @Published private(set) var supportsServerSessions = false
    @Published var serverSessionsError: String?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var lastActivity: [String: Date] = [:]
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    /// User-defined model order. It is the failover priority, so it has to survive
    /// reconnects instead of being rebuilt from the gateway's own order.
    private var modelOrder: [String] = []

    /// Keychain account of the active backend's key. The original gateway keeps the
    /// old account name so upgrades don't ask for the key again.
    private var serverTokenAccount: String { BackendStore.tokenAccount(for: activeBackendID) }

    /// Chunks arrive far faster than the screen can use them; 20 fps is plenty.
    private static let flushInterval: TimeInterval = 0.2

    /// Default number of newest user turns that keep their images in the request body.
    nonisolated static let defaultImageTurnBudget = 4

    /// Total characters of attached file bodies in one request. Allocated newest
    /// first, so a long conversation keeps the freshest files instead of the oldest.
    nonisolated private static let fileCharBudget = 60_000

    static var isDemoMode: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiDemo")
    }

    private var turnObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var inactivePollerTask: Task<Void, Never>?
    private var inactiveBackendFailures: [String: Int] = [:]
    private var inactiveBackendNextPoll: [String: Date] = [:]

    init() {
        turnObserver = NotificationCenter.default.addObserver(
            forName: BackgroundTurnRunner.finished,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo ?? [:]
            Task { @MainActor [weak self] in
                self?.applyBackgroundTurn(info)
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: LocalNotifications.routeRequested,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo ?? [:]
            Task { @MainActor [weak self] in
                AppDelegate.pendingNotificationRoute = nil
                self?.openFromNotification(userInfo: info)
            }
        }
        if !Self.isDemoMode {
            pathMonitor.pathUpdateHandler = { [weak self] path in
                let reachable = (path.status == .satisfied)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let wasOffline = !self.isNetworkReachable
                    self.isNetworkReachable = reachable
                    if reachable && (wasOffline || !self.queuedMessages.isEmpty) {
                        await self.flushOfflineQueue()
                    }
                }
            }
            pathMonitor.start(queue: pathMonitorQueue)
        }
        if Self.isDemoMode {
            loadDemo()
            return
        }
        load()
        if UserDefaults.standard.bool(forKey: "crashDiagnosticsUnread") {
            recoveryAlert = "上次异常退出，诊断信息已保存在本机，可在设置中手动分享。"
            UserDefaults.standard.set(false, forKey: "crashDiagnosticsUnread")
        }
        Task { await UpdateChecker.shared.check() }
        if !needsSetup {
            if selectedID == nil || conversations.first(where: { $0.id == selectedID }) == nil {
                selectedID = activeConversations.first?.id
            }
            if conversations.isEmpty {
                startNewConversation()
            }
            Task { await probeRunsIfNeeded() }
            resumePendingRuns()
            startInactiveBackendPoller()
        }
        if let pendingRoute = AppDelegate.pendingNotificationRoute {
            AppDelegate.pendingNotificationRoute = nil
            openFromNotification(userInfo: pendingRoute)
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
        conversations.filter { !$0.archived }.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            if lhs.isPinned && rhs.isPinned {
                let lo = lhs.pinnedOrder ?? Int.max
                let ro = rhs.pinnedOrder ?? Int.max
                if lo != ro { return lo < ro }
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    var pinnedConversations: [Conversation] {
        activeConversations.filter { $0.isPinned }
    }

    var unpinnedConversations: [Conversation] {
        activeConversations.filter { !$0.isPinned }
    }

    var archivedConversations: [Conversation] {
        conversations.filter { $0.archived }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Active server Bearer token for authenticated `/v1/media/...` requests (R-04).
    var activeAuthToken: String? {
        Keychain.value(account: serverTokenAccount)
    }

    /// The model new conversations start with: server-level default (R-09) ->
    /// global default -> first available model.
    var effectiveDefaultModel: ModelEntry? {
        if let serverModelID = activeBackend?.defaultModelID,
           let match = models.first(where: { $0.id == serverModelID }) {
            return match
        }
        if let id = defaultModelID, let match = models.first(where: { $0.id == id }) {
            return match
        }
        return models.first
    }

    func isStreaming(_ conversationID: String) -> Bool {
        streaming.contains(conversationID)
    }

    /// Full visible text for a message, combining persisted text with any buffered
    /// streaming deltas that have not yet been committed into `conversations`.
    func displayText(for message: ChatMessage) -> String {
        guard let live = streamingText[message.id], !live.isEmpty else { return message.text }
        return message.text + live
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
        // Re-saving a server (new port, new host) must not force the user to paste
        // the key again; an empty field means "keep the one in the keychain".
        var secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.isEmpty, let saved = Keychain.value(account: serverTokenAccount) {
            secret = saved
        }
        guard !secret.isEmpty else { return "请填写访问密钥" }

        do {
            let entries = try await fetchEntries(base: address, token: secret)
            guard !entries.isEmpty else {
                return "网关没有返回任何模型，请检查地址与密钥"
            }
            guard Keychain.set(secret, account: serverTokenAccount) else {
                return "无法保存访问密钥"
            }
            serverURL = address
            hasToken = true
            recordActiveBackend(url: address)
            supportsRuns = false
            gatewayCapabilities = GatewayCapabilities()
            supportsServerSessions = false
            serverSessions = []
            serverSessionsError = nil
            skills = []
            toolsets = []
            skillBusy.removeAll()
            toolsetBusy.removeAll()
            toolsetsPendingRestart.removeAll()
            toolsetRestartBannerVisible = false
            capabilitiesLoaded = false
        agents = []
        agentsLoaded = false
        agentsError = nil
        mcpServers = []
        mcpServersLoaded = false
        mcpServersError = nil
        memoryFiles = []
        memoryLoaded = false
        memoryError = nil
            capabilitiesError = nil
            runsProbed = false
            applyGatewayEntries(entries)
            if conversations.isEmpty {
                startNewConversation()
            } else if selectedID == nil {
                selectedID = activeConversations.first?.id
            }
            persist()
            Task { await probeRunsIfNeeded() }
            resumePendingRuns()
            return nil
        } catch {
            return Self.friendly(error)
        }
    }

    private func fetchEntries(base: String, token: String) async throws -> [ModelEntry] {
        do {
            return try await client.fetchModelOptions(base: base, token: token)
        } catch {
            return try await client.fetchModels(base: base, token: token)
        }
    }

    /// Reconnecting must not keep the previous server's providers around, must never
    /// throw away locally added endpoints, and must keep the user's ordering.
    private func applyGatewayEntries(_ entries: [ModelEntry]) {
        let custom = models.filter { $0.isCustom }
        models = ModelOrdering.apply(modelOrder, to: entries) + custom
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
        syncModelOrder()
    }

    func testConnection(urlString: String, token: String) async -> String {
        let address = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        var secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.isEmpty, let saved = Keychain.value(account: serverTokenAccount) {
            secret = saved
        }
        guard !secret.isEmpty else { return "请先填写访问密钥" }
        do {
            let code = try await client.probeConnection(base: address, token: secret)
            return "连接正常（HTTP \(code)）"
        } catch {
            return Self.friendly(error)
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
        batchDelete([conversation.id])
    }

    /// R-06: Toggle pinned state on a conversation.
    func togglePin(_ conversation: Conversation) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        if conversations[index].isPinned {
            conversations[index].pinned = false
            conversations[index].pinnedOrder = nil
        } else {
            let minOrder = conversations.compactMap(\.pinnedOrder).min() ?? 0
            conversations[index].pinned = true
            conversations[index].pinnedOrder = minOrder - 1
        }
        persist()
    }

    /// R-06: Batch archive selected conversations.
    func batchArchive(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var syncedSessions: [String] = []
        for idx in conversations.indices where ids.contains(conversations[idx].id) {
            conversations[idx].archived = true
            conversations[idx].pinned = false
            conversations[idx].pinnedOrder = nil
            if let sid = conversations[idx].serverSessionID { syncedSessions.append(sid) }
        }
        if let sel = selectedID, ids.contains(sel) {
            selectedID = activeConversations.first?.id
        }
        persist()
        for sid in syncedSessions { syncServerArchive(sessionID: sid, archived: true) }
    }

    /// R-06: Batch delete with a 5-second undo buffer.
    func batchDelete(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let removed = conversations.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        undoPreviousSelectedID = selectedID
        undoBuffer = removed
        for conv in removed {
            tasks[conv.id]?.cancel()
            tasks[conv.id] = nil
            streaming.remove(conv.id)
            for message in conv.messages {
                streamingText.removeValue(forKey: message.id)
            }
        }
        conversations.removeAll { ids.contains($0.id) }
        if let sel = selectedID, ids.contains(sel) {
            selectedID = activeConversations.first?.id ?? conversations.first?.id
        }
        persist()
        undoBanner = UndoDeleteBanner(
            message: removed.count == 1 ? "已删除「\(removed[0].title)」" : "已删除 \(removed.count) 个对话",
            count: removed.count
        )
        undoClearTask?.cancel()
        undoClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.undoBanner = nil
                self?.undoBuffer = []
                self?.undoPreviousSelectedID = nil
            }
        }
    }

    /// R-06: Restore the last deleted conversation(s) within the 5-second window.
    func undoLastDelete() {
        guard !undoBuffer.isEmpty else { return }
        undoClearTask?.cancel()
        let existingIDs = Set(conversations.map(\.id))
        let toRestore = undoBuffer.filter { !existingIDs.contains($0.id) }
        conversations.insert(contentsOf: toRestore, at: 0)
        if let prev = undoPreviousSelectedID, conversations.contains(where: { $0.id == prev }) {
            selectedID = prev
        }
        undoBuffer = []
        undoPreviousSelectedID = nil
        undoBanner = nil
        persist()
    }

    func dismissUndoBanner() {
        undoClearTask?.cancel()
        undoBuffer = []
        undoPreviousSelectedID = nil
        undoBanner = nil
    }

    // MARK: - R-07 Cross-server full-text search & message jump

    struct ServerSearchGroup: Identifiable, Equatable {
        let backendID: String
        let backendName: String
        let hits: [ConversationSearchHit]
        var id: String { backendID }
    }

    func searchAcrossBackends(query: String,
                              scope: ConversationSearch.Scope,
                              includeArchived: Bool) -> [ServerSearchGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var groups: [ServerSearchGroup] = []
        let orderedBackends: [Backend] = {
            if backends.isEmpty {
                return [Backend(id: activeBackendID, name: backendDisplayName(for: activeBackendID), url: serverURL)]
            }
            let active = backends.filter { $0.id == activeBackendID }
            let others = backends.filter { $0.id != activeBackendID }
            return active + others
        }()

        for backend in orderedBackends {
            let convs: [Conversation]
            if backend.id == activeBackendID {
                convs = conversations
            } else if !trimmed.isEmpty, let state = try? Persistence.load(backendID: backend.id) {
                convs = state.conversations
            } else {
                continue
            }
            let name = backend.name.isEmpty ? BackendStore.defaultName(for: backend.url) : backend.name
            let hits = ConversationSearch.filter(convs,
                                                 query: trimmed,
                                                 scope: scope,
                                                 includeArchived: includeArchived,
                                                 backendID: backend.id,
                                                 backendName: name)
            if !hits.isEmpty {
                groups.append(ServerSearchGroup(backendID: backend.id, backendName: name, hits: hits))
            }
        }
        return groups
    }

    func openSearchHit(_ hit: ConversationSearchHit) {
        if let bid = hit.backendID, !bid.isEmpty, bid != activeBackendID {
            switchBackend(bid)
        }
        if let idx = conversations.firstIndex(where: { $0.id == hit.conversation.id }) {
            selectedID = conversations[idx].id
        } else {
            selectedID = hit.conversation.id
        }
        if let messageID = hit.messageID, !messageID.isEmpty {
            highlightedMessageID = messageID
            scrollToMessageNonce &+= 1
            highlightClearTask?.cancel()
            highlightClearTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if self?.highlightedMessageID == messageID {
                        self?.highlightedMessageID = nil
                    }
                }
            }
        }
    }

    // MARK: - R-08 Per-conversation drafts

    func draft(for conversationID: String?) -> SavedDraft? {
        guard let conversationID, !conversationID.isEmpty else { return nil }
        return drafts[conversationID]
    }

    func setDraft(text: String, quote: String? = nil, for conversationID: String?) {
        guard let conversationID, !conversationID.isEmpty else { return }
        let candidate = SavedDraft(text: text, quote: quote, updatedAt: Date())
        if candidate.isEmpty {
            if drafts.removeValue(forKey: conversationID) != nil {
                persist()
            }
        } else {
            if drafts[conversationID]?.text != candidate.text || drafts[conversationID]?.quote != candidate.quote {
                drafts[conversationID] = candidate
                persist()
            }
        }
    }

    func clearDraft(for conversationID: String?) {
        guard let conversationID, !conversationID.isEmpty else { return }
        if drafts.removeValue(forKey: conversationID) != nil {
            persist()
        }
    }

    func clearAllDrafts() {
        guard !drafts.isEmpty else { return }
        drafts.removeAll()
        persist()
        notice = "已清空全部未发送草稿"
    }

    /// Local rename. Conversations bound to a server session also push the title
    /// to the gateway so the next session refresh does not revert it.
    func rename(_ conversation: Conversation, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].title = trimmed
        conversations[index].titleLocked = true
        conversations[index].updatedAt = Date()
        persist()
        if let sessionID = conversations[index].serverSessionID {
            Task { await renameServerSession(sessionID: sessionID, title: trimmed) }
        }
    }

    func archive(_ conversation: Conversation) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].archived = true
        let sessionID = conversations[index].serverSessionID
        if selectedID == conversation.id {
            selectedID = activeConversations.first?.id
        }
        persist()
        if let sessionID { syncServerArchive(sessionID: sessionID, archived: true) }
    }

    func unarchive(_ conversation: Conversation) {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        conversations[index].archived = false
        conversations[index].updatedAt = Date()
        let sessionID = conversations[index].serverSessionID
        selectedID = conversations[index].id
        persist()
        if let sessionID { syncServerArchive(sessionID: sessionID, archived: false) }
    }

    /// Switching the model is a per-conversation action: it never touches other
    /// conversations, and it never interrupts the turn that is already streaming.
    func setModel(_ entry: ModelEntry, for conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        guard conversations[index].modelID != entry.id else { return }
        conversations[index].modelID = entry.id
        let boundSessionID = conversations[index].serverSessionID
        persist()
        if let boundSessionID, !entry.isCustom {
            Task { await lockModelOnServer(conversationID: conversationID, sessionID: boundSessionID, entry: entry) }
        }
    }

    /// C-05: Requests model lock on a bound server session; failure warns once and never blocks chat.
    func lockModelOnServer(conversationID: String, sessionID: String, entry: ModelEntry) async {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        do {
            let updated = try await client.lockServerSessionModel(
                base: serverURL,
                token: token,
                sessionID: sessionID,
                model: entry.model,
                provider: entry.provider
            )
            if let index = conversations.firstIndex(where: { $0.id == conversationID }) {
                conversations[index].lockedModelID = entry.id
            }
            if let listIdx = serverSessions.firstIndex(where: { $0.id == sessionID }) {
                if var updated {
                    updated.modelLocked = true
                    serverSessions[listIdx] = updated
                } else {
                    serverSessions[listIdx].modelLocked = true
                    serverSessions[listIdx].model = entry.model
                }
            }
            persist()
            notice = "已锁定当前服务器会话模型：\(entry.displayName)"
        } catch {
            if !modelLockWarned {
                modelLockWarned = true
                notice = "当前网关暂不支持锁定会话模型，已仅在本地切换"
            }
        }
    }

    func setDefaultModel(_ entry: ModelEntry) {
        defaultModelID = entry.id
        persist()
    }

    func moveModelToTop(_ entry: ModelEntry) {
        guard let index = models.firstIndex(where: { $0.id == entry.id }), index > 0 else { return }
        let item = models.remove(at: index)
        models.insert(item, at: 0)
        syncModelOrder()
        persist()
    }

    private func syncModelOrder() {
        modelOrder = models.map { $0.id }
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
                               keychainAccount: account,
                               contextWindow: nil)
        models.append(entry)
        if models.count == 1 {
            defaultModelID = entry.id
        }
        syncModelOrder()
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
        syncModelOrder()
        persist()
    }

    // MARK: - Chat

    @discardableResult
    func send(text: String, attachments: [ChatAttachment] = []) -> Bool {
        guard let conversationID = selectedID,
              let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return false }

        // A stalled turn must never swallow the next message: cancel it and start over.
        if streaming.contains(conversationID) {
            cancelStream(conversationID)
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return false }

        // `/v1/runs` with a `session_id` only carries text unless `runs_multimodal`
        // is explicitly advertised by `/v1/capabilities`.
        if conversations[index].serverSessionID != nil, !attachments.isEmpty, !gatewayCapabilities.runsMultimodal {
            notice = "服务器会话暂不支持图片或文件，只能发送文字"
            return false
        }

        if !isNetworkReachable && !Self.isDemoMode {
            if !attachments.isEmpty {
                notice = "当前无网络，含附件的消息需联网后重发"
                return false
            }
            enqueueOfflineMessage(conversationID: conversationID, text: trimmed)
            notice = "当前离线，消息已加入待发送队列"
            return true
        }

        lastError = nil
        let userMessage = ChatMessage(role: .user, text: trimmed, attachments: attachments)
        conversations[index].messages.append(userMessage)
        if conversations[index].title == "新对话", conversations[index].titleLocked != true, !trimmed.isEmpty {
            conversations[index].title = String(trimmed.prefix(14))
        }
        conversations[index].updatedAt = Date()

        startStream(conversationID: conversationID)
        return true
    }

    /// Re-send the last user message after a transport failure. The pending agent
    /// turn is repeated server-side, so this stays manual instead of automatic.
    func retry(_ conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              !streaming.contains(conversationID) else { return }
        // A run still on the gateway is resumed by the watcher; re-sending here
        // would start a second turn for the same question.
        if conversations[index].messages.contains(where: { $0.role == .assistant && $0.runID != nil }) { return }
        // A half-written answer is already in the transcript. Re-running the turn
        // would regenerate it from scratch and repeat any tool side effects, so
        // keep the partial text and ask the model to carry on from it instead.
        if let last = conversations[index].messages.last, last.role == .assistant,
           last.failed, !last.text.isEmpty {
            // If the interrupted reply already invoked tools, continuing could repeat
            // tool side effects; degrade cleanly to regenerating the whole answer.
            if !last.steps.isEmpty {
                streamingText.removeValue(forKey: last.id)
                conversations[index].messages.removeLast()
                guard conversations[index].messages.last?.role == .user else {
                    persist()
                    return
                }
                notice = "该回复包含工具步骤，已改为重新生成整条回答"
                startStream(conversationID: conversationID, includeAttachments: true)
                return
            }
            let tail = conversations[index].messages.count - 1
            conversations[index].messages[tail].failed = false
            conversations[index].messages[tail].failureReason = nil
            conversations[index].messages.append(
                ChatMessage(role: .user, text: "请接着上一条回复继续写，不要重复已经输出的内容。")
            )
            // Continuation only carries text context so earlier attachments are never re-sent.
            startStream(conversationID: conversationID, includeAttachments: false)
            return
        }
        while let last = conversations[index].messages.last, last.role == .assistant,
              last.failed || last.text.isEmpty {
            conversations[index].messages.removeLast()
        }
        guard conversations[index].messages.last?.role == .user else { return }
        startStream(conversationID: conversationID)
    }

    /// Re-runs generation starting from a specific assistant message, discarding
    /// that reply (and any later turns) while keeping the preceding user prompt.
    func regenerate(conversationID: String, messageID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        if streaming.contains(conversationID) {
            cancelStream(conversationID)
        }
        guard let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == messageID }),
              conversations[index].messages[messageIndex].role == .assistant else { return }
        for removed in conversations[index].messages[messageIndex...] {
            streamingText.removeValue(forKey: removed.id)
        }
        conversations[index].messages.removeSubrange(messageIndex...)
        guard conversations[index].messages.last?.role == .user else {
            persist()
            return
        }
        conversations[index].updatedAt = Date()
        let check = Self.buildPayloadMessages(conversations[index].messages,
                                              imageTurnBudget: imageTurnBudget)
        if check.omittedImages > 0 {
            notice = "部分早期图片超出保留轮数（最近 \(imageTurnBudget) 轮），将以文字占位替代"
        }
        startStream(conversationID: conversationID)
    }

    /// Updates a user message in place, drops all subsequent messages so only the
    /// edited user message remains at the tail, and sends a fresh turn.
    func editAndResend(conversationID: String, messageID: String, newText: String) {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        if streaming.contains(conversationID) {
            cancelStream(conversationID)
        }
        guard let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == messageID }),
              conversations[index].messages[messageIndex].role == .user else { return }
        if messageIndex + 1 < conversations[index].messages.count {
            for removed in conversations[index].messages[(messageIndex + 1)...] {
                streamingText.removeValue(forKey: removed.id)
            }
            conversations[index].messages.removeSubrange((messageIndex + 1)...)
        }
        conversations[index].messages[messageIndex].text = trimmed
        conversations[index].messages[messageIndex].date = Date()
        conversations[index].messages[messageIndex].edited = true
        if messageIndex == 0, conversations[index].titleLocked != true {
            conversations[index].title = String(trimmed.prefix(14))
        }
        conversations[index].updatedAt = Date()
        let check = Self.buildPayloadMessages(conversations[index].messages,
                                              imageTurnBudget: imageTurnBudget)
        if check.omittedImages > 0 {
            notice = "部分早期图片超出保留轮数（最近 \(imageTurnBudget) 轮），将以文字占位替代"
        }
        startStream(conversationID: conversationID)
    }

    /// C-02: Deletes a single message from a conversation without touching other messages.
    func deleteMessage(conversationID: String, messageID: String) {
        guard !streaming.contains(conversationID),
              let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let before = conversations[index].messages.count
        conversations[index].messages.removeAll { $0.id == messageID }
        guard conversations[index].messages.count != before else { return }
        streamingText.removeValue(forKey: messageID)
        favorites.removeAll { $0.conversationID == conversationID && $0.messageID == messageID }
        conversations[index].updatedAt = Date()
        persist()
        notice = "已删除该条消息"
    }

    /// C-03: Forks a conversation up to and including `messageID`.
    /// Local conversations clone locally; server-bound sessions call `POST /api/sessions/{id}/fork`.
    func forkConversation(conversationID: String, upToMessageID messageID: String) async {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let msgIdx = conversations[index].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let source = conversations[index]
        if let serverID = source.serverSessionID {
            guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
            do {
                let fork = try await client.forkServerSession(
                    base: serverURL,
                    token: token,
                    sessionID: serverID,
                    messageIndex: msgIdx
                )
                await refreshServerSessions()
                await openServerSession(fork)
                notice = "已从该消息创建服务器会话分支"
            } catch {
                lastError = "分叉失败：\(Self.friendly(error))"
            }
            return
        }
        let sliced = Array(source.messages[...msgIdx]).map { msg -> ChatMessage in
            var copy = msg
            copy.id = UUID().uuidString
            copy.runID = nil
            copy.approval = nil
            return copy
        }
        let baseTitle = source.title.hasSuffix("（分支）") ? source.title : "\(source.title)（分支）"
        var forked = Conversation(title: baseTitle)
        forked.modelID = source.modelID
        forked.titleLocked = true
        forked.messages = sliced
        forked.promptTokens = source.promptTokens
        forked.completionTokens = source.completionTokens
        forked.cacheReadTokens = source.cacheReadTokens
        forked.cacheWriteTokens = source.cacheWriteTokens
        conversations.insert(forked, at: 0)
        selectedID = forked.id
        persist()
        notice = "已从第 \(msgIdx + 1) 条消息分叉新对话"
    }

    private func startStream(conversationID: String, includeAttachments: Bool = true) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              !streaming.contains(conversationID) else { return }

        let selected = model(for: conversations[index])
        // A server-bound conversation can only run on the gateway and keeps the
        // model stored with the session, so custom endpoints and failover to them
        // are out of the picture.
        let boundSessionID = conversations[index].serverSessionID
        let pool = boundSessionID == nil ? models : models.filter { $0.baseURL == nil }
        let chain = ModelChain.ordered(pool,
                                       current: boundSessionID == nil ? selected : nil,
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

        let history = payloadMessages(conversations[index].messages, includeAttachments: includeAttachments)
        let assistant = ChatMessage(role: .assistant, text: "")
        conversations[index].messages.append(assistant)
        streaming.insert(conversationID)
        lastActivity[conversationID] = Date()
        persist()

        tasks[conversationID] = Task { [weak self] in
            guard let self else { return }
            await self.probeRunsIfNeeded()
            var failure: String?
            var answered = false

            outer: for (position, candidate) in candidates.enumerated() {
                if Task.isCancelled { break }
                // Gateway models go through `/v1/runs`: the turn then lives on the
                // server and can be reattached from any connection. Custom OpenAI
                // endpoints only offer chat completions, so they stream as before.
                let outcome: TurnOutcome
                if self.supportsRuns, candidate.entry.baseURL == nil, Self.isPlainText(history: history) {
                    outcome = await self.runTurn(candidate: candidate,
                                                 history: history,
                                                 conversationID: conversationID,
                                                 messageID: assistant.id,
                                                 sessionID: boundSessionID)
                } else {
                    outcome = await self.legacyTurn(candidate: candidate,
                                                    history: history,
                                                    conversationID: conversationID,
                                                    messageID: assistant.id)
                }
                switch outcome {
                case .answered:
                    answered = true
                    break outer
                case .cancelled:
                    break outer
                case let .failed(message):
                    failure = message
                    break outer
                case let .retryable(message):
                    failure = message
                    if Task.isCancelled { break outer }
                    if position < candidates.count - 1 {
                        self.notice = "\(candidate.entry.displayName) 不可用，本次改用 \(candidates[position + 1].entry.displayName)"
                        continue
                    }
                    break outer
                }
            }

            if !answered, failure == nil, !Task.isCancelled {
                failure = "没有可用的模型"
            }
            self.finish(conversationID: conversationID, messageID: assistant.id, failure: failure)
        }
    }

    /// What one attempt at a turn produced. `retryable` means nothing was generated
    /// yet, so the next model in the chain may try; `failed` means text may already
    /// be on screen and replaying it would repeat the turn.
    private enum TurnOutcome {
        case answered
        case retryable(String)
        case failed(String)
        case cancelled
    }

    /// Streaming chat completions, used for custom endpoints and gateways without
    /// the run API.
    private func legacyTurn(candidate: (entry: ModelEntry, endpoint: ChatEndpoint),
                            history: [[String: Any]],
                            conversationID: String,
                            messageID: String) async -> TurnOutcome {
        var received = false
        var retriedTransport = false
        while true {
            if Task.isCancelled { return .cancelled }
            var buffer = ""
            var lastFlush = Date()
            do {
                for try await event in client.streamChat(endpoint: candidate.endpoint,
                                                         messages: history) {
                    switch event {
                    case let .delta(chunk):
                        if !received { received = true }
                        buffer += chunk
                        if Date().timeIntervalSince(lastFlush) >= Self.flushInterval {
                            let pending = buffer
                            buffer = ""
                            lastFlush = Date()
                            append(pending, to: conversationID, messageID: messageID)
                        }
                    case let .usage(prompt, completion, cacheRead, cacheWrite, _):
                        updateUsage(conversationID: conversationID,
                                    prompt: prompt,
                                    completion: completion,
                                    cacheRead: cacheRead > 0 ? cacheRead : nil,
                                    cacheWrite: cacheWrite > 0 ? cacheWrite : nil)
                    case let .served(name):
                        setServedModel(name, conversationID: conversationID, messageID: messageID)
                    case .done:
                        break
                    }
                }
                if !buffer.isEmpty {
                    append(buffer, to: conversationID, messageID: messageID)
                }
                recordHealth(candidate.entry, state: "ok", cooldown: 0)
                return .answered
            } catch is CancellationError {
                if !buffer.isEmpty {
                    append(buffer, to: conversationID, messageID: messageID)
                }
                return .cancelled
            } catch {
                if !buffer.isEmpty {
                    append(buffer, to: conversationID, messageID: messageID)
                    buffer = ""
                }
                let failure = Self.friendly(error)
                // A partial answer must not be replayed on another model.
                if received { return .failed(failure) }
                let verdict = Self.classify(error)
                recordHealth(candidate.entry, state: verdict.0, cooldown: verdict.1)
                if !retriedTransport, Self.isTransportDrop(error) {
                    retriedTransport = true
                    notice = "连接中断，正在重试"
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }
                return .retryable(failure)
            }
        }
    }

    // MARK: - Runs

    /// `/v1/runs` carries plain-text history, so turns that still include image
    /// parts keep using chat completions where the images survive.
    static func isPlainText(history: [[String: Any]]) -> Bool {
        history.allSatisfy { ($0["content"] as? String) != nil }
    }

    /// Splits the chat payload into the new input plus plain-text history, which is
    /// what `POST /v1/runs` expects.
    static func split(history: [[String: Any]]) -> (input: String, history: [[String: String]]) {
        var rows: [[String: String]] = []
        var input = ""
        for (index, item) in history.enumerated() {
            let role = item["role"] as? String ?? "user"
            var text = ""
            if let plain = item["content"] as? String {
                text = plain
            } else if let parts = item["content"] as? [[String: Any]] {
                text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            if index == history.count - 1, role == "user" {
                input = text
            } else if !text.isEmpty {
                rows.append(["role": role, "content": text])
            }
        }
        if input.isEmpty {
            input = rows.last?["content"] ?? ""
            if !rows.isEmpty { rows.removeLast() }
        }
        return (input, rows)
    }

    func probeRunsIfNeeded(force: Bool = false) async {
        if runsProbed && !force { return }
        runsProbed = true
        guard !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        let result = await client.fetchCapabilities(base: serverURL, token: token)
        gatewayCapabilities = result.capabilities
        if let error = result.capabilities.probeError { capabilitiesError = error }
        supportsRuns = result.supportsRuns
        supportsServerSessions = result.capabilities.sessionResources
    }

    private func runTurn(candidate: (entry: ModelEntry, endpoint: ChatEndpoint),
                         history: [[String: Any]],
                         conversationID: String,
                         messageID: String,
                         sessionID: String? = nil) async -> TurnOutcome {
        let split = Self.split(history: history)
        guard !split.input.isEmpty else { return .failed("没有可发送的内容") }
        let endpoint = candidate.endpoint
        // One key per attempt: retrying the POST replays the same run instead of
        // starting a second one.
        let idempotencyKey = "\(messageID)-\(UUID().uuidString)"
        var handle: RunHandle?
        var lastError: Error?
        var retried = false
        while handle == nil {
            if Task.isCancelled { return .cancelled }
            do {
                handle = try await client.submitRun(base: serverURL, token: endpoint.token,
                                                    model: endpoint.model,
                                                    provider: endpoint.provider,
                                                    sessionKey: endpoint.sessionKey,
                                                    input: split.input,
                                                    history: split.history,
                                                    idempotencyKey: idempotencyKey,
                                                    sessionID: sessionID,
                                                    reasoningEffort: endpoint.reasoningEffort,
                                                    temperature: endpoint.temperature,
                                                    maxTokens: endpoint.maxTokens)
            } catch is CancellationError {
                return .cancelled
            } catch {
                lastError = error
                if !retried, Self.isTransportDrop(error) || (error as? URLError) != nil {
                    retried = true
                    notice = "连接中断，正在重试"
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    continue
                }
                break
            }
        }
        guard let handle else {
            let error = lastError ?? HermesError.transport("请求失败")
            let verdict = Self.classify(error)
            recordHealth(candidate.entry, state: verdict.0, cooldown: verdict.1)
            return .retryable(Self.friendly(error))
        }
        setRunID(handle.runID, conversationID: conversationID, messageID: messageID)
        recordHealth(candidate.entry, state: "ok", cooldown: 0)
        let outcome = await watchRun(runID: handle.runID,
                                     conversationID: conversationID,
                                     messageID: messageID,
                                     resetText: false)
        if sessionID == nil {
            await bindServerSession(runID: handle.runID, conversationID: conversationID)
        } else {
            // The server may have retitled the session or moved its last-active time.
            await refreshServerSessions()
        }
        return outcome
    }

    /// A fresh conversation is keyed on the gateway by its session key; after
    /// the first run we learn the session id from the run status and bind it,
    /// so the transcript becomes visible to Telegram, CLI and the desktop app.
    private func bindServerSession(runID: String, conversationID: String) async {
        guard supportsServerSessions, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount),
              let index = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[index].serverSessionID == nil else { return }
        guard let status = try? await client.runStatus(base: serverURL, token: token, runID: runID),
              let newSessionID = status.sessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !newSessionID.isEmpty else { return }
        guard let freshIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[freshIndex].serverSessionID == nil else { return }
        conversations[freshIndex].serverSessionID = newSessionID
        persist()
        await refreshServerSessions()
    }

    /// Follows a run until it reaches a terminal state. Losing the stream is not a
    /// failure: the status is asked, and the stream reattached while it is running.
    private func watchRun(runID: String,
                          conversationID: String,
                          messageID: String,
                          resetText: Bool) async -> TurnOutcome {
        guard !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            return .failed("尚未连接 Hermes 服务器")
        }
        if resetText {
            // Replays start from the first retained event, so the text is rebuilt
            // from scratch instead of being appended twice.
            setText("", conversationID: conversationID, messageID: messageID)
        }
        var backoff: UInt64 = 1_000_000_000
        var statusFailures = 0
        while !Task.isCancelled {
            var buffer = ""
            var lastFlush = Date()
            let flushBuffer: () -> Void = {
                guard !buffer.isEmpty else { return }
                let pending = buffer
                buffer = ""
                lastFlush = Date()
                self.append(pending, to: conversationID, messageID: messageID)
            }
            do {
                for try await frame in client.runEvents(base: serverURL, token: token, runID: runID) {
                    lastActivity[conversationID] = Date()
                    switch frame.kind {
                    case let .delta(chunk):
                        buffer += chunk
                        if Date().timeIntervalSince(lastFlush) >= Self.flushInterval {
                            flushBuffer()
                        }
                    case let .interim(chunk):
                        buffer += chunk
                        if Date().timeIntervalSince(lastFlush) >= Self.flushInterval {
                            flushBuffer()
                        }
                    case let .usage(usage):
                        updateUsage(conversationID: conversationID,
                                    prompt: usage.prompt,
                                    completion: usage.completion,
                                    cacheRead: usage.cacheReadTokens,
                                    cacheWrite: usage.cacheWriteTokens)
                    case let .completed(output, usage, runtime):
                        flushBuffer()
                        return completeRun(output: output, usage: usage, runtime: runtime,
                                           conversationID: conversationID, messageID: messageID)
                    case let .failed(message, _):
                        flushBuffer()
                        return failRun(message, conversationID: conversationID, messageID: messageID)
                    case .cancelled:
                        flushBuffer()
                        return failRun("已停止", conversationID: conversationID, messageID: messageID)
                    case let .interrupted(message):
                        flushBuffer()
                        return failRun(message ?? "网关重启，运行已中断",
                                       conversationID: conversationID, messageID: messageID)
                    case let .toolStarted(event):
                        applyActivity(event, finished: false,
                                      conversationID: conversationID, messageID: messageID)
                    case let .toolCompleted(event):
                        applyActivity(event, finished: true,
                                      conversationID: conversationID, messageID: messageID)
                    case let .reasoning(text):
                        appendReasoning(text, conversationID: conversationID, messageID: messageID)
                    case let .approval(request):
                        setApproval(request, conversationID: conversationID, messageID: messageID)
                    case let .approvalResolved(requestID, _):
                        clearApproval(requestID: requestID,
                                      conversationID: conversationID, messageID: messageID)
                    case .truncated:
                        // Early deltas fell out of the replay window; the final text
                        // comes from the terminal event or the status anyway.
                        break
                    case .activity, .other:
                        break
                    }
                }
                flushBuffer()
            } catch is CancellationError {
                flushBuffer()
                return .cancelled
            } catch {
                flushBuffer()
                // Broken or closed stream: fall through and ask the gateway.
            }
            if Task.isCancelled { return .cancelled }
            do {
                let status = try await client.runStatus(base: serverURL, token: token, runID: runID)
                statusFailures = 0
                if status.terminal {
                    return apply(status, conversationID: conversationID, messageID: messageID)
                }
                // The stream may have been detached while the run paused on an approval
                // prompt; the status carries the request, so the card is restored here.
                if let approval = status.approval {
                    setApproval(approval, conversationID: conversationID, messageID: messageID)
                } else if status.status == "running" {
                    clearApproval(requestID: nil, conversationID: conversationID, messageID: messageID)
                }
                lastActivity[conversationID] = Date()
            } catch is CancellationError {
                return .cancelled
            } catch {
                statusFailures += 1
                if let hermes = error as? HermesError, case let .server(code, _) = hermes, code == 404 {
                    return failRun("找不到这次运行，请重新发送",
                                   conversationID: conversationID, messageID: messageID)
                }
                if statusFailures >= 4 {
                    return failRun("连接中断，无法获取运行状态",
                                   conversationID: conversationID, messageID: messageID)
                }
            }
            try? await Task.sleep(nanoseconds: backoff)
            backoff = min(backoff * 2, 15_000_000_000)
        }
        return .cancelled
    }

    private func apply(_ status: RunStatus,
                       conversationID: String,
                       messageID: String) -> TurnOutcome {
        switch status.status {
        case "completed":
            return completeRun(output: status.output ?? "", usage: status.usage, runtime: status.runtime,
                               conversationID: conversationID, messageID: messageID)
        case "cancelled":
            return failRun("已停止", conversationID: conversationID, messageID: messageID)
        case "interrupted":
            return failRun(status.error ?? "网关重启，运行已中断",
                           conversationID: conversationID, messageID: messageID)
        default:
            return failRun(status.error ?? "运行失败", conversationID: conversationID, messageID: messageID)
        }
    }

    private func completeRun(output: String, usage: RunUsage?, runtime: RunRuntime?,
                             conversationID: String, messageID: String) -> TurnOutcome {
        commitStreamingText(conversationID: conversationID, messageID: messageID)
        if let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
           let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }) {
            // The terminal output is authoritative: it also repairs any delta lost
            // while the stream was detached.
            if !output.isEmpty {
                conversations[conversationIndex].messages[messageIndex].text = output
            }
            conversations[conversationIndex].messages[messageIndex].runID = nil
            conversations[conversationIndex].messages[messageIndex].approval = nil
            closeOpenSteps(conversationIndex: conversationIndex, messageIndex: messageIndex, failed: false)
            if let model = runtime?.model, !model.isEmpty {
                conversations[conversationIndex].messages[messageIndex].servedModel = model
            }
            conversations[conversationIndex].updatedAt = Date()
        }
        if let usage {
            updateUsage(conversationID: conversationID,
                        prompt: usage.prompt,
                        completion: usage.completion,
                        cacheRead: usage.cacheReadTokens,
                        cacheWrite: usage.cacheWriteTokens)
        }
        lastActivity[conversationID] = Date()
        persist()
        return .answered
    }

    private func failRun(_ message: String,
                         conversationID: String,
                         messageID: String) -> TurnOutcome {
        commitStreamingText(conversationID: conversationID, messageID: messageID)
        if let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
           let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }) {
            conversations[conversationIndex].messages[messageIndex].runID = nil
            conversations[conversationIndex].messages[messageIndex].approval = nil
            closeOpenSteps(conversationIndex: conversationIndex, messageIndex: messageIndex,
                           failed: message != "已停止")
        }
        persist()
        return .failed(message)
    }

    /// No event will arrive for a step that was still running when the turn ended,
    /// so close it here; otherwise the window would look live forever.
    private func closeOpenSteps(conversationIndex: Int, messageIndex: Int, failed: Bool) {
        guard var steps = conversations[conversationIndex].messages[messageIndex].activity,
              steps.contains(where: { $0.state == .running }) else { return }
        for index in steps.indices where steps[index].state == .running {
            steps[index].state = failed ? .failed : .done
            if steps[index].duration == nil, let started = steps[index].startedAt {
                steps[index].duration = max(0, Date().timeIntervalSince(started))
            }
        }
        conversations[conversationIndex].messages[messageIndex].activity = steps
    }

    /// Reattaches runs that were still on the gateway when the app was suspended or
    /// killed. The answer is rebuilt from the replay, so nothing is lost.
    private func resumePendingRuns() {
        for conversation in conversations {
            guard let pending = conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil }),
                  let runID = pending.runID,
                  tasks[conversation.id] == nil else { continue }
            streaming.insert(conversation.id)
            lastActivity[conversation.id] = Date()
            let conversationID = conversation.id
            let messageID = pending.id
            tasks[conversationID] = Task { [weak self] in
                guard let self else { return }
                let outcome = await self.watchRun(runID: runID,
                                                  conversationID: conversationID,
                                                  messageID: messageID,
                                                  resetText: true)
                switch outcome {
                case .answered:
                    self.finish(conversationID: conversationID, messageID: messageID, failure: nil)
                case let .failed(message):
                    self.finish(conversationID: conversationID, messageID: messageID, failure: message)
                case .cancelled, .retryable:
                    break
                }
            }
        }
    }

    /// After returning to the foreground an approval prompt may have been raised while
    /// the stream was suspended. Ask the status once and restore the card.
    private func refreshPendingApprovals() {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        let base = serverURL
        for conversation in conversations {
            guard let pending = conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil }),
                  let runID = pending.runID else { continue }
            let conversationID = conversation.id
            let messageID = pending.id
            Task { [weak self] in
                guard let self,
                      let status = try? await self.client.runStatus(base: base, token: token, runID: runID) else { return }
                if let approval = status.approval {
                    self.setApproval(approval, conversationID: conversationID, messageID: messageID)
                } else if status.status == "running" {
                    self.clearApproval(requestID: nil, conversationID: conversationID, messageID: messageID)
                }
            }
        }
    }

    private func setApproval(_ request: ApprovalRequest, conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        guard conversations[conversationIndex].messages[messageIndex].approval != request else { return }
        conversations[conversationIndex].messages[messageIndex].approval = request
        conversations[conversationIndex].updatedAt = Date()
        lastActivity[conversationID] = Date()
        persist()
        let command = request.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = command.isEmpty ? "有操作等待你的授权" : "等待授权：\(String(command.prefix(90)))"
        postTurnNotification(backendID: activeBackendID,
                             backendName: activeBackend?.name,
                             conversationID: conversationID,
                             messageID: messageID,
                             runID: conversations[conversationIndex].messages[messageIndex].runID,
                             body: body,
                             approval: true,
                             approvalID: request.id)
    }

    /// Clears the pending approval. With a request id, only that exact request is
    /// cleared, so a late event for an older prompt cannot wipe a newer one.
    private func clearApproval(requestID: String?, conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }),
              let current = conversations[conversationIndex].messages[messageIndex].approval
        else { return }
        if let requestID, let currentID = current.requestID, requestID != currentID { return }
        conversations[conversationIndex].messages[messageIndex].approval = nil
        persist()
    }

    /// Answers an approval prompt of a run. The card is cleared on success; a 409
    /// means another surface (or the timeout) already resolved it.
    func respondApproval(conversationID: String, messageID: String, choice: String) {
        guard !approvalSubmitting.contains(messageID),
              let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }),
              let request = conversations[conversationIndex].messages[messageIndex].approval,
              let runID = conversations[conversationIndex].messages[messageIndex].runID,
              !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        approvalSubmitting.insert(messageID)
        let base = serverURL
        let requestID = request.requestID
        Task { [weak self] in
            guard let self else { return }
            defer { self.approvalSubmitting.remove(messageID) }
            do {
                try await self.client.runApproval(base: base, token: token, runID: runID,
                                                  choice: choice, requestID: requestID,
                                                  executionGeneration: request.executionGeneration)
                self.clearApproval(requestID: requestID, conversationID: conversationID, messageID: messageID)
                self.notice = Self.approvalNotice(choice)
            } catch {
                if let hermes = error as? HermesError, case let .server(status, _) = hermes, status == 409 {
                    self.clearApproval(requestID: requestID, conversationID: conversationID, messageID: messageID)
                    self.notice = "这次授权已被处理或已超时"
                } else {
                    self.notice = "提交授权失败：\(Self.friendly(error))"
                }
            }
        }
    }

    private static func approvalNotice(_ choice: String) -> String {
        switch choice {
        case "once", "approve": return "已允许本次执行"
        case "session": return "已允许本次会话内执行"
        case "always": return "已设为始终允许"
        case "deny": return "已拒绝执行"
        default: return "已回应授权"
        }
    }

    /// Whether the conversation has a run on the gateway that can accept steer input.
    func hasActiveRun(_ conversationID: String) -> Bool {
        guard let conversation = conversations.first(where: { $0.id == conversationID }) else { return false }
        return conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil })?.runID != nil
    }

    /// Injects guidance into the running turn. Returns nil on success, else the text
    /// to show in the steer sheet.
    func steer(conversationID: String, text: String) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "请输入要插入的指令" }
        guard let conversation = conversations.first(where: { $0.id == conversationID }),
              let runID = conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil })?.runID,
              !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            return "当前没有正在运行的回合"
        }
        do {
            try await client.runSteer(base: serverURL, token: token, runID: runID, input: trimmed)
            recordSteer(trimmed, conversationID: conversationID, runID: runID)
            notice = "已插入指令，模型会在下一步看到"
            return nil
        } catch {
            if let hermes = error as? HermesError, case let .server(status, _) = hermes, status == 409 {
                return "当前回合已不接受指令（可能已结束）"
            }
            return Self.friendly(error)
        }
    }

    /// Keeps a visible trace of what was injected into the running turn.
    private func recordSteer(_ text: String, conversationID: String, runID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: {
                  $0.role == .assistant && $0.runID == runID
              })
        else { return }
        var steers = conversations[conversationIndex].messages[messageIndex].steers ?? []
        steers.append(text)
        conversations[conversationIndex].messages[messageIndex].steers = steers
        conversations[conversationIndex].updatedAt = Date()
        persist()
    }

    /// Records one tool step of the current turn, keyed by its call id so a replay
    /// after reattach updates the same row instead of adding a duplicate.
    private func applyActivity(_ event: ToolActivityEvent, finished: Bool,
                               conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        var steps = conversations[conversationIndex].messages[messageIndex].activity ?? []
        let key = event.callID ?? "\(event.tool)-\(steps.count)"
        if let index = steps.firstIndex(where: { $0.id == key }) {
            if let preview = event.preview, !preview.isEmpty { steps[index].preview = preview }
            if let args = event.arguments, !args.isEmpty { steps[index].arguments = args }
            if let out = event.output, !out.isEmpty { steps[index].output = out }
            if finished {
                steps[index].state = event.failed ? .failed : .done
                if let duration = event.duration, duration > 0 {
                    steps[index].duration = duration
                } else if let started = steps[index].startedAt {
                    // Gateway reported no duration (0 = unmeasured): use local elapsed.
                    steps[index].duration = max(0, Date().timeIntervalSince(started))
                } else {
                    steps[index].duration = nil
                }
            } else if let duration = event.duration, duration > 0 {
                steps[index].duration = duration
            }
        } else {
            let step = TurnActivity(id: key, tool: event.tool,
                                    preview: event.preview ?? "",
                                    state: finished ? (event.failed ? .failed : .done) : .running,
                                    duration: (event.duration ?? 0) > 0 ? event.duration : nil,
                                    startedAt: Date(),
                                    arguments: event.arguments,
                                    output: event.output)
            steps.append(step)
        }
        conversations[conversationIndex].messages[messageIndex].activity = steps
        conversations[conversationIndex].updatedAt = Date()
    }

    private func appendReasoning(_ chunk: String, conversationID: String, messageID: String) {
        let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        let existing = conversations[conversationIndex].messages[messageIndex].reasoning ?? ""
        if existing.isEmpty {
            conversations[conversationIndex].messages[messageIndex].reasoning = chunk
        } else if chunk.hasPrefix(existing) {
            // Gateway sent a cumulative reasoning snapshot instead of a delta.
            conversations[conversationIndex].messages[messageIndex].reasoning = chunk
        } else if !existing.hasSuffix(chunk) {
            conversations[conversationIndex].messages[messageIndex].reasoning = existing + chunk
        }
        conversations[conversationIndex].updatedAt = Date()
    }

    private func setRunID(_ runID: String, conversationID: String, messageID: String) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        conversations[conversationIndex].messages[messageIndex].runID = runID
        lastActivity[conversationID] = Date()
        persist()
    }

    private func setText(_ text: String, conversationID: String, messageID: String) {
        streamingText.removeValue(forKey: messageID)
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        conversations[conversationIndex].messages[messageIndex].text = text
        conversations[conversationIndex].updatedAt = Date()
        lastActivity[conversationID] = Date()
    }

    // MARK: - Model health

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

    /// Maps a failure to the health state used for failover ordering.
    private static func classify(_ error: Error) -> (String, TimeInterval) {
        if let hermes = error as? HermesError, case let .server(status, _) = hermes {
            if status == 429 { return ("limited", 600) }
            if status == 401 || status == 403 { return ("unauth", 3600) }
            return ("failed", 300)
        }
        return ("failed", 300)
    }

    /// One short Chinese sentence the bubble can show, instead of a raw dump.
    static func friendly(_ error: Error) -> String {
        if let hermes = error as? HermesError {
            switch hermes {
            case .badURL:
                return "API 地址格式不正确"
            case let .server(status, message):
                if status == 401 || status == 403 {
                    return "密钥无效或没有权限，请到设置里更新"
                }
                if status == 429 {
                    return "该模型额度或频率受限，稍后再试"
                }
                if status >= 500 {
                    return "服务器暂时不可用（\(status)），请稍后重试"
                }
                let detail = message.isEmpty ? "" : "：\(String(message.prefix(80)))"
                return "请求被拒绝（\(status)）\(detail)"
            case let .transport(message):
                return message
            }
        }
        return HermesClient.describe(error)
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
            stopInactiveBackendPoller()
            handOffToBackground()
            beginBackgroundWork()
            startLiveActivitiesForRunningTurns()
        case .active:
            endBackgroundWork()
            BackgroundTurnRunner.shared.cancelRunWatches()
            resumePendingRuns()
            resumeInterruptedTurns()
            refreshPendingApprovals()
            startInactiveBackendPoller()
            consumePendingShareIfNeeded()
        default:
            break
        }
    }

    private func backendDisplayName(for backendID: String) -> String {
        if let name = backends.first(where: { $0.id == backendID })?.name, !name.isEmpty {
            return name
        }
        if backendID == activeBackendID, !serverURL.isEmpty {
            return BackendStore.defaultName(for: serverURL)
        }
        return "Hermes"
    }

    private func postTurnNotification(backendID: String,
                                      backendName: String?,
                                      conversationID: String,
                                      messageID: String,
                                      runID: String?,
                                      body: String,
                                      approval: Bool = false,
                                      approvalID: String? = nil) {
        let key: String
        if approval {
            key = "approval:\(backendID):\(approvalID ?? messageID)"
        } else {
            key = "done:\(backendID):\(runID ?? messageID)"
        }
        guard Persistence.recordNotifiedKey(key) else { return }
        let resolvedName = (backendName?.isEmpty == false) ? backendName! : backendDisplayName(for: backendID)
        let title = LocalNotifications.title(serverName: resolvedName, approval: approval)
        var userInfo: [AnyHashable: Any] = [
            "backend_id": backendID,
            "conversation_id": conversationID,
            "message_id": messageID
        ]
        if let runID, !runID.isEmpty { userInfo["run_id"] = runID }
        let isMuted = conversations.first(where: { $0.id == conversationID })?.isMuted ?? false
        if approval {
            if !isMuted {
                LocalNotifications.post(title: title, body: body, identifier: key, userInfo: userInfo, bypassCompletionToggle: true)
            }
        } else {
            LocalNotifications.postCompletion(
                conversationID: conversationID,
                serverName: resolvedName,
                body: body,
                userInfo: userInfo,
                runID: runID,
                muted: isMuted
            )
            LiveActivityManager.shared.finish(conversationID: conversationID, failed: false)
        }
    }

    /// Routes a tapped local notification to the matching server and conversation,
    /// unarchiving the chat if needed and signalling `RootView` to dismiss overlays.
    func openFromNotification(userInfo: [AnyHashable: Any]) {
        let backendID = userInfo["backend_id"] as? String
        let conversationID = userInfo["conversation_id"] as? String
        let messageID = userInfo["message_id"] as? String
        openFromNotification(backendID: backendID, conversationID: conversationID, messageID: messageID)
    }

    func openFromNotification(backendID: String?, conversationID: String?, messageID: String?) {
        if let backendID, !backendID.isEmpty, backendID != activeBackendID {
            guard backends.contains(where: { $0.id == backendID }) else {
                notice = "通知对应的服务器已被移除"
                return
            }
            switchBackend(backendID)
        }
        if let conversationID, !conversationID.isEmpty {
            if let idx = conversations.firstIndex(where: { $0.id == conversationID }) {
                if conversations[idx].archived {
                    conversations[idx].archived = false
                    persist()
                }
                selectedID = conversationID
            } else {
                notice = "通知对应的对话已不存在"
            }
        }
        _ = messageID
        notificationRouteNonce &+= 1
    }

    /// Hands running turns across the active and inactive servers to background
    /// URLSession tasks (capped at 2 per server, 6 globally).
    private func handOffToBackground() {
        guard !Self.isDemoMode else { return }
        let activeName = backendDisplayName(for: activeBackendID)
        var globalWatched = 0
        var activeWatched = 0

        for id in streaming {
            guard let index = conversations.firstIndex(where: { $0.id == id }) else { continue }
            if let pending = conversations[index].messages.last(where: { $0.role == .assistant && $0.runID != nil }),
               let runID = pending.runID,
               activeWatched < 2, globalWatched < 6,
               let token = Keychain.value(account: serverTokenAccount),
               let request = client.runWatchRequest(base: serverURL, token: token, runID: runID),
               BackgroundTurnRunner.shared.watch(request: request,
                                                 conversationID: id,
                                                 messageID: pending.id,
                                                 model: model(for: conversations[index])?.model ?? "",
                                                 runID: runID,
                                                 backendID: activeBackendID,
                                                 backendName: activeName) {
                activeWatched += 1
                globalWatched += 1
                notice = "已转到后台继续生成，完成后会通知"
                continue
            }
            // A turn that has not received its run id yet cannot be handed to a
            // background task safely: replaying it as a non-streaming chat
            // completion creates a second user turn on the gateway and dies with a
            // Cloudflare 524 on long answers. Let the foreground stream fail and
            // leave a manual retry instead of silently resubmitting.
        }

        // Also register background watches for pending runs on inactive servers.
        for backend in backends where backend.id != activeBackendID {
            guard globalWatched < 6 else { break }
            guard !backend.url.isEmpty,
                  let token = Keychain.value(account: BackendStore.tokenAccount(for: backend.id)),
                  let state = try? Persistence.load(backendID: backend.id) else { continue }
            var perServer = 0
            for conversation in state.conversations {
                guard perServer < 2, globalWatched < 6 else { break }
                guard let pending = conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil }),
                      let runID = pending.runID,
                      let request = client.runWatchRequest(base: backend.url, token: token, runID: runID) else { continue }
                if BackgroundTurnRunner.shared.watch(request: request,
                                                     conversationID: conversation.id,
                                                     messageID: pending.id,
                                                     model: pending.servedModel ?? "",
                                                     runID: runID,
                                                     backendID: backend.id,
                                                     backendName: backend.name) {
                    perServer += 1
                    globalWatched += 1
                }
            }
        }
    }

    /// Bounded foreground poller for inactive servers: checks pending runs every 15s
    /// (backing off to 60s after 3 consecutive failures), max 2 runs per server and
    /// max 3 concurrent requests globally.
    private func startInactiveBackendPoller() {
        guard !Self.isDemoMode, backends.count > 1 else {
            stopInactiveBackendPoller()
            return
        }
        guard inactivePollerTask == nil else { return }
        inactivePollerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.pollInactiveBackendsOnce()
            }
        }
    }

    private func stopInactiveBackendPoller() {
        inactivePollerTask?.cancel()
        inactivePollerTask = nil
    }

    private func pollInactiveBackendsOnce() async {
        let now = Date()
        let inactive = backends.filter { $0.id != activeBackendID }
        guard !inactive.isEmpty else { return }

        struct Target {
            let backend: Backend
            let token: String
            let conversationID: String
            let messageID: String
            let runID: String
        }

        var targets: [Target] = []
        for backend in inactive {
            if let nextAllowed = inactiveBackendNextPoll[backend.id], now < nextAllowed { continue }
            guard !backend.url.isEmpty,
                  let token = Keychain.value(account: BackendStore.tokenAccount(for: backend.id)),
                  let state = try? Persistence.load(backendID: backend.id) else { continue }
            var added = 0
            for conversation in state.conversations {
                guard added < 2 else { break }
                guard let pending = conversation.messages.last(where: { $0.role == .assistant && $0.runID != nil }),
                      let runID = pending.runID else { continue }
                targets.append(Target(backend: backend,
                                      token: token,
                                      conversationID: conversation.id,
                                      messageID: pending.id,
                                      runID: runID))
                added += 1
            }
        }
        guard !targets.isEmpty else { return }

        let client = self.client
        var index = 0
        await withTaskGroup(of: (Target, Result<RunStatus, Error>).self) { group in
            let maxConcurrent = min(3, targets.count)
            for _ in 0..<maxConcurrent {
                let target = targets[index]
                index += 1
                group.addTask {
                    do {
                        let status = try await client.runStatus(base: target.backend.url,
                                                                token: target.token,
                                                                runID: target.runID)
                        return (target, .success(status))
                    } catch {
                        return (target, .failure(error))
                    }
                }
            }
            for await (target, result) in group {
                switch result {
                case let .success(status):
                    inactiveBackendFailures[target.backend.id] = 0
                    inactiveBackendNextPoll[target.backend.id] = nil
                    handleInactivePollStatus(target: target.backend,
                                             conversationID: target.conversationID,
                                             messageID: target.messageID,
                                             runID: target.runID,
                                             status: status)
                case .failure:
                    let count = (inactiveBackendFailures[target.backend.id] ?? 0) + 1
                    inactiveBackendFailures[target.backend.id] = count
                    if count >= 3 {
                        inactiveBackendNextPoll[target.backend.id] = Date().addingTimeInterval(60)
                    }
                }
                if index < targets.count {
                    let next = targets[index]
                    index += 1
                    group.addTask {
                        do {
                            let status = try await client.runStatus(base: next.backend.url,
                                                                    token: next.token,
                                                                    runID: next.runID)
                            return (next, .success(status))
                        } catch {
                            return (next, .failure(error))
                        }
                    }
                }
            }
        }
    }

    private func handleInactivePollStatus(target backend: Backend,
                                          conversationID: String,
                                          messageID: String,
                                          runID: String,
                                          status: RunStatus) {
        // Race guard: if the user switched to this backend while polling, let active watcher handle it.
        guard backend.id != activeBackendID else { return }
        if status.terminal {
            var info: [AnyHashable: Any] = [
                "backend_id": backend.id,
                "backend_name": backend.name,
                "conversation": conversationID,
                "message": messageID,
                "run": runID,
                "notify": "1"
            ]
            if let output = status.output, !output.isEmpty { info["text"] = output }
            if let model = status.runtime?.model, !model.isEmpty { info["model"] = model }
            if let usage = status.usage {
                info["prompt"] = String(usage.prompt)
                info["completion"] = String(usage.completion)
            }
            switch status.status {
            case "completed": break
            case "cancelled": info["failure"] = "已停止"
            case "interrupted": info["failure"] = status.error ?? "网关重启，运行已中断"
            default: info["failure"] = status.error ?? "运行失败"
            }
            applyBackgroundTurnToInactiveBackend(backendID: backend.id, backendName: backend.name, info: info)
            if UIApplication.shared.applicationState == .active {
                let shortName = LocalNotifications.truncatedServerName(backend.name)
                notice = info["failure"] != nil ? "「\(shortName)」有任务失败" : "「\(shortName)」有回复已完成"
            }
        } else if let approval = status.approval {
            if var state = try? Persistence.load(backendID: backend.id),
               let cIdx = state.conversations.firstIndex(where: { $0.id == conversationID }),
               let mIdx = state.conversations[cIdx].messages.firstIndex(where: { $0.id == messageID }),
               state.conversations[cIdx].messages[mIdx].approval != approval {
                state.conversations[cIdx].messages[mIdx].approval = approval
                try? Persistence.save(state, backendID: backend.id)
                let cmd = approval.command.trimmingCharacters(in: .whitespacesAndNewlines)
                let body = cmd.isEmpty ? "有操作等待你的授权" : "等待授权：\(String(cmd.prefix(90)))"
                postTurnNotification(backendID: backend.id,
                                     backendName: backend.name,
                                     conversationID: conversationID,
                                     messageID: messageID,
                                     runID: runID,
                                     body: body,
                                     approval: true,
                                     approvalID: approval.id)
                if UIApplication.shared.applicationState == .active {
                    let shortName = LocalNotifications.truncatedServerName(backend.name)
                    notice = "「\(shortName)」有操作等待授权"
                }
            }
        }
    }

    /// Called when a background upload or run download finishes, possibly after app
    /// relaunch or for a non-active server.
    private func applyBackgroundTurn(_ info: [AnyHashable: Any]) {
        guard let conversationID = info["conversation"] as? String else { return }
        let rawBackendID = (info["backend_id"] as? String) ?? ""
        let targetBackendID = rawBackendID.isEmpty ? activeBackendID : rawBackendID
        let rawBackendName = (info["backend_name"] as? String) ?? ""
        let targetBackendName = rawBackendName.isEmpty ? backendDisplayName(for: targetBackendID) : rawBackendName

        if targetBackendID != activeBackendID {
            applyBackgroundTurnToInactiveBackend(backendID: targetBackendID,
                                                 backendName: targetBackendName,
                                                 info: info)
            return
        }

        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let text = (info["text"] as? String) ?? ""
        let failure = info["failure"] as? String
        let messageID = (info["message"] as? String) ?? ""
        let runID = info["run"] as? String
        let shouldNotify = (info["notify"] as? String) != "0"

        if runID != nil {
            commitStreamingText(conversationID: conversationID, messageID: messageID)
            guard let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == messageID }),
                  conversations[index].messages[messageIndex].runID != nil else { return }
            let pending = (info["pending"] as? String) == "1"
            if !text.isEmpty {
                conversations[index].messages[messageIndex].text = text
            }
            if let model = info["model"] as? String, !model.isEmpty {
                conversations[index].messages[messageIndex].servedModel = model
            }
            if let prompt = Int((info["prompt"] as? String) ?? ""),
               let completion = Int((info["completion"] as? String) ?? "") {
                conversations[index].promptTokens = prompt
                conversations[index].completionTokens = completion
            }
            if !pending {
                conversations[index].messages[messageIndex].runID = nil
                conversations[index].messages[messageIndex].approval = nil
                closeOpenSteps(conversationIndex: index, messageIndex: messageIndex, failed: failure != nil)
                if let failure {
                    conversations[index].messages[messageIndex].failed = true
                    conversations[index].messages[messageIndex].failureReason = failure
                    lastError = failure
                } else if conversations[index].messages[messageIndex].text.isEmpty {
                    conversations[index].messages[messageIndex].failed = true
                    conversations[index].messages[messageIndex].failureReason = "模型没有返回内容"
                }
                if conversations[index].messages.last?.id == messageID {
                    streaming.remove(conversationID)
                    lastActivity[conversationID] = nil
                    tasks[conversationID]?.cancel()
                    tasks[conversationID] = nil
                }
                if shouldNotify {
                    let body = failure.map { "回复失败：\($0)" }
                        ?? Self.notificationPreview(conversations[index].messages[messageIndex].text)
                    postTurnNotification(backendID: targetBackendID,
                                         backendName: targetBackendName,
                                         conversationID: conversationID,
                                         messageID: messageID,
                                         runID: runID,
                                         body: body)
                }
            }
            conversations[index].updatedAt = Date()
            persist()
            return
        }
        guard !text.isEmpty || failure != nil else { return }
        var message = ChatMessage(role: .assistant, text: text)
        message.servedModel = info["model"] as? String
        if let failure {
            message.failed = true
            message.failureReason = failure
            lastError = failure
        }
        conversations[index].messages.append(message)
        conversations[index].updatedAt = Date()
        persist()
        if shouldNotify {
            let body = failure.map { "回复失败：\($0)" } ?? Self.notificationPreview(text)
            postTurnNotification(backendID: targetBackendID,
                                 backendName: targetBackendName,
                                 conversationID: conversationID,
                                 messageID: message.id,
                                 runID: nil,
                                 body: body)
        }
    }

    private func applyBackgroundTurnToInactiveBackend(backendID: String,
                                                      backendName: String,
                                                      info: [AnyHashable: Any]) {
        guard let conversationID = info["conversation"] as? String else { return }
        let text = (info["text"] as? String) ?? ""
        let failure = info["failure"] as? String
        let messageID = (info["message"] as? String) ?? ""
        let runID = info["run"] as? String
        let pending = (info["pending"] as? String) == "1"
        let shouldNotify = (info["notify"] as? String) != "0"
        let prompt = Int((info["prompt"] as? String) ?? "")
        let completion = Int((info["completion"] as? String) ?? "")
        let model = info["model"] as? String

        let item = PendingTurnResult(conversationID: conversationID,
                                     messageID: messageID,
                                     text: text.isEmpty ? nil : text,
                                     failure: failure,
                                     model: model,
                                     promptTokens: prompt,
                                     completionTokens: completion,
                                     isRun: runID != nil,
                                     pending: pending)

        var wroteDisk = false
        if var state = try? Persistence.load(backendID: backendID) {
            if Self.applyPendingResult(item, to: &state.conversations) {
                if (try? Persistence.save(state, backendID: backendID)) != nil {
                    wroteDisk = true
                }
            } else {
                // Conversation or run no longer exists on disk; treat as handled.
                wroteDisk = true
            }
        }
        if !wroteDisk {
            Persistence.savePendingResult(item, backendID: backendID)
        }

        if shouldNotify && !pending {
            let body = failure.map { "回复失败：\($0)" } ?? Self.notificationPreview(text)
            postTurnNotification(backendID: backendID,
                                 backendName: backendName,
                                 conversationID: conversationID,
                                 messageID: messageID,
                                 runID: runID,
                                 body: body)
        }
    }

    private static func notificationPreview(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "回复已完成" : String(trimmed.prefix(140))
    }

    @discardableResult
    private static func applyPendingResult(_ item: PendingTurnResult,
                                           to conversations: inout [Conversation]) -> Bool {
        guard let cIdx = conversations.firstIndex(where: { $0.id == item.conversationID }) else { return false }
        if item.isRun {
            guard let mIdx = conversations[cIdx].messages.firstIndex(where: { $0.id == item.messageID }),
                  conversations[cIdx].messages[mIdx].runID != nil else { return false }
            if let text = item.text, !text.isEmpty {
                conversations[cIdx].messages[mIdx].text = text
            }
            if let model = item.model, !model.isEmpty {
                conversations[cIdx].messages[mIdx].servedModel = model
            }
            if let p = item.promptTokens, let c = item.completionTokens {
                conversations[cIdx].promptTokens = p
                conversations[cIdx].completionTokens = c
            }
            if !item.pending {
                conversations[cIdx].messages[mIdx].runID = nil
                conversations[cIdx].messages[mIdx].approval = nil
                if let failure = item.failure {
                    conversations[cIdx].messages[mIdx].failed = true
                    conversations[cIdx].messages[mIdx].failureReason = failure
                } else if conversations[cIdx].messages[mIdx].text.isEmpty {
                    conversations[cIdx].messages[mIdx].failed = true
                    conversations[cIdx].messages[mIdx].failureReason = "模型没有返回内容"
                }
            }
            conversations[cIdx].updatedAt = Date()
            return true
        }
        guard (item.text?.isEmpty == false) || item.failure != nil else { return false }
        var msg = ChatMessage(role: .assistant, text: item.text ?? "")
        msg.servedModel = item.model
        if let failure = item.failure {
            msg.failed = true
            msg.failureReason = failure
        }
        conversations[cIdx].messages.append(msg)
        conversations[cIdx].updatedAt = Date()
        return true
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
        // A live turn can legitimately wait ~100 s for its first token (same
        // threshold as the stream watchdog). 8 s here cancelled healthy turns on
        // every quick app switch and replayed them upstream.
        let stale = streaming.filter { id in
            guard let last = lastActivity[id] else { return true }
            return Date().timeIntervalSince(last) > 100
        }
        for id in stale {
            guard let conversation = conversations.first(where: { $0.id == id }) else { continue }
            // A run on the gateway outlives the app; the run watcher reattaches on
            // its own, so a silent stretch here is not a dead turn.
            if conversation.messages.contains(where: { $0.role == .assistant && $0.runID != nil }) {
                continue
            }
            // Never resubmit automatically: the gateway may already have accepted
            // (or finished) the original turn, so a silent replay would append a
            // second user message and burn tokens twice. Leave the turn failed
            // with a manual retry instead.
            let partial = conversation.messages.last.map { $0.role == .assistant && !displayText(for: $0).isEmpty } ?? false
            cancelStream(id)
            if partial {
                markLastAssistantFailed(id)
            } else if let index = conversations.firstIndex(where: { $0.id == id }) {
                // cancelStream removes an empty assistant bubble; keep a failed
                // placeholder so the chat shows "连接已中断" and the retry button.
                conversations[index].messages.append({
                    var message = ChatMessage(role: .assistant, text: "")
                    message.failed = true
                    message.failureReason = "连接已中断"
                    return message
                }())
                persist()
            }
            notice = "连接已中断，可点重试"
        }
    }

    private func markLastAssistantFailed(_ conversationID: String) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let last = conversations[index].messages.indices.last,
              conversations[index].messages[last].role == .assistant else { return }
        conversations[index].messages[last].failed = true
        conversations[index].messages[last].failureReason = "连接已中断"
        persist()
    }

    func stopStreaming(_ conversationID: String) {
        cancelStream(conversationID)
    }

    private func cancelStream(_ conversationID: String) {
        // A run keeps going on the gateway when the local stream stops, so stop it
        // there too; otherwise the server would keep generating a discarded turn.
        if let index = conversations.firstIndex(where: { $0.id == conversationID }),
           let runID = conversations[index].messages.last(where: { $0.role == .assistant && $0.runID != nil })?.runID,
           !serverURL.isEmpty,
           let token = Keychain.value(account: serverTokenAccount) {
            let base = serverURL
            Task { [weak self] in
                await self?.client.stopRun(base: base, token: token, runID: runID)
            }
        }
        tasks[conversationID]?.cancel()
        tasks[conversationID] = nil
        streaming.remove(conversationID)
        if let index = conversations.firstIndex(where: { $0.id == conversationID }) {
            // Flush any buffered deltas before inspecting partial text or removing empty replies.
            for message in conversations[index].messages where streamingText[message.id] != nil {
                commitStreamingText(conversationID: conversationID, messageID: message.id)
            }
            // The run was told to stop; a late background delivery for it must not
            // mark the message failed or reattach the watcher.
            for messageIndex in conversations[index].messages.indices {
                closeOpenSteps(conversationIndex: index, messageIndex: messageIndex, failed: false)
                conversations[index].messages[messageIndex].runID = nil
                conversations[index].messages[messageIndex].approval = nil
            }
            conversations[index].messages.removeAll { $0.role == .assistant && $0.text.isEmpty }
            // A stopped answer keeps its partial text, but it should read as
            // "已停止" rather than look like a complete reply.
            if let last = conversations[index].messages.indices.last,
               conversations[index].messages[last].role == .assistant,
               !conversations[index].messages[last].text.isEmpty {
                conversations[index].messages[last].failed = true
                conversations[index].messages[last].failureReason = "已停止"
            }
        }
        persist()
    }

    private func append(_ chunk: String, to conversationID: String, messageID: String) {
        guard !chunk.isEmpty else { return }
        streamingText[messageID, default: ""] += chunk
        lastActivity[conversationID] = Date()
    }

    private func commitStreamingText(conversationID: String, messageID: String) {
        guard let buffered = streamingText.removeValue(forKey: messageID), !buffered.isEmpty else { return }
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        conversations[conversationIndex].messages[messageIndex].text += buffered
        conversations[conversationIndex].updatedAt = Date()
    }

    private func updateUsage(conversationID: String,
                             prompt: Int,
                             completion: Int,
                             cacheRead: Int? = nil,
                             cacheWrite: Int? = nil) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].promptTokens = prompt
        conversations[index].completionTokens = completion
        if let cacheRead { conversations[index].cacheReadTokens = cacheRead }
        if let cacheWrite { conversations[index].cacheWriteTokens = cacheWrite }
    }

    private func finish(conversationID: String, messageID: String, failure: String?) {
        commitStreamingText(conversationID: conversationID, messageID: messageID)
        // A background watcher (or a stop) may already have closed this turn; a late
        // foreground task must not clear the flags of a newer turn in this chat.
        guard streaming.contains(conversationID) else {
            persist()
            return
        }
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
        conversations[conversationIndex].messages[messageIndex].approval = nil
        if let failure {
            // The reason lives beside the text, never inside it: the next request
            // must not replay "发送失败：…" as if the model had said it.
            conversations[conversationIndex].messages[messageIndex].failed = true
            conversations[conversationIndex].messages[messageIndex].failureReason = failure
            lastError = failure
        } else if text.isEmpty {
            conversations[conversationIndex].messages[messageIndex].failed = true
            conversations[conversationIndex].messages[messageIndex].failureReason = "模型没有返回内容"
        }
        conversations[conversationIndex].updatedAt = Date()
        persist()

        // If the user left the app while a turn was running, tell them it ended.
        let body: String
        if let failure {
            body = "生成失败：\(failure)"
        } else {
            body = Self.notificationPreview(text)
        }
        postTurnNotification(backendID: activeBackendID,
                             backendName: activeBackend?.name,
                             conversationID: conversationID,
                             messageID: messageID,
                             runID: nil,
                             body: body)
    }

    private func endpoint(for entry: ModelEntry, conversation: Conversation) -> ChatEndpoint? {
        let effort = conversation.reasoningEffort
        let temp = conversation.temperature
        let maxTok = conversation.maxTokens
        if let base = entry.baseURL {
            guard let account = entry.keychainAccount,
                  let token = Keychain.value(account: account),
                  let url = HermesClient.chatURL(base: base) else { return nil }
            return ChatEndpoint(url: url, token: token, provider: nil,
                                model: entry.model,
                                sessionKey: conversation.sessionKey(for: entry.id),
                                reasoningEffort: effort,
                                temperature: temp,
                                maxTokens: maxTok)
        }
        guard let token = Keychain.value(account: serverTokenAccount),
              let url = HermesClient.chatURL(base: serverURL) else { return nil }
        return ChatEndpoint(url: url, token: token, provider: entry.provider,
                            model: entry.model,
                            sessionKey: conversation.sessionKey(for: entry.id),
                            reasoningEffort: effort,
                            temperature: temp,
                            maxTokens: maxTok)
    }

    private func payloadMessages(_ messages: [ChatMessage],
                                 includeAttachments: Bool = true) -> [[String: Any]] {
        Self.buildPayloadMessages(messages,
                                  imageTurnBudget: imageTurnBudget,
                                  fileCharBudget: Self.fileCharBudget,
                                  includeAttachments: includeAttachments).payload
    }

    /// Pure request-body builder: keeps images only for the newest `imageTurnBudget`
    /// user turns (replacing older images with text placeholders), and omits all
    /// attachment payloads when `includeAttachments` is false (continuation retries).
    nonisolated static func buildPayloadMessages(_ messages: [ChatMessage],
                                     imageTurnBudget: Int = defaultImageTurnBudget,
                                     fileCharBudget: Int = fileCharBudget,
                                     includeAttachments: Bool = true) -> (payload: [[String: Any]], omittedImages: Int) {
        var remainingImageTurns = includeAttachments ? max(imageTurnBudget, 0) : 0
        var keepImages = Set<String>()
        if includeAttachments {
            for message in messages.reversed() where message.role == .user {
                guard message.attachments.contains(where: { $0.kind == .image }) else { continue }
                if remainingImageTurns > 0 {
                    keepImages.insert(message.id)
                    remainingImageTurns -= 1
                }
            }
        }

        var fileBudget = includeAttachments ? fileCharBudget : 0
        var keepFileBody = Set<String>()
        if includeAttachments {
            for message in messages.reversed() where message.role == .user {
                let files = message.attachments.filter { $0.kind == .file }
                guard !files.isEmpty else { continue }
                let cost = files.reduce(0) { $0 + ($1.textBody?.count ?? 0) }
                if cost <= fileBudget {
                    keepFileBody.insert(message.id)
                    fileBudget -= cost
                }
            }
        }

        var omittedImages = 0
        let payload: [[String: Any]] = messages.compactMap { message -> [String: Any]? in
            // Failed turns carry UI-only text; sending them back would poison the context.
            if message.role == .assistant, message.failed { return nil }

            var text = message.text
            for attachment in message.attachments where attachment.kind == .file {
                if !includeAttachments {
                    text += "\n\n[文件 \(attachment.name)（续写不重发）]"
                } else if let note = attachment.placeholderNote, !note.isEmpty {
                    text += "\n\n[文件 \(attachment.name)（\(note)）]"
                } else if let body = attachment.textBody, !body.isEmpty {
                    if keepFileBody.contains(message.id) {
                        let tag = (attachment.isTruncated == true) ? "（已截断）" : ""
                        text += "\n\n[文件 \(attachment.name)\(tag)]\n\(body)"
                    } else {
                        text += "\n\n[文件 \(attachment.name)]（内容已省略）"
                    }
                } else {
                    text += "\n\n[文件 \(attachment.name)]"
                }
            }
            for attachment in message.attachments where attachment.kind == .video || attachment.kind == .audio {
                let kindLabel = attachment.kind == .video ? "视频" : "音频"
                if let data = attachment.data {
                    let kb = max(1, data.count / 1024)
                    text += "\n\n[\(kindLabel)附件 \(attachment.name)（\(kb) KB）]"
                } else {
                    text += "\n\n[\(kindLabel)附件 \(attachment.name)]"
                }
            }
            var imageParts: [[String: Any]] = []
            for attachment in message.attachments where attachment.kind == .image {
                if !includeAttachments {
                    text += "\n\n[图片 \(attachment.name)（续写不重发）]"
                    continue
                }
                guard keepImages.contains(message.id) else {
                    omittedImages += 1
                    text += "\n\n[早期图片已省略：\(attachment.name)]"
                    continue
                }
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
        return (payload, omittedImages)
    }

    // MARK: - 1.26 Endpoints (Agents / MCP Servers / Memory)

    @Published private(set) var agents: [AgentInfo] = []
    @Published private(set) var agentsLoading = false
    @Published private(set) var agentsLoaded = false
    @Published var agentsError: String?
    @Published private(set) var agentsSaving = false

    @Published private(set) var mcpServers: [MCPServerInfo] = []
    @Published private(set) var mcpServersLoading = false
    @Published private(set) var mcpServersLoaded = false
    @Published var mcpServersError: String?
    @Published private(set) var mcpServersSaving = false
    @Published private(set) var mcpTogglingNames: Set<String> = []

    @Published private(set) var memoryFiles: [MemoryFile] = []
    @Published private(set) var memoryLoading = false
    @Published private(set) var memoryLoaded = false
    @Published var memoryError: String?
    @Published private(set) var memorySaving = false

    func memoryFile(for target: MemoryTarget) -> MemoryFile {
        if let found = memoryFiles.first(where: { $0.target == target }) {
            return found
        }
        return MemoryFile(target: target, filename: target.defaultFilename, content: "", updatedAt: nil, exists: false)
    }

    func refreshAgents(force: Bool = false) async {
        guard !Self.isDemoMode, gatewayCapabilities.agentsAPI, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if agentsLoading { return }
        if agentsLoaded && !force { return }
        agentsLoading = true
        defer { agentsLoading = false }
        let path = gatewayCapabilities.endpointPath(for: "agents", default: "/v1/agents")
        do {
            agents = try await client.fetchAgents(base: serverURL, token: token, path: path)
            agentsError = nil
            agentsLoaded = true
        } catch is CancellationError {
        } catch {
            agentsError = Self.friendly(error)
        }
    }

    func refreshMCPServers(force: Bool = false) async {
        guard !Self.isDemoMode, gatewayCapabilities.mcpAPI, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if mcpServersLoading { return }
        if mcpServersLoaded && !force { return }
        mcpServersLoading = true
        defer { mcpServersLoading = false }
        let path = gatewayCapabilities.endpointPath(for: "mcp_servers", default: "/v1/mcp/servers")
        do {
            mcpServers = try await client.fetchMCPServers(base: serverURL, token: token, path: path)
            mcpServersError = nil
            mcpServersLoaded = true
        } catch is CancellationError {
        } catch {
            mcpServersError = Self.friendly(error)
        }
    }

    func refreshMemory(force: Bool = false) async {
        guard !Self.isDemoMode, gatewayCapabilities.memoryReadAPI, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if memoryLoading { return }
        if memoryLoaded && !force { return }
        memoryLoading = true
        defer { memoryLoading = false }
        let path = gatewayCapabilities.endpointPath(for: "memory", default: "/v1/memory")
        do {
            memoryFiles = try await client.fetchMemory(base: serverURL, token: token, path: path)
            memoryError = nil
            memoryLoaded = true
        } catch is CancellationError {
        } catch {
            memoryError = Self.friendly(error)
        }
    }

    /// Writes a single memory operation (`add`, `patch`, `remove`) and refreshes from `GET /v1/memory` on success.
    /// Returns `nil` on success, or the server's error message on failure (so the caller preserves user input).
    func writeMemory(target: MemoryTarget,
                     action: MemoryWriteAction,
                     content: String? = nil,
                     oldText: String? = nil) async -> String? {
        guard gatewayCapabilities.memoryWriteAPI else {
            return "当前网关未开启记忆写入能力"
        }
        if Self.isDemoMode {
            var file = memoryFile(for: target)
            let rawList = file.rawEntries
            var entries = rawList.map(\.rawText)
            let matchIndex: (String) -> Int? = { needle in
                if let idx = rawList.firstIndex(where: { $0.rawText == needle }) { return idx }
                return rawList.firstIndex(where: { $0.displayText == needle })
            }
            switch action {
            case .add:
                if let c = content?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
                    entries.append(c)
                }
            case .patch:
                if let old = oldText, let c = content?.trimmingCharacters(in: .whitespacesAndNewlines),
                   let idx = matchIndex(old) {
                    entries[idx] = c
                }
            case .remove:
                if let old = oldText, let idx = matchIndex(old) {
                    entries.remove(at: idx)
                }
            }
            file.content = MemoryEntryParser.join(entries)
            file.exists = true
            file.updatedAt = Date().timeIntervalSince1970
            if let i = memoryFiles.firstIndex(where: { $0.target == target }) {
                memoryFiles[i] = file
            } else {
                memoryFiles.append(file)
            }
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !memorySaving else { return "正在保存中，请稍候" }
        memorySaving = true
        defer { memorySaving = false }
        let writePath = gatewayCapabilities.endpointPath(for: "memory_write",
                                                         default: gatewayCapabilities.endpointPath(for: "memory", default: "/v1/memory"))
        do {
            _ = try await client.writeMemory(
                base: serverURL,
                token: token,
                path: writePath,
                target: target,
                action: action,
                content: content,
                oldText: oldText
            )
            await refreshMemory(force: true)
            return nil
        } catch let err as HermesError {
            switch err {
            case let .server(_, message):
                return message.isEmpty ? err.message : message
            default:
                return err.message
            }
        } catch {
            return Self.friendly(error)
        }
    }

    // MARK: - 1.27 Agents & MCP CRUD (N-13 / N-14 / N-15 / N-16)

    private static func trimmedOrNil(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func extractMutationError(_ error: Error) -> String {
        if let err = error as? HermesError {
            switch err {
            case let .server(_, message):
                return message.isEmpty ? err.message : message
            default:
                return err.message
            }
        }
        return Self.friendly(error)
    }

    func createAgent(_ req: AgentCreateRequest) async -> String? {
        guard gatewayCapabilities.agentsWrite else {
            return "当前网关未开启智能体写管理能力"
        }
        let name = req.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "智能体名称不能为空" }
        if Self.isDemoMode {
            if agents.contains(where: { $0.name == name }) {
                return "智能体 \(name) 已存在"
            }
            let cloned = req.cloneFrom.flatMap { src in agents.first(where: { $0.name == src }) }
            let created = AgentInfo(
                name: name,
                displayName: Self.trimmedOrNil(req.displayName),
                description: Self.trimmedOrNil(req.description),
                isDefault: false,
                model: Self.trimmedOrNil(req.model) ?? cloned?.model,
                provider: Self.trimmedOrNil(req.provider) ?? cloned?.provider,
                alias: nil,
                skillCount: req.noSkills ? 0 : (cloned?.skillCount ?? 0),
                gatewayRunning: false,
                hasEnv: false
            )
            agents.append(created)
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !agentsSaving else { return "正在保存中，请稍候" }
        agentsSaving = true
        defer { agentsSaving = false }
        let path = gatewayCapabilities.endpointPath(for: "agents_create", default: "/v1/agents")
        do {
            _ = try await client.createAgent(base: serverURL, token: token, path: path, request: req)
            await refreshAgents(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    func updateAgent(name: String, request req: AgentUpdateRequest) async -> String? {
        guard gatewayCapabilities.agentsWrite else {
            return "当前网关未开启智能体写管理能力"
        }
        if Self.isDemoMode {
            guard let idx = agents.firstIndex(where: { $0.name == name }) else {
                return "未找到智能体 \(name)"
            }
            var item = agents[idx]
            if let dn = req.displayName {
                let trimmed = dn.trimmingCharacters(in: .whitespacesAndNewlines)
                item.displayName = trimmed.isEmpty ? nil : trimmed
            }
            if let desc = req.description {
                let trimmed = desc.trimmingCharacters(in: .whitespacesAndNewlines)
                item.description = trimmed.isEmpty ? nil : trimmed
            }
            if let p = req.provider?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty,
               let m = req.model?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
                item.provider = p
                item.model = m
            }
            agents[idx] = item
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !agentsSaving else { return "正在保存中，请稍候" }
        agentsSaving = true
        defer { agentsSaving = false }
        let path = gatewayCapabilities.endpointPath(
            for: "agents_update",
            default: "/v1/agents/{agent_name}",
            substituting: ["{agent_name}": name]
        )
        do {
            _ = try await client.updateAgent(base: serverURL, token: token, path: path, request: req)
            await refreshAgents(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    func deleteAgent(name: String) async -> (outcome: AgentDeleteOutcome?, error: String?) {
        guard gatewayCapabilities.agentsWrite else {
            return (nil, "当前网关未开启智能体写管理能力")
        }
        if Self.isDemoMode {
            if let existing = agents.first(where: { $0.name == name }), existing.isDefault {
                return (nil, "默认智能体不允许删除")
            }
            agents.removeAll { $0.name == name }
            return (AgentDeleteOutcome(ok: true, name: name), nil)
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return (nil, "未连接到服务器或缺少访问密钥")
        }
        guard !agentsSaving else { return (nil, "正在操作中，请稍候") }
        agentsSaving = true
        defer { agentsSaving = false }
        let path = gatewayCapabilities.endpointPath(
            for: "agents_delete",
            default: "/v1/agents/{agent_name}",
            substituting: ["{agent_name}": name]
        )
        do {
            let outcome = try await client.deleteAgent(base: serverURL, token: token, path: path, name: name)
            await refreshAgents(force: true)
            return (outcome, nil)
        } catch {
            return (nil, extractMutationError(error))
        }
    }

    func createMCPServer(_ req: MCPServerCreateRequest) async -> String? {
        guard gatewayCapabilities.mcpWrite else {
            return "当前网关未开启 MCP 写管理能力"
        }
        let name = req.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "服务器名称不能为空" }
        if Self.isDemoMode {
            if mcpServers.contains(where: { $0.name == name }) {
                return "MCP 服务器 \(name) 已存在"
            }
            let created = MCPServerInfo(
                name: name,
                enabled: req.enabled,
                enabledOverride: nil,
                transport: req.transport,
                url: Self.trimmedOrNil(req.url),
                command: Self.trimmedOrNil(req.command),
                args: req.args,
                hasEnv: !(req.env ?? [:]).isEmpty,
                hasHeaders: !(req.headers ?? [:]).isEmpty,
                toolsInclude: req.toolsInclude,
                toolsExclude: req.toolsExclude
            )
            mcpServers.append(created)
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !mcpServersSaving else { return "正在保存中，请稍候" }
        mcpServersSaving = true
        defer { mcpServersSaving = false }
        let path = gatewayCapabilities.endpointPath(for: "mcp_create", default: "/v1/mcp/servers")
        do {
            _ = try await client.createMCPServer(base: serverURL, token: token, path: path, request: req)
            await refreshMCPServers(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    func updateMCPServer(name: String, request req: MCPServerUpdateRequest) async -> String? {
        guard gatewayCapabilities.mcpWrite else {
            return "当前网关未开启 MCP 写管理能力"
        }
        if Self.isDemoMode {
            guard let idx = mcpServers.firstIndex(where: { $0.name == name }) else {
                return "未找到 MCP 服务器 \(name)"
            }
            var item = mcpServers[idx]
            if let t = req.transport { item.transport = t }
            if let u = req.url { item.url = Self.trimmedOrNil(u) }
            if let c = req.command { item.command = Self.trimmedOrNil(c) }
            if let a = req.args { item.args = a }
            if let env = req.env { item.hasEnv = !env.isEmpty }
            if let headers = req.headers { item.hasHeaders = !headers.isEmpty }
            if let en = req.enabled { item.enabled = en }
            if let inc = req.toolsInclude { item.toolsInclude = inc }
            if let exc = req.toolsExclude { item.toolsExclude = exc }
            mcpServers[idx] = item
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !mcpServersSaving else { return "正在保存中，请稍候" }
        mcpServersSaving = true
        defer { mcpServersSaving = false }
        let path = gatewayCapabilities.endpointPath(
            for: "mcp_update",
            default: "/v1/mcp/servers/{server_name}",
            substituting: ["{server_name}": name]
        )
        do {
            _ = try await client.updateMCPServer(base: serverURL, token: token, path: path, request: req)
            await refreshMCPServers(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    /// Toggles an MCP server's `enabled` state by sending ONLY `{"enabled": bool}`.
    func toggleMCPServer(name: String, enabled: Bool) async -> String? {
        guard gatewayCapabilities.mcpWrite else {
            return "当前网关未开启 MCP 写管理能力"
        }
        if Self.isDemoMode {
            if let idx = mcpServers.firstIndex(where: { $0.name == name }) {
                mcpServers[idx].enabled = enabled
                mcpServers[idx].enabledOverride = enabled
            }
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !mcpTogglingNames.contains(name) else { return nil }
        mcpTogglingNames.insert(name)
        defer { mcpTogglingNames.remove(name) }
        let path = gatewayCapabilities.endpointPath(
            for: "mcp_update",
            default: "/v1/mcp/servers/{server_name}",
            substituting: ["{server_name}": name]
        )
        do {
            _ = try await client.updateMCPServer(
                base: serverURL,
                token: token,
                path: path,
                request: MCPServerUpdateRequest(enabled: enabled)
            )
            await refreshMCPServers(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    func deleteMCPServer(name: String) async -> String? {
        guard gatewayCapabilities.mcpWrite else {
            return "当前网关未开启 MCP 写管理能力"
        }
        if Self.isDemoMode {
            mcpServers.removeAll { $0.name == name }
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        guard !mcpServersSaving else { return "正在操作中，请稍候" }
        mcpServersSaving = true
        defer { mcpServersSaving = false }
        let path = gatewayCapabilities.endpointPath(
            for: "mcp_delete",
            default: "/v1/mcp/servers/{server_name}",
            substituting: ["{server_name}": name]
        )
        do {
            _ = try await client.deleteMCPServer(base: serverURL, token: token, path: path, name: name)
            await refreshMCPServers(force: true)
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    // MARK: - 1.28 Skill Detail/Config, MCP Probe & Offline Queue (C-04 / C-05 / C-07)

    @Published private(set) var mcpProbingNames: Set<String> = []
    @Published private(set) var mcpProbeResults: [String: MCPProbeResult] = [:]
    private var demoSkillConfig: [String: [String: SkillConfigEntry]] = [
        "weather": [
            "units": SkillConfigEntry(value: .string("metric"), isDefault: true, isSecret: false, hasValue: true),
            "api_key": SkillConfigEntry(value: .null, isDefault: false, isSecret: true, hasValue: true)
        ]
    ]

    func fetchSkillDetail(name: String) async -> Result<SkillDetail, HermesError> {
        if Self.isDemoMode {
            let info = skills.first(where: { $0.name == name }) ?? SkillInfo(name: name, description: "Demo skill")
            let vars: [SkillConfigVar] = name == "weather" ? [
                SkillConfigVar(key: "units", description: "温度单位（metric / imperial）", defaultValue: .string("metric"), prompt: "温度单位"),
                SkillConfigVar(key: "api_key", description: "天气服务密钥", defaultValue: nil, prompt: "API Key")
            ] : []
            let detail = SkillDetail(
                name: info.name,
                description: info.description,
                enabled: info.isEnabled,
                essential: info.isEssential,
                source: info.source ?? "user",
                enabledSource: info.enabledSource ?? "default",
                configVars: vars,
                config: demoSkillConfig[name] ?? [:]
            )
            return .success(detail)
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return .failure(.server(status: 401, message: "未连接到服务器或缺少访问密钥"))
        }
        let path = gatewayCapabilities.endpointPath(
            for: "skill_detail",
            default: "/v1/skills/{skill_name}",
            substituting: ["{skill_name}": name]
        )
        do {
            let detail = try await client.fetchSkillDetail(base: serverURL, token: token, path: path)
            return .success(detail)
        } catch let err as HermesError {
            return .failure(err)
        } catch {
            return .failure(.transport(Self.friendly(error)))
        }
    }

    func updateSkillConfig(name: String,
                           enabled: Bool? = nil,
                           config: [String: SkillConfigValue]? = nil) async -> String? {
        if config != nil && !gatewayCapabilities.skillsConfigWrite {
            return "当前网关未开启技能配置写入能力"
        }
        if Self.isDemoMode {
            if let enabled, let idx = skills.firstIndex(where: { $0.name == name }) {
                skills[idx].enabled = enabled
            }
            if let config {
                var current = demoSkillConfig[name] ?? [:]
                for (k, v) in config {
                    let isSecret = current[k]?.isSecret ?? false
                    if case .null = v {
                        current[k] = SkillConfigEntry(value: isSecret ? .null : .string("metric"), isDefault: true, isSecret: isSecret, hasValue: !isSecret)
                    } else {
                        current[k] = SkillConfigEntry(value: isSecret ? .null : v, isDefault: false, isSecret: isSecret, hasValue: true)
                    }
                }
                demoSkillConfig[name] = current
            }
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        let path = gatewayCapabilities.endpointPath(
            for: "skill_config_write",
            default: "/v1/skills/{skill_name}",
            substituting: ["{skill_name}": name]
        )
        do {
            _ = try await client.updateSkillConfig(base: serverURL, token: token, path: path, enabled: enabled, config: config)
            if enabled != nil {
                await refreshCapabilities(force: true)
            }
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    func probeMCPServer(name: String, timeoutMs: Int = 5000) async -> String? {
        guard gatewayCapabilities.mcpProbe else {
            return "当前网关未开启 MCP 探测能力"
        }
        guard !mcpProbingNames.contains(name) else { return nil }
        mcpProbingNames.insert(name)
        defer { mcpProbingNames.remove(name) }

        if Self.isDemoMode {
            let srv = mcpServers.first(where: { $0.name == name })
            let reachable = srv?.enabled ?? true
            mcpProbeResults[name] = MCPProbeResult(
                ok: true,
                name: name,
                transport: srv?.transport ?? "http",
                enabled: srv?.enabled ?? true,
                reachable: reachable,
                latencyMs: reachable ? 128 : 5001,
                toolCount: reachable ? 2 : 0,
                tools: reachable ? [
                    MCPProbeTool(name: "list_issues", description: "列出仓库 Issue"),
                    MCPProbeTool(name: "get_pr", description: "查看 Pull Request 详情")
                ] : [],
                errorMessage: reachable ? nil : "连接超时（5000ms）",
                errorType: reachable ? nil : "timeout"
            )
            return nil
        }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else {
            return "未连接到服务器或缺少访问密钥"
        }
        let path = gatewayCapabilities.endpointPath(
            for: "mcp_probe",
            default: "/v1/mcp/servers/{server_name}/probe",
            substituting: ["{server_name}": name]
        )
        do {
            let res = try await client.probeMCPServer(base: serverURL, token: token, path: path, name: name, timeoutMs: timeoutMs)
            mcpProbeResults[name] = res
            return nil
        } catch {
            return extractMutationError(error)
        }
    }

    // MARK: Offline Queue (C-07)

    func queuedMessages(for conversationID: String?) -> [QueuedMessage] {
        guard let conversationID else { return [] }
        return queuedMessages.filter { $0.conversationID == conversationID }
    }

    func enqueueOfflineMessage(conversationID: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let item = QueuedMessage(conversationID: conversationID, text: trimmed)
        queuedMessages.append(item)
        persist()
    }

    func removeQueuedMessage(_ id: String) {
        queuedMessages.removeAll { $0.id == id }
        inFlightQueuedIDs.remove(id)
        persist()
    }

    func retryQueuedMessage(_ id: String) {
        guard let idx = queuedMessages.firstIndex(where: { $0.id == id }) else { return }
        queuedMessages[idx].failed = false
        queuedMessages[idx].retryCount = 0
        queuedMessages[idx].lastError = nil
        persist()
        Task { await flushOfflineQueue() }
    }

    func flushOfflineQueue() async {
        guard isNetworkReachable || Self.isDemoMode else { return }
        guard !flushingQueue else { return }
        flushingQueue = true
        defer { flushingQueue = false }

        let snapshot = queuedMessages.filter { !$0.failed }
        for item in snapshot {
            guard isNetworkReachable || Self.isDemoMode else { break }
            guard !inFlightQueuedIDs.contains(item.id) else { continue }
            guard let convIdx = conversations.firstIndex(where: { $0.id == item.conversationID }) else {
                removeQueuedMessage(item.id)
                continue
            }
            // Wait if this conversation is already streaming.
            if streaming.contains(item.conversationID) { continue }
            inFlightQueuedIDs.insert(item.id)
            // Send by appending user message and starting stream.
            let userMsg = ChatMessage(role: .user, text: item.text)
            conversations[convIdx].messages.append(userMsg)
            if conversations[convIdx].title == "新对话", conversations[convIdx].titleLocked != true {
                conversations[convIdx].title = String(item.text.prefix(14))
            }
            conversations[convIdx].updatedAt = Date()
            removeQueuedMessage(item.id)
            clearDraft(for: item.conversationID)
            startStream(conversationID: item.conversationID)
            // Brief yield so multiple queued messages in the same conversation stay serial.
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Pure helper for testing retry capping logic (C-07).
    nonisolated static func recordQueueFailure(for item: QueuedMessage, error: String) -> QueuedMessage {
        var copy = item
        copy.retryCount += 1
        copy.lastError = error
        if copy.retryCount >= QueuedMessage.maxRetries {
            copy.failed = true
        }
        return copy
    }

    // MARK: - Capabilities (skills / toolsets)

    @Published private(set) var skills: [SkillInfo] = []
    @Published private(set) var toolsets: [ToolsetInfo] = []
    @Published private(set) var capabilitiesLoading = false
    @Published private(set) var capabilitiesLoaded = false
    @Published var capabilitiesError: String?
    @Published private(set) var skillBusy: Set<String> = []
    @Published private(set) var toolsetBusy: Set<String> = []
    @Published private(set) var toolsetsPendingRestart: Set<String> = []
    @Published var toolsetRestartBannerVisible = false

    /// Loads the server's installed skills and toolsets. Cached after the first
    /// success; pass `force` to pull again (pull-to-refresh in the browser).
    func refreshCapabilities(force: Bool = false) async {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if capabilitiesLoading { return }
        if capabilitiesLoaded && !force { return }
        capabilitiesLoading = true
        defer { capabilitiesLoading = false }
        let base = serverURL
        let startedAt = Date()
        do {
            async let skillsTask = client.listSkills(base: base, token: token)
            async let toolsetsTask = client.listToolsets(base: base, token: token)
            let (loadedSkills, loadedToolsets) = try await (skillsTask, toolsetsTask)
            skills = loadedSkills.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            toolsets = loadedToolsets
            capabilitiesError = nil
            capabilitiesLoaded = true
            Diagnostics.shared.record(.http, status: 200, duration: Date().timeIntervalSince(startedAt))
        } catch is CancellationError {
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(startedAt))
            capabilitiesError = Self.friendly(error)
        }
    }

    func toggleSkill(_ skill: SkillInfo, enabled: Bool) async {
        guard !Self.isDemoMode,
              gatewayCapabilities.skillsWrite,
              !skill.isEssential,
              !skillBusy.contains(skill.name),
              !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount),
              let idx = skills.firstIndex(where: { $0.name == skill.name }) else { return }
        let previous = skills[idx].enabled
        skillBusy.insert(skill.name)
        skills[idx].enabled = enabled
        defer { skillBusy.remove(skill.name) }
        do {
            let res = try await client.setSkillEnabled(base: serverURL, token: token, name: skill.name, enabled: enabled)
            if let freshIdx = skills.firstIndex(where: { $0.name == skill.name }) {
                skills[freshIdx].enabled = res.enabled ?? enabled
            }
            capabilitiesError = nil
            notice = (res.enabled ?? enabled) ? "已启用「\(skill.name)」" : "已停用「\(skill.name)」"
        } catch {
            if let freshIdx = skills.firstIndex(where: { $0.name == skill.name }) {
                skills[freshIdx].enabled = previous
            }
            capabilitiesError = "切换技能失败：\(Self.friendly(error))"
            if let hermes = error as? HermesError, case let .server(status, _) = hermes, status == 404 {
                await refreshCapabilities(force: true)
            }
        }
    }

    func toggleToolset(_ toolset: ToolsetInfo, enabled: Bool) async {
        guard !Self.isDemoMode,
              gatewayCapabilities.toolsetsWrite,
              !toolsetBusy.contains(toolset.name),
              !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount),
              let idx = toolsets.firstIndex(where: { $0.name == toolset.name }) else { return }
        let previous = toolsets[idx].enabled
        toolsetBusy.insert(toolset.name)
        toolsets[idx].enabled = enabled
        defer { toolsetBusy.remove(toolset.name) }
        do {
            let res = try await client.setToolsetEnabled(base: serverURL, token: token, name: toolset.name, enabled: enabled)
            if let freshIdx = toolsets.firstIndex(where: { $0.name == toolset.name }) {
                toolsets[freshIdx].enabled = res.enabled ?? enabled
            }
            toolsetsPendingRestart.insert(toolset.name)
            toolsetRestartBannerVisible = true
            capabilitiesError = nil
            notice = "已保存「\(toolset.title)」，需重启网关后完全生效"
        } catch {
            if let freshIdx = toolsets.firstIndex(where: { $0.name == toolset.name }) {
                toolsets[freshIdx].enabled = previous
            }
            capabilitiesError = "切换工具集失败：\(Self.friendly(error))"
            if let hermes = error as? HermesError, case let .server(status, _) = hermes, status == 404 {
                await refreshCapabilities(force: true)
            }
        }
    }

    // MARK: - Server sessions (`/api/sessions`)

    /// Loads the gateway's session list. Safe to call whenever the drawer opens;
    /// a no-op while unsupported or already loading.
    func refreshServerSessions() async {
        if !runsProbed { await probeRunsIfNeeded() }
        guard supportsServerSessions, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if serverSessionsLoading { return }
        serverSessionsLoading = true
        defer { serverSessionsLoading = false }
        do {
            let page = try await client.listServerSessions(base: serverURL, token: token, limit: 40)
            serverSessions = page.data.filter { $0.archived != true }
            serverSessionsError = nil
            isShowingOfflineServerCache = false
            ServerSessionCache.shared.saveSessions(serverSessions, backendID: activeBackendID)
            syncServerSessionTitles()
        } catch is CancellationError {
        } catch {
            if let cached = ServerSessionCache.shared.loadSessions(backendID: activeBackendID), !cached.isEmpty {
                serverSessions = cached
                isShowingOfflineServerCache = true
                serverSessionsError = nil
            } else {
                serverSessionsError = Self.friendly(error)
            }
        }
    }

    /// Server-side retitles (Telegram, CLI, auto-naming) reach the local mirror
    /// through here. Messages are only replaced by `reloadServerTranscript`.
    private func syncServerSessionTitles() {
        let byID = Dictionary(serverSessions.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        var changed = false
        for index in conversations.indices {
            guard let sessionID = conversations[index].serverSessionID,
                  let session = byID[sessionID] else { continue }
            let title = session.displayTitle
            if !title.isEmpty, conversations[index].title != title {
                conversations[index].title = title
                changed = true
            }
        }
        if changed { persist() }
    }

    /// Opens a server session in the chat view: reuses the local conversation
    /// already bound to it, or binds a new one. Transcript is then loaded from
    /// the server so Telegram/CLI turns show up too.
    func openServerSession(_ session: ServerSession) async {
        if let existing = conversations.first(where: { $0.serverSessionID == session.id }) {
            if let index = conversations.firstIndex(where: { $0.id == existing.id }) {
                conversations[index].archived = false
                if conversations[index].title != session.displayTitle, !session.displayTitle.isEmpty {
                    conversations[index].title = session.displayTitle
                }
            }
            selectedID = existing.id
            persist()
            await reloadServerTranscript(existing.id)
            return
        }
        var conversation = Conversation(title: session.displayTitle)
        conversation.serverSessionID = session.id
        if let modelName = session.model, !modelName.isEmpty,
           let match = models.first(where: {
               $0.baseURL == nil && $0.model.caseInsensitiveCompare(modelName) == .orderedSame
           }) {
            conversation.modelID = match.id
        }
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
        persist()
        await reloadServerTranscript(conversation.id)
    }

    /// Pulls the session transcript from the gateway and replaces the local
    /// mirror. Skipped while a turn of this conversation is running locally.
    func reloadServerTranscript(_ conversationID: String) async {
        guard let conversation = conversations.first(where: { $0.id == conversationID }),
              let sessionID = conversation.serverSessionID,
              !streaming.contains(conversationID),
              !hasActiveRun(conversationID),
              !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        do {
            let rows = try await client.serverSessionMessages(base: serverURL, token: token, sessionID: sessionID)
            guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
                  !streaming.contains(conversationID) else { return }
            let msgs = ServerTranscript.messages(from: rows)
            conversations[index].messages = msgs
            isShowingOfflineServerCache = false
            ServerSessionCache.shared.saveMessages(msgs, backendID: activeBackendID, sessionID: sessionID)
            persist()
        } catch is CancellationError {
        } catch {
            if let cached = ServerSessionCache.shared.loadMessages(backendID: activeBackendID, sessionID: sessionID),
               !cached.isEmpty,
               let index = conversations.firstIndex(where: { $0.id == conversationID }) {
                conversations[index].messages = cached
                isShowingOfflineServerCache = true
                notice = "离线模式：正在查看已缓存的服务器会话"
            } else {
                notice = "读取服务器会话失败：\(Self.friendly(error))"
            }
        }
    }

    /// Forks a server session and opens the fork.
    func forkServerSession(sessionID: String) async {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        do {
            let fork = try await client.forkServerSession(base: serverURL, token: token, sessionID: sessionID)
            await refreshServerSessions()
            await openServerSession(fork)
            notice = "已从当前会话创建分支"
        } catch {
            lastError = "分支失败：\(Self.friendly(error))"
        }
    }

    func renameServerSession(sessionID: String, title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        do {
            let updated = try await client.updateServerSession(base: serverURL, token: token,
                                                               sessionID: sessionID, title: trimmed)
            if let index = conversations.firstIndex(where: { $0.serverSessionID == sessionID }) {
                conversations[index].title = updated.displayTitle
            }
            if let listIndex = serverSessions.firstIndex(where: { $0.id == sessionID }) {
                serverSessions[listIndex] = updated
            }
            persist()
            notice = "已重命名"
        } catch {
            lastError = "重命名失败：\(Self.friendly(error))"
        }
    }

    /// Deletes the session on the server and drops the local conversation bound
    /// to it — the transcript no longer exists anywhere.
    func deleteServerSession(sessionID: String) async {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        do {
            try await client.deleteServerSession(base: serverURL, token: token, sessionID: sessionID)
            serverSessions.removeAll { $0.id == sessionID }
            if let bound = conversations.first(where: { $0.serverSessionID == sessionID }) {
                delete(bound)
                if conversations.isEmpty { startNewConversation() }
            }
            notice = "已删除服务器会话"
        } catch {
            lastError = "删除失败：\(Self.friendly(error))"
        }
    }

    /// C-04: Toggles pinned state of a server session with optimistic update + rollback on failure.
    func togglePinServerSession(sessionID: String) async {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount),
              let idx = serverSessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let previous = serverSessions[idx]
        let nextPinned = !(previous.pinned ?? false)
        serverSessions[idx].pinned = nextPinned
        sortServerSessions()
        do {
            let updated = try await client.updateServerSession(base: serverURL, token: token,
                                                               sessionID: sessionID, pinned: nextPinned)
            if let currentIdx = serverSessions.firstIndex(where: { $0.id == sessionID }) {
                serverSessions[currentIdx] = updated
                if serverSessions[currentIdx].pinned == nil {
                    serverSessions[currentIdx].pinned = nextPinned
                }
            }
            sortServerSessions()
            notice = nextPinned ? "已置顶服务器会话" : "已取消置顶"
        } catch {
            if let currentIdx = serverSessions.firstIndex(where: { $0.id == sessionID }) {
                serverSessions[currentIdx] = previous
            }
            sortServerSessions()
            lastError = "置顶操作失败：\(Self.friendly(error))"
        }
    }

    /// C-04: Archives or unarchives a server session with rollback on failure.
    func toggleArchiveServerSession(sessionID: String, archived: Bool = true) async {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        let snapshot = serverSessions
        if archived {
            serverSessions.removeAll { $0.id == sessionID }
        }
        do {
            _ = try await client.updateServerSession(base: serverURL, token: token,
                                                     sessionID: sessionID, archived: archived)
            if let boundIdx = conversations.firstIndex(where: { $0.serverSessionID == sessionID }) {
                conversations[boundIdx].archived = archived
                persist()
            }
            await refreshServerSessions()
            notice = archived ? "已归档服务器会话" : "已取消归档"
        } catch {
            serverSessions = snapshot
            lastError = "归档操作失败：\(Self.friendly(error))"
        }
    }

    private func sortServerSessions() {
        serverSessions.sort { lhs, rhs in
            let lp = lhs.pinned == true
            let rp = rhs.pinned == true
            if lp != rp { return lp }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    /// C-19: Global search across server sessions via `GET /api/sessions?q=...`, with local cache fallback.
    func searchServerSessions(query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            serverSearchResults = []
            serverSearchLoading = false
            return
        }
        guard supportsServerSessions, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            serverSearchResults = []
            return
        }
        serverSearchLoading = true
        defer { serverSearchLoading = false }
        do {
            let page = try await client.listServerSessions(base: serverURL, token: token, limit: 30, offset: 0, query: trimmed)
            let remote = page.data.filter { $0.archived != true }
            if !remote.isEmpty {
                serverSearchResults = remote
                return
            }
        } catch {
            // Fall back to local title/preview filtering of cached server sessions.
        }
        let lower = trimmed.lowercased()
        serverSearchResults = serverSessions.filter { session in
            session.displayTitle.lowercased().contains(lower)
                || (session.preview ?? "").lowercased().contains(lower)
        }
    }

    /// C-06: Loads up to 200 server sessions for the Usage Stats page.
    func loadUsageStatsSessions() async {
        guard supportsServerSessions, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            allServerSessionsForStats = serverSessions
            return
        }
        usageStatsLoading = true
        defer { usageStatsLoading = false }
        do {
            let page = try await client.listServerSessions(base: serverURL, token: token, limit: 200, offset: 0)
            allServerSessionsForStats = page.data
        } catch {
            allServerSessionsForStats = serverSessions
        }
    }

    // MARK: - C-08 Prompt Templates

    var sortedPromptTemplates: [PromptTemplate] {
        promptTemplates.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.title < $1.title
        }
    }

    func addPromptTemplate(title: String, content: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty else { return }
        let nextOrder = (promptTemplates.map(\.sortOrder).max() ?? -1) + 1
        promptTemplates.append(PromptTemplate(title: cleanTitle, content: cleanContent, sortOrder: nextOrder))
        persist()
    }

    func updatePromptTemplate(id: String, title: String, content: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanContent.isEmpty,
              let idx = promptTemplates.firstIndex(where: { $0.id == id }) else { return }
        promptTemplates[idx].title = cleanTitle
        promptTemplates[idx].content = cleanContent
        persist()
    }

    func deletePromptTemplate(id: String) {
        promptTemplates.removeAll { $0.id == id }
        for idx in promptTemplates.indices {
            promptTemplates[idx].sortOrder = idx
        }
        persist()
    }

    func movePromptTemplate(id: String, direction: Int) {
        var ordered = sortedPromptTemplates
        guard let idx = ordered.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(idx, target)
        for i in ordered.indices { ordered[i].sortOrder = i }
        promptTemplates = ordered
        persist()
    }

    // MARK: - C-17 Favorites

    func isFavorited(conversationID: String, messageID: String) -> Bool {
        favorites.contains { $0.conversationID == conversationID && $0.messageID == messageID }
    }

    func toggleFavorite(conversationID: String, messageID: String) {
        if let existingIdx = favorites.firstIndex(where: { $0.conversationID == conversationID && $0.messageID == messageID }) {
            favorites.remove(at: existingIdx)
            persist()
            notice = "已取消收藏"
            return
        }
        guard let conv = conversations.first(where: { $0.id == conversationID }),
              let msg = conv.messages.first(where: { $0.id == messageID }) else { return }
        let flat = msg.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = flat.isEmpty ? "（附件消息）" : (flat.count > 120 ? String(flat.prefix(120)) + "…" : flat)
        let item = FavoriteMessage(
            conversationID: conv.id,
            conversationTitle: conv.title,
            messageID: msg.id,
            role: msg.role,
            snippet: snippet,
            savedAt: Date()
        )
        favorites.insert(item, at: 0)
        persist()
        notice = "已收藏此消息"
    }

    func removeFavorite(id: String) {
        favorites.removeAll { $0.id == id }
        persist()
    }

    func openFavorite(_ item: FavoriteMessage) {
        guard conversations.contains(where: { $0.id == item.conversationID }) else {
            notice = "原对话已被删除"
            return
        }
        selectedID = item.conversationID
        highlightedMessageID = item.messageID
        scrollToMessageNonce &+= 1
        notificationRouteNonce &+= 1
        let targetID = item.messageID
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.highlightedMessageID == targetID {
                self?.highlightedMessageID = nil
            }
        }
    }

    // MARK: - C-13 Per-conversation Mute, C-14 Tag Color, C-11/C-12 Deep Links, E-01 Live Activity

    func toggleMuteNotifications(_ conversation: Conversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        let next = !(conversations[idx].notificationsMuted ?? false)
        conversations[idx].notificationsMuted = next
        persist()
        notice = next ? "已静音此对话通知" : "已恢复此对话通知"
    }

    func setBackendTagColor(backendID: String, hex: String?) {
        guard let idx = backends.firstIndex(where: { $0.id == backendID }) else { return }
        backends[idx].tagColorHex = hex
        _ = BackendStore.save(.init(backends: backends, activeID: activeBackendID, defaultID: defaultBackendID))
    }

    var activeBackend: Backend? {
        backends.first(where: { $0.id == activeBackendID })
    }

    func syncWidgetSnapshot() {
        let hidePreviews = UserDefaults.standard.bool(forKey: AppGroupStore.hideWidgetPreviewsKey)
        let recent = activeConversations.prefix(3).map { conv -> AppGroupStore.ConversationSummary in
            let lastText = conv.messages.last?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return AppGroupStore.ConversationSummary(
                id: conv.id,
                title: conv.title,
                preview: hidePreviews ? "" : String(lastText.prefix(60)),
                updatedAt: conv.updatedAt,
                isServer: conv.serverSessionID != nil
            )
        }
        let firstJob = jobs.first
        let snapshot = AppGroupStore.WidgetSnapshot(
            updatedAt: Date(),
            recentConversations: recent,
            activeRunCount: streaming.count,
            lastJobName: firstJob?.name,
            lastJobStatus: firstJob?.statusTitle,
            lastJobNextRun: firstJob?.nextRunText,
            hidePreviews: hidePreviews
        )
        AppGroupStore.saveSnapshot(snapshot)
    }

    /// C-11 & C-12: Handles `hermespanel://chat/<id>`, `hermespanel://new`, `hermespanel://share`.
    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "hermespanel" else { return }
        switch url.host?.lowercased() {
        case "new":
            startNewConversation()
            notificationRouteNonce &+= 1
        case "chat":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !id.isEmpty, conversations.contains(where: { $0.id == id }) {
                select(id)
                notificationRouteNonce &+= 1
            } else if !id.isEmpty {
                notice = "未找到对应对话，已回到首页"
                notificationRouteNonce &+= 1
            }
        case "retry":
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !id.isEmpty, let conv = conversations.first(where: { $0.id == id }) {
                select(id)
                retry(conv)
                notificationRouteNonce &+= 1
            }
        case "share":
            consumePendingShareIfNeeded()
        default:
            break
        }
    }

    func consumePendingShareIfNeeded() {
        guard let payload = AppGroupStore.consumePendingShare() else { return }
        if let targetID = payload.targetConversationID,
           conversations.contains(where: { $0.id == targetID }) {
            select(targetID)
        } else if currentConversation == nil {
            startNewConversation()
        }
        var parts: [String] = []
        if let t = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            parts.append(t)
        }
        if let u = payload.urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            parts.append(u)
        }
        let combined = parts.joined(separator: "\n")
        var atts: [ChatAttachment] = []
        if let b64 = payload.imageBase64, let data = Data(base64Encoded: b64) {
            atts.append(ChatAttachment(name: payload.imageName ?? "shared.jpg", kind: .image, data: data))
        }
        guard !combined.isEmpty || !atts.isEmpty else { return }
        send(text: combined, attachments: atts)
        notificationRouteNonce &+= 1
    }

    private func startLiveActivitiesForRunningTurns() {
        guard LiveActivityManager.isEnabled else { return }
        for convID in streaming {
            guard let conv = conversations.first(where: { $0.id == convID }) else { continue }
            let runID = conv.messages.last?.runID ?? convID
            let modelName = model(for: conv)?.displayName ?? "Hermes"
            let waiting = conv.messages.last?.approval != nil
            LiveActivityManager.shared.startOrUpdate(
                runID: runID,
                conversationID: convID,
                conversationTitle: conv.title,
                modelName: modelName,
                status: waiting ? "waiting_approval" : "running",
                statusLabel: waiting ? "等待审批" : "正在生成"
            )
        }
    }

    /// Mirrors archive state to the server for bound sessions (best effort).
    private func syncServerArchive(sessionID: String, archived: Bool) {
        guard !serverURL.isEmpty, let token = Keychain.value(account: serverTokenAccount) else { return }
        let base = serverURL
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.client.updateServerSession(base: base, token: token,
                                                           sessionID: sessionID, archived: archived)
            await self.refreshServerSessions()
        }
    }

    // MARK: - Routines (`/api/jobs`)

    @Published private(set) var jobs: [CronJob] = []
    @Published private(set) var jobsLoading = false
    @Published private(set) var jobsLoaded = false
    @Published var jobsError: String?
    /// Job ids with an action (pause/resume/run/delete) in flight.
    @Published private(set) var jobBusy: Set<String> = []

    /// Loads the gateway's scheduled jobs. Cached after the first success;
    /// pass `force` to pull again (pull-to-refresh in the routines screen).
    func refreshJobs(force: Bool = false) async {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if jobsLoading { return }
        if jobsLoaded && !force { return }
        jobsLoading = true
        defer { jobsLoading = false }
        do {
            let previousByID = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0) })
            let loaded = try await client.listJobs(base: serverURL, token: token)
            if jobsLoaded {
                let serverName = backendDisplayName(for: activeBackendID)
                for job in loaded where job.isLastFailure {
                    let prev = previousByID[job.id]
                    let newlyFailed = (prev == nil) || (prev?.isLastFailure == false) || (prev?.lastRunAt != job.lastRunAt)
                    if newlyFailed {
                        LocalNotifications.postJobFailure(jobID: job.id,
                                                          jobName: job.title,
                                                          serverName: serverName,
                                                          errorText: job.lastError)
                    }
                }
            }
            jobs = CronJob.sortedForList(loaded)
            jobsError = nil
            jobsLoaded = true
        } catch is CancellationError {
        } catch {
            jobsError = Self.friendly(error)
        }
    }

    private func merge(_ job: CronJob) {
        if let index = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[index] = job
        } else {
            jobs.append(job)
        }
        jobs = CronJob.sortedForList(jobs)
    }

    /// Pauses or resumes a job. The gateway answers with the updated job, so the
    /// row flips immediately instead of waiting for a full refresh.
    func setJobEnabled(_ job: CronJob, enabled: Bool) async {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if jobBusy.contains(job.id) { return }
        jobBusy.insert(job.id)
        defer { jobBusy.remove(job.id) }
        do {
            let updated = try await client.jobAction(base: serverURL, token: token,
                                                     jobID: job.id, action: enabled ? "resume" : "pause")
            merge(updated)
            notice = enabled ? "已恢复「\(updated.title)」" : "已暂停「\(updated.title)」"
        } catch {
            jobsError = "操作失败：\(Self.friendly(error))"
        }
    }

    /// Asks the gateway to run the job right away (it queues behind the scheduler).
    func runJobNow(_ job: CronJob) async {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if jobBusy.contains(job.id) { return }
        jobBusy.insert(job.id)
        defer { jobBusy.remove(job.id) }
        do {
            let updated = try await client.jobAction(base: serverURL, token: token,
                                                     jobID: job.id, action: "run")
            merge(updated)
            notice = "已触发「\(updated.title)」"
        } catch {
            jobsError = "触发失败：\(Self.friendly(error))"
        }
    }

    func deleteJob(_ job: CronJob) async {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return }
        if jobBusy.contains(job.id) { return }
        jobBusy.insert(job.id)
        defer { jobBusy.remove(job.id) }
        do {
            try await client.deleteJob(base: serverURL, token: token, jobID: job.id)
            jobs.removeAll { $0.id == job.id }
            notice = "已删除「\(job.title)」"
        } catch {
            jobsError = "删除失败：\(Self.friendly(error))"
        }
    }

    /// Creates a job when `id` is nil, otherwise patches name/schedule/prompt/deliver/skills/repeat/timezone.
    /// Returns true on success so the editor sheet knows to close.
    func saveJob(id: String?, name: String, schedule: String,
                 prompt: String, deliver: String,
                 skills: [String] = [],
                 repeatTimes: Int? = nil,
                 timezone: String = "Asia/Shanghai",
                 endAt: String? = nil) async -> Bool {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else { return false }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSchedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        let tz = timezone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Asia/Shanghai"
            : timezone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedSchedule.isEmpty else {
            jobsError = "名称和计划时间不能为空"
            return false
        }
        if let repeatTimes, repeatTimes <= 0 {
            jobsError = "重复次数需为正整数"
            return false
        }
        do {
            let saved: CronJob
            if let id, !id.isEmpty {
                var fields: [String: Any] = [
                    "name": trimmedName,
                    "schedule": trimmedSchedule,
                    "prompt": prompt,
                    "deliver": deliver,
                    "skills": skills,
                    "timezone": tz
                ]
                if let repeatTimes {
                    fields["repeat"] = repeatTimes
                }
                if let endAt, !endAt.isEmpty {
                    fields["end_at"] = endAt
                }
                saved = try await client.updateJob(base: serverURL, token: token, jobID: id, fields: fields)
            } else {
                saved = try await client.createJob(base: serverURL, token: token,
                                                   name: trimmedName, schedule: trimmedSchedule,
                                                   prompt: prompt, deliver: deliver,
                                                   skills: skills, repeatTimes: repeatTimes,
                                                   timezone: tz, endAt: endAt)
            }
            merge(saved)
            jobsError = nil
            notice = id == nil ? "已创建「\(saved.title)」" : "已保存「\(saved.title)」"
            return true
        } catch {
            jobsError = "保存失败：\(Self.friendly(error))"
            return false
        }
    }

    func fetchJobRuns(jobID: String, limit: Int = 20, before: String? = nil) async throws -> JobRunsPage {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            throw HermesError.transport("尚未连接 Hermes 服务器")
        }
        return try await client.listJobRuns(base: serverURL, token: token, jobID: jobID, limit: limit, before: before)
    }

    func fetchJobRunDetail(jobID: String, runID: String) async throws -> CronRun {
        guard !Self.isDemoMode, !serverURL.isEmpty,
              let token = Keychain.value(account: serverTokenAccount) else {
            throw HermesError.transport("尚未连接 Hermes 服务器")
        }
        return try await client.getJobRun(base: serverURL, token: token, jobID: jobID, runID: runID)
    }

    // MARK: - Persistence

    func exportBackupData() throws -> Data {
        let portable = try DataTransfer.package(backends: backends,
                                               activeID: activeBackendID,
                                               defaultID: defaultBackendID)
        let secrets = backends.compactMap { Keychain.value(account: BackendStore.tokenAccount(for: $0.id)) }
        return try DataTransfer.encode(portable, secrets: secrets)
    }

    func importBackupData(_ data: Data) throws -> String {
        let package = try DataTransfer.decodeBackup(data)
        let existing = try exportBackupData()
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backupURL = Persistence.directory.appendingPathComponent("pre-import-\(date).json")
        try FileManager.default.createDirectory(at: Persistence.directory, withIntermediateDirectories: true)
        try existing.write(to: backupURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try DataTransfer.restore(package)
        for (key, value) in package.preferences {
            if let bool = Bool(value) { UserDefaults.standard.set(bool, forKey: key) }
            else { UserDefaults.standard.set(value, forKey: key) }
        }
        activeBackendID = package.activeServerID
        resetForBackendSwitch()
        load()
        if !needsSetup { Task { await probeRunsIfNeeded() } }
        return "已导入 \(package.conversationCount) 个对话和 \(package.servers.count) 台服务器。无密钥备份中的服务器需重新填写访问密钥。"
    }

    private func loadDemo() {
        gatewayCapabilities = GatewayCapabilities(
            jobsRuns: true,
            skillsWrite: true,
            toolsetsWrite: true,
            agentsAPI: true,
            mcpAPI: true,
            memoryReadAPI: true,
            memoryWriteAPI: true,
            agentsWrite: true,
            mcpWrite: true,
            skillsConfigWrite: true,
            mcpProbe: true,
            version: "1.0.0"
        )
        skills = [SkillInfo(name: "weather", description: "Weather lookup", enabled: true)]
        jobs = [CronJob(id: "a1b2c3d4e5f6", name: "Demo task", prompt: "Local UI test fixture", schedule: "0 9 * * *")]
        jobsLoaded = true
        agents = [
            AgentInfo(name: "default", displayName: "Hermes 主助手", description: "日常研发与运维主力智能体", isDefault: true, model: "deepseek-v4-1-flash", provider: "deepseek", alias: "main", skillCount: 12, gatewayRunning: true, hasEnv: true),
            AgentInfo(name: "research", displayName: "调研助手", description: "深度资料检索与总结", isDefault: false, model: "claude-sonnet-4", provider: "anthropic", alias: "res", skillCount: 6, gatewayRunning: false, hasEnv: false)
        ]
        agentsLoaded = true
        mcpServers = [
            MCPServerInfo(name: "github", enabled: true, enabledOverride: nil, transport: "http", url: "https://mcp.github.example.com/v1/sse", command: nil, hasEnv: false, hasHeaders: true, toolsInclude: ["list_issues", "get_pr"], toolsExclude: []),
            MCPServerInfo(name: "filesystem", enabled: false, enabledOverride: false, transport: "stdio", url: nil, command: "npx -y @modelcontextprotocol/server-filesystem /workspace", hasEnv: true, hasHeaders: false, toolsInclude: [], toolsExclude: ["delete_file"])
        ]
        mcpServersLoaded = true
        memoryFiles = [
            MemoryFile(target: .memory, filename: "MEMORY.md", content: "项目仓库使用 SwiftUI + ChunUI 设计系统，目标版本 iOS 18.6+。\n§\n发布前需通过 unit-tests 与 ui-tests。", updatedAt: 1765771200, exists: true),
            MemoryFile(target: .user, filename: "USER.md", content: "偏好简洁直接的中文回复，不省略技术细节。", updatedAt: 1765771200, exists: true)
        ]
        memoryLoaded = true
        models = [
            .seeded(provider: "alpha", model: "deepseek-v4-1-flash-1017", displayName: "DeepSeek V4.1"),
            .seeded(provider: "beta", model: "deepseek-v4-1-flash-1017", displayName: "DeepSeek V4.1"),
            .seeded(provider: "gamma", model: "DeepSeek-V4.1-Flash", displayName: "DeepSeek V4.1"),
            .seeded(provider: "delta", model: "DeepSeek-V4.1-Flash", displayName: "DeepSeek V4.1")
        ]
        defaultModelID = models.first?.id
        modelOrder = models.map { $0.id }
        serverURL = "https://api.example.com:8443"
        hasToken = true
        backends = [
            Backend(id: BackendStore.legacyID, name: "家里的 VPS", url: serverURL),
            Backend(id: "office", name: "公司服务器", url: "https://office.example.com:8443")
        ]
        activeBackendID = BackendStore.legacyID
        defaultBackendID = BackendStore.legacyID

        var main = Conversation(title: "上下文面板", modelID: models.first?.id)
        let yesterday = Date().addingTimeInterval(-86_400)
        main.messages = [
            ChatMessage(role: .user, text: "先按定稿布局把骨架搭起来。", date: yesterday),
            ChatMessage(role: .assistant,
                        text: "骨架已就位：顶部居中、汉堡抽屉、输入栏三段结构都能跑。",
                        date: yesterday.addingTimeInterval(60)),
            ChatMessage(role: .user, text: "按这份需求把面板做出来。"),
            ChatMessage(role: .assistant,
                        text: "已按 1.4 定稿实现：对话列表收进左上角汉堡抽屉，主聊天区占满宽度，顶部头像、标题与上下文用量居中。")
        ]
        main.promptTokens = 12_400
        main.completionTokens = 0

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
        // R-02: Offload raw `data:image/...;base64,...` strings into MediaCache before persisting.
        let sanitizedConversations: [Conversation] = conversations.map { conv in
            var copy = conv
            for idx in copy.messages.indices {
                if copy.messages[idx].text.contains("data:image/") {
                    copy.messages[idx].text = MarkdownBlocks.offloadDataURLsForPersistence(copy.messages[idx].text)
                }
            }
            return copy
        }
        let state = PersistedState(conversations: sanitizedConversations,
                                   models: models,
                                   serverURL: serverURL,
                                   selectedID: selectedID,
                                   appearance: appearance.rawValue,
                                   modelHealth: modelHealth,
                                   defaultModelID: defaultModelID,
                                   modelOrder: modelOrder,
                                   imageTurnBudget: imageTurnBudget,
                                   drafts: drafts.isEmpty ? nil : drafts,
                                   queuedMessages: queuedMessages.isEmpty ? nil : queuedMessages,
                                   promptTemplates: promptTemplates.isEmpty ? nil : promptTemplates,
                                   favorites: favorites.isEmpty ? nil : favorites,
                                   chatFontScale: chatFontScale == .standard ? nil : chatFontScale.rawValue,
                                   conversationFolders: conversationFolders.isEmpty ? nil : conversationFolders)
        do {
            try Persistence.save(state, backendID: activeBackendID)
            syncWidgetSnapshot()
        } catch {
            Diagnostics.shared.record(.persistence)
            lastError = "本地存储失败"
        }
    }

    private func load() {
        if let index = BackendStore.load(), !index.backends.isEmpty {
            backends = index.backends
            defaultBackendID = index.defaultID.flatMap { id in
                index.backends.contains { $0.id == id } ? id : nil
            }
            let preferred = defaultBackendID ?? index.activeID
            activeBackendID = index.backends.contains { $0.id == preferred }
                ? preferred
                : index.backends[0].id
        }
        do {
            guard let state = try Persistence.load(backendID: activeBackendID) else {
                adoptLegacyBackendIfNeeded()
                return
            }
            conversations = state.conversations
            models = state.models
            serverURL = state.serverURL
            // The server list is authoritative for the address: editing an inactive
            // backend must take effect the next time it is opened.
            if let saved = backends.first(where: { $0.id == activeBackendID }), !saved.url.isEmpty {
                serverURL = saved.url
            }
            selectedID = state.selectedID
            appearance = AppAppearance.migrated(from: state.appearance)
            modelHealth = state.modelHealth ?? [:]
            defaultModelID = state.defaultModelID
            modelOrder = state.modelOrder ?? state.models.map { $0.id }
            if let savedBudget = state.imageTurnBudget {
                imageTurnBudget = min(max(savedBudget, 1), 12)
            }
            drafts = state.drafts ?? [:]
            queuedMessages = state.queuedMessages ?? []
            promptTemplates = state.promptTemplates ?? []
            favorites = state.favorites ?? []
            chatFontScale = ChatFontScale(rawValue: state.chatFontScale ?? "standard") ?? .standard
            conversationFolders = state.conversationFolders ?? []
            hasToken = Keychain.value(account: serverTokenAccount) != nil
            adoptLegacyBackendIfNeeded()
            let pendingItems = Persistence.loadPendingResults(backendID: activeBackendID)
            if !pendingItems.isEmpty {
                var merged = false
                for item in pendingItems {
                    if Self.applyPendingResult(item, to: &conversations) {
                        merged = true
                    }
                }
                Persistence.clearPendingResults(backendID: activeBackendID)
                if merged { persist() }
            }
        } catch {
            if let backup = Persistence.backupUnreadable(backendID: activeBackendID) {
                let message = "本地存档已损坏，原文件已备份为 \(backup.lastPathComponent)，不会覆盖你的旧数据。"
                lastError = message
                recoveryAlert = message
            } else {
                let message = "本地存档无法读取，请检查设备存储空间。"
                lastError = message
                recoveryAlert = message
            }
            hasToken = Keychain.value(account: serverTokenAccount) != nil
            adoptLegacyBackendIfNeeded()
        }
    }

    /// Builds before multi-server support only knew one gateway. Register it as the
    /// first backend entry so the settings list reflects what is already connected.
    private func adoptLegacyBackendIfNeeded() {
        guard backends.isEmpty, !serverURL.isEmpty else { return }
        backends = [Backend(id: BackendStore.legacyID,
                            name: BackendStore.defaultName(for: serverURL),
                            url: serverURL)]
        persistBackends()
    }

    // MARK: - Backends (machines)

    var activeBackend: Backend? {
        backends.first { $0.id == activeBackendID }
    }

    /// Probes every saved server concurrently and independently so one offline host
    /// never delays or hides the status of the others.
    func probeAllBackends() async {
        if Self.isDemoMode {
            for (offset, backend) in backends.enumerated() {
                backendHealth[backend.id] = BackendHealth(state: offset == 0 ? .online : .offline,
                                                          latencyMs: offset == 0 ? 38 : nil,
                                                          checkedAt: Date())
            }
            return
        }
        guard !probingBackends else { return }
        probingBackends = true
        defer { probingBackends = false }
        let snapshot = backends
        for backend in snapshot {
            backendHealth[backend.id] = BackendHealth(state: .checking,
                                                      latencyMs: backendHealth[backend.id]?.latencyMs,
                                                      checkedAt: backendHealth[backend.id]?.checkedAt)
        }
        let client = self.client
        await withTaskGroup(of: (String, BackendHealth).self) { group in
            for backend in snapshot {
                let account = BackendStore.tokenAccount(for: backend.id)
                let token = Keychain.value(account: account) ?? ""
                let url = backend.url
                let id = backend.id
                group.addTask {
                    guard !url.isEmpty, !token.isEmpty else {
                        return (id, BackendHealth(state: .unknown, latencyMs: nil, checkedAt: Date()))
                    }
                    let start = Date()
                    do {
                        _ = try await client.probeConnection(base: url, token: token)
                        let ms = max(1, Int((Date().timeIntervalSince(start) * 1000).rounded()))
                        return (id, BackendHealth(state: .online, latencyMs: ms, checkedAt: Date()))
                    } catch {
                        return (id, BackendHealth(state: .offline, latencyMs: nil, checkedAt: Date()))
                    }
                }
            }
            for await (id, health) in group {
                backendHealth[id] = health
            }
        }
    }

    private func persistBackends() {
        if Self.isDemoMode { return }
        BackendStore.save(BackendStore.Index(backends: backends,
                                             activeID: activeBackendID,
                                             defaultID: defaultBackendID))
    }

    private func recordActiveBackend(url: String) {
        if let index = backends.firstIndex(where: { $0.id == activeBackendID }) {
            backends[index].url = url
            if backends[index].name.isEmpty {
                backends[index].name = BackendStore.defaultName(for: url)
            }
        } else {
            backends.append(Backend(id: activeBackendID,
                                    name: BackendStore.defaultName(for: url),
                                    url: url))
        }
        persistBackends()
    }

    /// Drops every piece of in-memory state that belongs to the outgoing backend so
    /// the next `load()` can't leak one server's models or conversations into another.
    private func resetForBackendSwitch() {
        for (_, task) in tasks { task.cancel() }
        tasks.removeAll()
        streaming.removeAll()
        approvalSubmitting.removeAll()
        supportsRuns = false
        runsProbed = false
        gatewayCapabilities = GatewayCapabilities()
        supportsServerSessions = false
        serverSessions = []
        serverSessionsLoading = false
        serverSessionsError = nil
        skills = []
        toolsets = []
        skillBusy.removeAll()
        toolsetBusy.removeAll()
        toolsetsPendingRestart.removeAll()
        toolsetRestartBannerVisible = false
        capabilitiesLoading = false
        capabilitiesLoaded = false
        agents = []
        agentsLoaded = false
        agentsError = nil
        mcpServers = []
        mcpServersLoaded = false
        mcpServersError = nil
        memoryFiles = []
        memoryLoaded = false
        memoryError = nil
        capabilitiesError = nil
        jobs = []
        jobsLoading = false
        jobsLoaded = false
        jobsError = nil
        jobBusy.removeAll()
        lastError = nil
        notice = nil
        conversations = []
        models = []
        serverURL = ""
        hasToken = false
        selectedID = nil
        modelHealth = [:]
        defaultModelID = nil
        modelOrder = []
    }

    /// Makes another saved gateway active. The outgoing backend's state is written
    /// first, then the new backend's own state file and keychain key are loaded.
    func switchBackend(_ id: String) {
        guard id != activeBackendID, backends.contains(where: { $0.id == id }) else { return }
        persist()
        activeBackendID = id
        persistBackends()
        resetForBackendSwitch()
        load()
        if selectedID == nil || conversations.first(where: { $0.id == selectedID }) == nil {
            selectedID = activeConversations.first?.id
        }
        if conversations.isEmpty && hasToken && !serverURL.isEmpty {
            startNewConversation()
        }
        if !needsSetup {
            Task { await probeRunsIfNeeded() }
            resumePendingRuns()
            startInactiveBackendPoller()
        }
    }

    func renameBackend(_ id: String, name: String) {
        guard let index = backends.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        backends[index].name = trimmed
        persistBackends()
    }

    /// Marks a server as the one the app starts on. Switching inside the app is
    /// still allowed; this only decides which one is opened next launch.
    func setDefaultBackend(_ id: String) {
        guard backends.contains(where: { $0.id == id }) else { return }
        defaultBackendID = id
        persistBackends()
    }

    /// Edits a saved server. The address and key are verified when either changes;
    /// an empty token field keeps the key already in the keychain.
    func updateBackend(_ id: String, name: String, urlString: String, token: String) async -> String? {
        guard let index = backends.firstIndex(where: { $0.id == id }) else { return nil }
        let address = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HermesClient.endpointURL(base: address, path: "/v1/models") != nil else {
            return "API 地址格式不正确"
        }
        let newSecret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = newSecret.isEmpty
            ? (Keychain.value(account: BackendStore.tokenAccount(for: id)) ?? "")
            : newSecret
        guard !secret.isEmpty else { return "请填写访问密钥" }
        let old = backends[index]
        var fetched: [ModelEntry]?
        if old.url != address || !newSecret.isEmpty {
            do {
                let entries = try await fetchEntries(base: address, token: secret)
                guard !entries.isEmpty else {
                    return "网关没有返回任何模型，请检查地址与密钥"
                }
                fetched = entries
            } catch {
                return Self.friendly(error)
            }
        }
        if !newSecret.isEmpty,
           !Keychain.set(newSecret, account: BackendStore.tokenAccount(for: id)) {
            return "无法保存访问密钥"
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        backends[index].name = trimmedName.isEmpty ? BackendStore.defaultName(for: address) : trimmedName
        backends[index].url = address
        persistBackends()
        if id == activeBackendID {
            serverURL = address
            hasToken = true
            if let fetched {
                applyGatewayEntries(fetched)
                persist()
            }
        }
        return nil
    }

    /// Validates a new gateway before storing anything, so a typo never leaves an
    /// unreachable entry in the list. On success it becomes the active backend.
    func addBackend(name: String, urlString: String, token: String) async -> String? {
        let address = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HermesClient.endpointURL(base: address, path: "/v1/models") != nil else {
            return "API 地址格式不正确"
        }
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return "请填写访问密钥" }
        do {
            let entries = try await fetchEntries(base: address, token: secret)
            guard !entries.isEmpty else {
                return "网关没有返回任何模型，请检查地址与密钥"
            }
            let id = UUID().uuidString
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let backend = Backend(id: id,
                                  name: trimmedName.isEmpty ? BackendStore.defaultName(for: address) : trimmedName,
                                  url: address)
            guard Keychain.set(secret, account: BackendStore.tokenAccount(for: id)) else {
                return "无法保存访问密钥"
            }
            backends.append(backend)
            switchBackend(id)
            serverURL = address
            hasToken = true
            applyGatewayEntries(entries)
            if conversations.isEmpty { startNewConversation() }
            persist()
            Task { await probeRunsIfNeeded() }
            return nil
        } catch {
            return Self.friendly(error)
        }
    }

    /// R-09: Reorder saved servers and persist immediately.
    func moveBackends(from source: IndexSet, to destination: Int) {
        backends.move(fromOffsets: source, toOffset: destination)
        persistBackends()
    }

    /// R-09: Set or clear a server-level default model (nil falls back to global default).
    func setBackendDefaultModel(_ modelID: String?, for backendID: String) {
        guard let idx = backends.firstIndex(where: { $0.id == backendID }) else { return }
        backends[idx].defaultModelID = (modelID?.isEmpty == false) ? modelID : nil
        persistBackends()
    }

    /// R-09: Export server configurations (including default model & capability flags, no API keys).
    func exportServerConfigText() -> String? {
        let portable = backends.map { b in
            PortableServer(
                id: b.id,
                name: b.name,
                url: b.url,
                defaultModelID: b.defaultModelID,
                modelOrder: b.id == activeBackendID ? modelOrder : nil,
                capabilityOverrides: b.capabilityOverrides
            )
        }
        let file = ServerConfigurationFile(schemaVersion: 1, defaultServerID: defaultBackendID, servers: portable)
        guard let data = try? DataTransfer.encode(file) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// R-09: Import server configurations from JSON (merges new servers / updates metadata, never touches keys).
    func importServerConfigData(_ data: Data) throws -> String {
        let decoder = JSONDecoder()
        let config = try decoder.decode(ServerConfigurationFile.self, from: data)
        try config.validate()
        var added = 0
        var updated = 0
        for item in config.servers {
            if let idx = backends.firstIndex(where: { $0.id == item.id }) {
                backends[idx].name = item.name
                backends[idx].url = item.url
                backends[idx].defaultModelID = item.defaultModelID
                backends[idx].capabilityOverrides = item.capabilityOverrides
                updated += 1
            } else {
                backends.append(Backend(id: item.id,
                                        name: item.name,
                                        url: item.url,
                                        defaultModelID: item.defaultModelID,
                                        capabilityOverrides: item.capabilityOverrides))
                added += 1
            }
        }
        if let defID = config.defaultServerID, backends.contains(where: { $0.id == defID }) {
            defaultBackendID = defID
        }
        persistBackends()
        return "已导入服务器配置：新增 \(added) 台、更新 \(updated) 台（不含访问密钥）"
    }

    /// R-09: Removes a non-active gateway. Deleting the currently active server is blocked;
    /// callers can choose whether to delete or keep local history.
    func deleteBackend(_ id: String, deleteLocalHistory: Bool = true) -> String? {
        guard backends.count > 1 else { return "至少保留一个服务器" }
        guard id != activeBackendID else { return "无法删除当前正在使用的服务器，请先切换到其他服务器" }
        guard backends.contains(where: { $0.id == id }) else { return nil }
        backends.removeAll { $0.id == id }
        if defaultBackendID == id { defaultBackendID = nil }
        persistBackends()
        Keychain.delete(account: BackendStore.tokenAccount(for: id))
        if deleteLocalHistory {
            Persistence.remove(backendID: id)
        }
        return nil
    }
}

// MARK: - 1.30 Extensions (N-05 / N-09 / N-11 / N-14 / N-24)

struct CompareModelResult: Identifiable, Equatable {
    let id: String
    let modelID: String
    let modelLabel: String
    var text: String = ""
    var isStreaming: Bool = true
    var errorText: String? = nil
    var elapsedSeconds: Double? = nil
    var promptTokens: Int = 0
    var completionTokens: Int = 0
}

extension AppStore {
    func setReasoningEffort(_ effort: String?, for conversationID: String?) {
        guard let conversationID,
              let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].reasoningEffort = effort
        persist()
    }

    func updateConversationSettings(_ conversationID: String,
                                    systemPrompt: String?,
                                    temperature: Double?,
                                    maxTokens: Int?,
                                    reasoningEffort: String?,
                                    autoTitle: Bool?,
                                    sendWithReturn: Bool?,
                                    streamEnabled: Bool?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let cleanedPrompt = systemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        conversations[idx].systemPrompt = (cleanedPrompt?.isEmpty == true) ? nil : cleanedPrompt
        conversations[idx].temperature = temperature
        conversations[idx].maxTokens = maxTokens
        conversations[idx].reasoningEffort = reasoningEffort
        conversations[idx].autoTitle = autoTitle
        conversations[idx].sendWithReturn = sendWithReturn
        conversations[idx].streamEnabled = streamEnabled
        persist()
    }

    func resetConversationSettings(_ conversationID: String) {
        updateConversationSettings(conversationID,
                                   systemPrompt: nil,
                                   temperature: nil,
                                   maxTokens: nil,
                                   reasoningEffort: nil,
                                   autoTitle: nil,
                                   sendWithReturn: nil,
                                   streamEnabled: nil)
    }

    // MARK: - N-14 Folders & Tags

    func createFolder(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !conversationFolders.contains(trimmed) else { return }
        conversationFolders.append(trimmed)
        persist()
    }

    func renameFolder(from oldName: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, oldName != trimmed else { return }
        if let idx = conversationFolders.firstIndex(of: oldName) {
            conversationFolders[idx] = trimmed
        }
        for i in conversations.indices where conversations[i].folderName == oldName {
            conversations[i].folderName = trimmed
        }
        persist()
    }

    func deleteFolder(_ name: String) {
        conversationFolders.removeAll { $0 == name }
        for i in conversations.indices where conversations[i].folderName == name {
            conversations[i].folderName = nil
        }
        persist()
    }

    func setConversationFolder(_ conversationID: String, folder: String?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].folderName = folder
        persist()
    }

    func setConversationTags(_ conversationID: String, tags: [String]) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let cleaned = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        conversations[idx].tags = cleaned.isEmpty ? nil : cleaned
        persist()
    }

    // MARK: - N-11 Side-by-side Multi-Model Compare

    func cancelCompare() {
        for t in compareTasks { t.cancel() }
        compareTasks.removeAll()
        isComparing = false
    }

    func runSideBySideCompare(prompt: String, modelA: ModelEntry, modelB: ModelEntry) {
        cancelCompare()
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isComparing = true
        compareResults = [
            CompareModelResult(id: "A", modelID: modelA.id, modelLabel: modelA.displayName),
            CompareModelResult(id: "B", modelID: modelB.id, modelLabel: modelB.displayName)
        ]

        let conv = currentConversation ?? Conversation()
        for (idx, entry) in [modelA, modelB].enumerated() {
            let resultID = idx == 0 ? "A" : "B"
            let task = Task { [weak self] in
                guard let self else { return }
                let started = Date()
                guard let ep = self.endpoint(for: entry, conversation: conv) else {
                    self.updateCompareResult(id: resultID) {
                        $0.isStreaming = false
                        $0.errorText = "未配置密钥或地址"
                    }
                    self.refreshCompareDone()
                    return
                }
                let payload: [[String: Any]] = [["role": "user", "content": trimmed]]
                do {
                    for try await ev in self.client.streamChat(endpoint: ep, messages: payload) {
                        if Task.isCancelled { break }
                        switch ev {
                        case let .delta(chunk):
                            self.updateCompareResult(id: resultID) { $0.text += chunk }
                        case let .usage(promptTok, compTok, _, _, _):
                            self.updateCompareResult(id: resultID) {
                                $0.promptTokens = promptTok
                                $0.completionTokens = compTok
                            }
                        case .served, .done:
                            break
                        }
                    }
                    let elapsed = Date().timeIntervalSince(started)
                    self.updateCompareResult(id: resultID) {
                        $0.isStreaming = false
                        $0.elapsedSeconds = elapsed
                    }
                } catch is CancellationError {
                    self.updateCompareResult(id: resultID) { $0.isStreaming = false }
                } catch {
                    let elapsed = Date().timeIntervalSince(started)
                    self.updateCompareResult(id: resultID) {
                        $0.isStreaming = false
                        $0.elapsedSeconds = elapsed
                        $0.errorText = Self.friendly(error)
                    }
                }
                self.refreshCompareDone()
            }
            compareTasks.append(task)
        }
    }

    private func updateCompareResult(id: String, _ mutate: (inout CompareModelResult) -> Void) {
        guard let idx = compareResults.firstIndex(where: { $0.id == id }) else { return }
        mutate(&compareResults[idx])
    }

    private func refreshCompareDone() {
        if compareResults.allSatisfy({ !$0.isStreaming }) {
            isComparing = false
        }
    }

    func adoptCompareResult(_ result: CompareModelResult, prompt: String) {
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if currentConversation == nil { startNewConversation() }
        guard let id = selectedID,
              let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].messages.append(ChatMessage(role: .user, text: prompt))
        conversations[idx].messages.append(ChatMessage(role: .assistant, text: trimmed, servedModel: result.modelID))
        conversations[idx].updatedAt = Date()
        persist()
        notice = "已采纳「\(result.modelLabel)」的回复"
    }

    // MARK: - N-24 Multi-server Fallback Suggestion

    func evaluateFallbackBackendSuggestion() {
        guard backends.count > 1 else {
            suggestedFallbackBackend = nil
            return
        }
        suggestedFallbackBackend = backends.first { b in
            b.id != activeBackendID && backendHealth[b.id]?.state == .online
        } ?? backends.first { $0.id != activeBackendID }
    }
}
