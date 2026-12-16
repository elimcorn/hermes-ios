import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import ChunUI

/// Settings hub built with ChunUI CCFormSection / CCSegmentedControl, unified 24pt icon rows (N-08),
/// capability-gated Agents / MCP / Memory routes (N-01 / N-06), two-level sub-pages,
/// imperative BottomAlert confirmations, and UIKit share sheets.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var appLock = AppLockManager.shared

    @State private var route: Route = .root
    @State private var showBackupPicker = false

    // R-05 Storage & Media Cache
    @State private var mediaCacheSizeText: String = "计算中…"

    // R-10 Notifications
    @AppStorage(LocalNotifications.enabledKey) private var notificationsEnabled = true
    @AppStorage(LocalNotifications.jobFailureKey) private var jobFailureNotifications = true
    @AppStorage(LocalNotifications.jobCompletionKey) private var jobCompletionNotifications = false
    @AppStorage(LocalNotifications.showPreviewKey) private var notificationShowPreview = true
    @AppStorage(LiveActivityManager.enabledKey) private var liveActivityEnabled = false
    @AppStorage(AppGroupStore.hideWidgetPreviewsKey) private var hideWidgetPreviews = false
    @AppStorage(LocalNotifications.quietEnabledKey) private var quietEnabled = false
    @AppStorage(LocalNotifications.quietStartKey) private var quietStart = "23:00"
    @AppStorage(LocalNotifications.quietEndKey) private var quietEnd = "08:00"
    @State private var notificationAuthStatus: UNAuthorizationStatus = .authorized

    @StateObject private var updates = UpdateChecker.shared

    enum Route {
        case root
        case models
        case conversation
        case archive
        case server
        case capabilities
        case routines
        case agents
        case mcpServers
        case memory
        case servers
        case storage
        case notifications
        case diagnostics
        case usageStats
        case favorites
        case promptTemplates
    }

    var body: some View {
        ZStack {
            Color.cc.background.ignoresSafeArea()

            switch route {
            case .root:
                rootView
            case .models:
                ModelManagementView(onBack: { route = .root })
                    .environmentObject(store)
            case .conversation:
                conversationSubpage
            case .archive:
                ArchiveView(onBack: { route = .root })
                    .environmentObject(store)
            case .server:
                ConnectView(isFirstRun: false, onFinished: { route = .root })
                    .environmentObject(store)
            case .capabilities:
                CapabilitiesView(onBack: { route = .root })
                    .environmentObject(store)
            case .routines:
                RoutinesView(onBack: { route = .root })
                    .environmentObject(store)
            case .agents:
                AgentsView(onBack: { route = .root })
                    .environmentObject(store)
            case .mcpServers:
                MCPServersView(onBack: { route = .root })
                    .environmentObject(store)
            case .memory:
                MemoryView(onBack: { route = .root })
                    .environmentObject(store)
            case .servers:
                BackendsView(onBack: { route = .root })
                    .environmentObject(store)
            case .storage:
                storageSubpage
            case .notifications:
                notificationsSubpage
            case .diagnostics:
                diagnosticsSubpage
            case .usageStats:
                UsageStatsView(onBack: { route = .root })
                    .environmentObject(store)
            case .favorites:
                FavoritesView(onBack: { route = .root })
                    .environmentObject(store)
            case .promptTemplates:
                PromptTemplatesView(onBack: { route = .root })
                    .environmentObject(store)
            }
        }
        .fileImporter(isPresented: $showBackupPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let package = try DataTransfer.decodeBackup(Data(contentsOf: url))
                AppHelper.shared.showBottomAlert(
                    title: "导入备份？",
                    message: "\(package.conversationCount) 个对话、\(package.servers.count) 台服务器。系统会先备份当前数据；备份不含访问密钥。",
                    actions: [
                        CCAlertAction(title: "导入并替换本机存档", role: .destructive) {
                            do {
                                let msg = try store.importBackupData(try DataTransfer.encode(package))
                                CCToastCenter.shared.show(.success, msg)
                            } catch {
                                CCToastCenter.shared.show(.error, "备份导入失败：\(error.localizedDescription)")
                            }
                        }
                    ]
                )
            } catch {
                CCToastCenter.shared.show(.error, "无法导入备份：\(error.localizedDescription)")
            }
        }
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-uiDemoConnect") { route = .server }
            if args.contains("-uiDemoCapabilities") { route = .capabilities }
            if args.contains("-uiDemoRoutines") { route = .routines }
            if args.contains("-uiDemoAgents") { route = .agents }
            if args.contains("-uiDemoMCP") { route = .mcpServers }
            if args.contains("-uiDemoMemory") { route = .memory }
            if args.contains("-uiDemoArchive") { route = .archive }
            if args.contains("-uiDemoServers") { route = .servers }
            if args.contains("-uiDemoConversation") { route = .conversation }
            if args.contains("-uiDemoStorage") { route = .storage }
            if args.contains("-uiDemoNotifications") { route = .notifications }
            if args.contains("-uiDemoDiagnostics") { route = .diagnostics }
        }
        .task {
            await refreshStorageAndNotificationStatus()
        }
    }

    private func refreshStorageAndNotificationStatus() async {
        mediaCacheSizeText = MediaCache.shared.formattedSize()
        notificationAuthStatus = await LocalNotifications.authorizationStatus()
    }

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Hermes Panel \(version) (\(build))"
    }

    private var notificationSummaryText: String {
        if notificationAuthStatus == .denied { return "未授权" }
        if !notificationsEnabled && !jobFailureNotifications { return "已关闭" }
        if quietEnabled { return "免打扰 \(quietStart)–\(quietEnd)" }
        return "已开启"
    }

    private var mcpSummaryText: String? {
        guard store.mcpServersLoaded else { return nil }
        let enabledCount = store.mcpServers.filter(\.enabled).count
        return "\(enabledCount)/\(store.mcpServers.count)"
    }

    // MARK: - Unified N-08 Row Component

    private func settingsRow(
        _ title: String,
        systemImage: String,
        iconTint: Color = .cc.mutedForeground,
        subtitle: String? = nil,
        value: String? = nil,
        valueTruncation: Text.TruncationMode = .tail,
        chevron: Bool = true,
        destructive: Bool = false,
        divider: Bool = true,
        action: (() -> Void)? = nil
    ) -> some View {
        let rowContent = HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(destructive ? Color.cc.destructive : iconTint)
                .frame(width: 24, height: 24, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(destructive ? Color.cc.destructive : Color.cc.foreground)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                        .lineLimit(2)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            if let value, !value.isEmpty {
                Text(value)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .lineLimit(1)
                    .truncationMode(valueTruncation)
            }

            if chevron {
                PikaIcon(PikaIcon.Name.chevronRight, size: 16, color: .cc.mutedForeground.opacity(0.65))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, subtitle == nil ? 0 : 10)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle()
                    .fill(Color.cc.border)
                    .frame(height: 0.5)
                    .padding(.leading, 52)
            }
        }

        return Group {
            if let action {
                Button(action: action) {
                    rowContent
                }
                .buttonStyle(CCFormRowPressStyle())
            } else {
                rowContent
            }
        }
    }

    // MARK: - Root Hub (N-08 Visual Polish + N-01/N-06 Capability-Gated Rows)

    private var rootView: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "设置", trailingTitle: "完成", onTrailing: {
                AppHelper.shared.dismissSheet()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // 1. 外观（主题 + 聊天字号合并为一组）
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle("外观")
                        CCSegmentedControl(
                            selection: Binding(
                                get: { store.appearance },
                                set: { store.setAppearance($0) }
                            ),
                            items: AppAppearance.allCases.map { ($0, $0.title) }
                        )
                        .accessibilityIdentifier("settings.appearance")

                        CCSegmentedControl(
                            selection: Binding(
                                get: { store.chatFontScale },
                                set: { store.setChatFontScale($0) }
                            ),
                            items: ChatFontScale.allCases.map { ($0, $0.title) }
                        )
                        .accessibilityIdentifier("settings.fontScale")
                    }

                    if appLock.canUseAppLock {
                        CCFormSection("安全") {
                            HStack(spacing: 12) {
                                Image(systemName: "faceid")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(Color.cc.primary)
                                    .frame(width: 24, height: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("应用锁")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text("切回前台时使用 \(appLock.biometricLabel) 验证")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: Binding(
                                    get: { appLock.isEnabled },
                                    set: { newValue in
                                        Task {
                                            let ok = await appLock.setEnabled(newValue)
                                            if ok {
                                                CCToastCenter.shared.show(.success, newValue ? "已开启应用锁" : "已关闭应用锁")
                                            } else if let err = appLock.authError {
                                                CCToastCenter.shared.show(.error, err)
                                            }
                                        }
                                    }
                                ))
                                .labelsHidden()
                                .tint(Color.cc.primary)
                                .accessibilityIdentifier("settings.applock")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(minHeight: 52)
                        }
                    }

                    // 3. 对话与模型
                    CCFormSection("对话与模型") {
                        settingsRow(
                            "模型管理",
                            systemImage: "sparkles",
                            value: "\(store.models.count)"
                        ) {
                            route = .models
                        }
                        .accessibilityIdentifier("settings.models")

                        settingsRow(
                            "对话设置",
                            systemImage: "bubble.left.and.bubble.right",
                            value: "保留 \(store.imageTurnBudget) 轮图片"
                        ) {
                            route = .conversation
                        }
                        .accessibilityIdentifier("settings.conversation")

                        settingsRow(
                            "提示词模板",
                            systemImage: "text.badge.star",
                            value: "\(store.promptTemplates.count)"
                        ) {
                            route = .promptTemplates
                        }
                        .accessibilityIdentifier("settings.promptTemplates")

                        settingsRow(
                            "收藏消息",
                            systemImage: "star",
                            value: "\(store.favorites.count)"
                        ) {
                            route = .favorites
                        }
                        .accessibilityIdentifier("settings.favorites")

                        settingsRow(
                            "用量统计",
                            systemImage: "chart.bar",
                            divider: false
                        ) {
                            route = .usageStats
                        }
                        .accessibilityIdentifier("settings.usageStats")
                    }

                    // 4. 功能（智能体 / MCP / 记忆按 capabilities 门控显示）
                    CCFormSection("功能") {
                        if store.gatewayCapabilities.agentsAPI {
                            settingsRow(
                                "智能体",
                                systemImage: "person.crop.circle",
                                value: store.agentsLoaded ? "\(store.agents.count)" : nil
                            ) {
                                route = .agents
                            }
                            .accessibilityIdentifier("settings.agents")
                        }

                        if store.gatewayCapabilities.mcpAPI {
                            settingsRow(
                                "MCP 服务器",
                                systemImage: "point.3.connected.trianglepath.dotted",
                                value: mcpSummaryText
                            ) {
                                route = .mcpServers
                            }
                            .accessibilityIdentifier("settings.mcp")
                        }

                        if store.gatewayCapabilities.memoryReadAPI {
                            settingsRow(
                                "记忆",
                                systemImage: "brain",
                                value: "2 个文件"
                            ) {
                                route = .memory
                            }
                            .accessibilityIdentifier("settings.memory")
                        }

                        settingsRow(
                            "技能与工具",
                            systemImage: "wrench.and.screwdriver",
                            value: store.capabilitiesLoaded ? "\(store.skills.count) / \(store.toolsets.count)" : nil
                        ) {
                            route = .capabilities
                        }
                        .accessibilityIdentifier("settings.capabilities")

                        settingsRow(
                            "定时任务",
                            systemImage: "clock",
                            value: store.jobsLoaded ? "\(store.jobs.count)" : nil
                        ) {
                            route = .routines
                        }
                        .accessibilityIdentifier("settings.routines")

                        settingsRow(
                            "已归档的对话",
                            systemImage: "archivebox",
                            value: "\(store.archivedConversations.count)",
                            divider: false
                        ) {
                            route = .archive
                        }
                        .accessibilityIdentifier("settings.archive")
                    }

                    // 5. 本机（含原服务器与 Hermes 版本行，N-31）
                    CCFormSection(
                        "本机",
                        footer: "最低客户端版本：\(GatewayCapabilities.minimumVersion)\n协议要求：\(GatewayCapabilities.requiredProtocol)"
                    ) {
                        let versionValue = store.gatewayCapabilities.version ?? "未提供"
                        settingsRow(
                            "Hermes 版本",
                            systemImage: "cpu",
                            value: versionValue,
                            valueTruncation: .middle,
                            chevron: false
                        ) {
                            guard let v = store.gatewayCapabilities.version, !v.isEmpty else { return }
                            UIPasteboard.general.string = v
                            CCToastCenter.shared.show(.success, "已复制 Hermes 版本")
                        }
                        .accessibilityIdentifier("settings.hermesVersion")

                        settingsRow(
                            "服务器",
                            systemImage: "server.rack",
                            value: serverDetail,
                            valueTruncation: .middle
                        ) {
                            route = .servers
                        }
                        .accessibilityIdentifier("settings.servers")
                        settingsRow(
                            "存储",
                            systemImage: "internaldrive",
                            value: mediaCacheSizeText
                        ) {
                            route = .storage
                        }
                        .accessibilityIdentifier("settings.storage")

                        settingsRow(
                            "通知",
                            systemImage: "bell",
                            value: notificationSummaryText
                        ) {
                            route = .notifications
                        }
                        .accessibilityIdentifier("settings.notifications")

                        settingsRow(
                            "诊断与更新",
                            systemImage: "stethoscope",
                            iconTint: updates.available != nil ? .cc.primary : .cc.mutedForeground,
                            value: updates.available != nil ? "有新版本" : nil,
                            divider: false
                        ) {
                            route = .diagnostics
                        }
                        .accessibilityIdentifier("settings.diagnostics")
                    }

                    Text(appVersionText)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
        }
    }

    // MARK: - Sub-page: 对话设置

    @State private var convPromptDraft: String = ""
    @State private var convTempEnabled: Bool = false
    @State private var convTempValue: Double = 0.7
    @State private var convMaxTokensText: String = ""
    @State private var convEffort: String = ""
    @State private var convAutoTitle: Bool = true
    @State private var convSendWithReturn: Bool = false
    @State private var convStreamEnabled: Bool = true
    @ObservedObject private var speech = SpeechSpeaker.shared

    private var conversationSubpage: some View {
        let conv = store.currentConversation
        let isServer = conv?.serverSessionID != nil
        return VStack(spacing: 0) {
            DarkHeader(title: "对话设置", leadingTitle: "返回", onLeading: {
                if let conv {
                    store.updateConversationSettings(
                        conv.id,
                        systemPrompt: isServer ? conv.systemPrompt : convPromptDraft,
                        temperature: isServer ? conv.temperature : (convTempEnabled ? convTempValue : nil),
                        maxTokens: isServer ? conv.maxTokens : Int(convMaxTokensText.trimmingCharacters(in: .whitespaces)),
                        reasoningEffort: convEffort.isEmpty ? nil : convEffort,
                        autoTitle: convAutoTitle,
                        sendWithReturn: convSendWithReturn,
                        streamEnabled: isServer ? conv.streamEnabled : convStreamEnabled
                    )
                }
                route = .root
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CCFormSection(
                        "图片上下文（全局）",
                        footer: "仅控制发送给模型的最近图片轮数，本地消息中的原图不会被删除。"
                    ) {
                        imageBudgetRow
                    }

                    if let conv {
                        CCFormSection(
                            "当前对话参数",
                            footer: isServer
                                ? "当前为服务器会话，系统提示词与采样参数由服务端会话配置托管。"
                                : "以下设置仅对当前对话「\(conv.title)」生效，重启后保留。"
                        ) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("系统提示词（仅当前对话）")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                TextField("留空则使用网关默认提示词", text: $convPromptDraft, axis: .vertical)
                                    .lineLimit(2...5)
                                    .font(.cc.sm)
                                    .foregroundStyle(Color.cc.foreground)
                                    .disabled(isServer)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .opacity(isServer ? 0.5 : 1)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("自定义温度（Temperature）")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text(convTempEnabled ? String(format: "%.1f", convTempValue) : "跟随模型默认")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer()
                                Toggle("", isOn: $convTempEnabled)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .disabled(isServer)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .opacity(isServer ? 0.5 : 1)

                            if convTempEnabled && !isServer {
                                Slider(value: $convTempValue, in: 0...2, step: 0.1)
                                    .tint(Color.cc.primary)
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 8)
                            }

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                Text("最大输出 Token")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                TextField("默认", text: $convMaxTokensText)
                                    .keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 90)
                                    .disabled(isServer)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .opacity(isServer ? 0.5 : 1)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                Text("思考深度")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                Picker("思考深度", selection: $convEffort) {
                                    Text("默认").tag("")
                                    ForEach(["none", "minimal", "low", "medium", "high", "xhigh"], id: \.self) { lv in
                                        Text(lv).tag(lv)
                                    }
                                }
                                .pickerStyle(.menu)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                Text("自动生成对话标题")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                Toggle("", isOn: $convAutoTitle)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                Text("回车键直接发送")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                Toggle("", isOn: $convSendWithReturn)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                Text("流式输出显示")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                Toggle("", isOn: $convStreamEnabled)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .disabled(isServer)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .opacity(isServer ? 0.5 : 1)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            Button {
                                store.resetConversationSettings(conv.id)
                                convPromptDraft = ""
                                convTempEnabled = false
                                convTempValue = 0.7
                                convMaxTokensText = ""
                                convEffort = ""
                                convAutoTitle = true
                                convSendWithReturn = false
                                convStreamEnabled = true
                                CCToastCenter.shared.show(.success, "已恢复默认对话设置")
                            } label: {
                                Text("恢复当前对话默认设置")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.destructive)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    CCFormSection("朗读设置（N-12）") {
                        HStack {
                            Text("自动朗读新回复")
                                .font(.body)
                                .foregroundStyle(Color.cc.foreground)
                            Spacer()
                            Toggle("", isOn: $speech.autoSpeakEnabled)
                                .labelsHidden()
                                .tint(Color.cc.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                        HStack {
                            Text("朗读时保持屏幕常亮")
                                .font(.body)
                                .foregroundStyle(Color.cc.foreground)
                            Spacer()
                            Toggle("", isOn: $speech.keepScreenAwake)
                                .labelsHidden()
                                .tint(Color.cc.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("朗读语速")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Spacer()
                                Text(String(format: "%.2fx", speech.rate * 2))
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            }
                            Slider(value: $speech.rate, in: 0.35...0.65, step: 0.05)
                                .tint(Color.cc.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .onAppear {
                if let conv {
                    convPromptDraft = conv.systemPrompt ?? ""
                    convTempEnabled = conv.temperature != nil
                    convTempValue = conv.temperature ?? 0.7
                    convMaxTokensText = conv.maxTokens.map(String.init) ?? ""
                    convEffort = conv.reasoningEffort ?? ""
                    convAutoTitle = conv.autoTitle ?? true
                    convSendWithReturn = conv.sendWithReturn ?? false
                    convStreamEnabled = conv.streamEnabled ?? true
                }
            }
        }
    }

    // MARK: - Sub-page: 存储

    private var storageSubpage: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "存储", leadingTitle: "返回", onLeading: {
                route = .root
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CCFormSection(
                        "本机缓存与草稿",
                        footer: "清理缓存不会影响服务器会话与本地文字聊天记录。"
                    ) {
                        settingsRow(
                            "清理媒体缓存",
                            systemImage: "photo.stack",
                            value: mediaCacheSizeText,
                            chevron: false
                        ) {
                            AppHelper.shared.showBottomAlert(
                                title: "清理媒体缓存？",
                                message: "仅删除本机下载的图片、音频和视频缓存，不影响聊天文字记录和服务器文件。",
                                actions: [
                                    CCAlertAction(title: "清理媒体缓存", role: .destructive) {
                                        MediaCache.shared.clearAll()
                                        mediaCacheSizeText = MediaCache.shared.formattedSize()
                                        CCToastCenter.shared.show(.success, "已清理媒体缓存")
                                    }
                                ]
                            )
                        }
                        .accessibilityIdentifier("settings.storage.clearMedia")

                        settingsRow(
                            "清空未发送草稿",
                            systemImage: "doc.text",
                            value: "\(store.drafts.count) 条",
                            chevron: false,
                            divider: false
                        ) {
                            guard !store.drafts.isEmpty else { return }
                            AppHelper.shared.showBottomAlert(
                                title: "清空全部未发送草稿？",
                                message: "将清除当前服务器下所有对话中尚未发送的输入草稿。",
                                actions: [
                                    CCAlertAction(title: "清空草稿", role: .destructive) {
                                        store.clearAllDrafts()
                                        CCToastCenter.shared.show(.success, "已清空未发送草稿")
                                    }
                                ]
                            )
                        }
                        .opacity(store.drafts.isEmpty ? 0.5 : 1)
                        .accessibilityIdentifier("settings.storage.clearDrafts")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
        }
        .task {
            mediaCacheSizeText = MediaCache.shared.formattedSize()
        }
    }

    // MARK: - Sub-page: 通知

    private var notificationsSubpage: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "通知", leadingTitle: "返回", onLeading: {
                route = .root
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    notificationsSection

                    CCFormSection("高级通知与实时活动") {
                        VStack(spacing: 0) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("通知显示回复摘要")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text("关闭后仅提示“有一条新回复”，隐藏正文前 80 字")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: $notificationShowPreview)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .accessibilityValue(notificationShowPreview ? "已开启" : "已关闭")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("定时任务完成通知")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text("定时任务成功完成时也发送本地通知")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: $jobCompletionNotifications)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .accessibilityValue(jobCompletionNotifications ? "已开启" : "已关闭")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("后台运行灵动岛 / 实时活动")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text("切后台时在锁屏与灵动岛显示生成进度（默认关闭）")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: $liveActivityEnabled)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .accessibilityValue(liveActivityEnabled ? "已开启" : "已关闭")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)

                            Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("桌面小组件隐藏正文预览")
                                        .font(.body)
                                        .foregroundStyle(Color.cc.foreground)
                                    Text("仅显示对话标题，不展示最近消息内容")
                                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                }
                                Spacer(minLength: 8)
                                Toggle("", isOn: $hideWidgetPreviews)
                                    .labelsHidden()
                                    .tint(Color.cc.primary)
                                    .onChange(of: hideWidgetPreviews) { _, _ in
                                        store.syncWidgetSnapshot()
                                    }
                                    .accessibilityValue(hideWidgetPreviews ? "已开启" : "已关闭")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
        }
        .task {
            notificationAuthStatus = await LocalNotifications.authorizationStatus()
        }
    }

    // MARK: - Sub-page: 诊断与更新

    private var diagnosticsSubpage: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "诊断与更新", leadingTitle: "返回", onLeading: {
                route = .root
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let update = updates.available {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("发现新版本 Build \(update.build)")
                                .ccText(font: .cc.baseBold, color: .cc.foreground)
                            Text(update.releaseNotes)
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            HStack {
                                Link("在浏览器中下载", destination: update.downloadURL)
                                    .font(.cc.smBold)
                                    .foregroundStyle(Color.cc.primary)
                                Spacer()
                                Button("跳过此版本") { updates.skip() }
                                    .font(.cc.sm)
                                    .foregroundStyle(Color.cc.mutedForeground)
                            }
                        }
                        .padding(14)
                        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                        .accessibilityIdentifier("settings.update.available")
                    }

                    CCFormSection("应用内更新") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("自动检查更新")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Text(updates.lastStatusText ?? "每日最多检查一次")
                                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { UpdateChecker.isAutoCheckEnabled },
                                set: { UpdateChecker.isAutoCheckEnabled = $0 }
                            ))
                            .labelsHidden()
                            .tint(Color.cc.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)

                        settingsRow(
                            updates.isChecking ? "正在检查更新…" : "立即检查更新",
                            systemImage: "arrow.triangle.2.circlepath",
                            chevron: false,
                            divider: false
                        ) {
                            Task { await updates.check(force: true) }
                        }
                        .accessibilityIdentifier("settings.update.checkNow")
                    }

                    CCFormSection("诊断日志") {
                        settingsRow(
                            "导出诊断信息",
                            systemImage: "square.and.arrow.up",
                            subtitle: "最近 500 条脱敏事件",
                            chevron: false
                        ) {
                            ChunUIBridge.presentShareSheet(items: [Diagnostics.shared.export()])
                        }
                        .accessibilityIdentifier("settings.diagnostics.export")

                        settingsRow(
                            "分享异常退出诊断",
                            systemImage: "exclamationmark.bubble",
                            subtitle: "MetricKit 本机记录",
                            chevron: false
                        ) {
                            ChunUIBridge.presentShareSheet(items: [CrashDiagnostics.export()])
                        }
                        .accessibilityIdentifier("settings.crash.export")

                        settingsRow(
                            "清空诊断日志",
                            systemImage: "trash",
                            subtitle: "仅清除本机日志",
                            chevron: false,
                            destructive: true,
                            divider: false
                        ) {
                            AppHelper.shared.showBottomAlert(
                                title: "清空本机诊断日志？",
                                message: "仅删除本机诊断记录，不影响对话与设置。",
                                actions: [
                                    CCAlertAction(title: "清空", role: .destructive) {
                                        Diagnostics.shared.clear()
                                        CCToastCenter.shared.show(.success, "已清空诊断日志")
                                    }
                                ]
                            )
                        }
                        .accessibilityIdentifier("settings.diagnostics.clear")
                    }

                    CCFormSection("数据备份") {
                        settingsRow(
                            "导出完整备份",
                            systemImage: "externaldrive.badge.plus",
                            subtitle: "会话、设置和服务器信息，不含密钥",
                            chevron: false
                        ) {
                            do {
                                let data = try store.exportBackupData()
                                let url = FileManager.default.temporaryDirectory.appendingPathComponent("HermesPanel-Backup.json")
                                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                                ChunUIBridge.presentShareSheet(items: [url])
                            } catch {
                                CCToastCenter.shared.show(.error, "备份导出失败：\(error.localizedDescription)")
                            }
                        }
                        .accessibilityIdentifier("settings.backup.export")

                        settingsRow(
                            "导入备份",
                            systemImage: "tray.and.arrow.down",
                            subtitle: "导入前自动备份现有数据",
                            chevron: false,
                            divider: false
                        ) {
                            showBackupPicker = true
                        }
                        .accessibilityIdentifier("settings.backup.import")
                    }

                    Text(appVersionText)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
        }
    }

    // MARK: - R-10 Notifications Section

    private var notificationsSection: some View {
        CCFormSection(
            "通知",
            footer: "免打扰时段内通知保持静音；同一对话 10 分钟内完成多次回复会自动合并提示。"
        ) {
            if notificationAuthStatus == .denied {
                settingsRow(
                    "系统通知权限已关闭",
                    systemImage: "bell.slash",
                    iconTint: .cc.warning,
                    value: "去设置"
                ) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .accessibilityIdentifier("settings.notifications.denied")
            }

            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.cc.mutedForeground)
                    .frame(width: 24, height: 24)
                Text("后台任务完成通知")
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                Spacer()
                Toggle("", isOn: $notificationsEnabled)
                    .labelsHidden()
                    .tint(Color.cc.primary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 52)
            }
            .accessibilityIdentifier("settings.notifications.completion")

            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.cc.mutedForeground)
                    .frame(width: 24, height: 24)
                Text("定时任务失败通知")
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                Spacer()
                Toggle("", isOn: $jobFailureNotifications)
                    .labelsHidden()
                    .tint(Color.cc.primary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 52)
            }
            .accessibilityIdentifier("settings.notifications.jobFailure")

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "moon")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.cc.mutedForeground)
                        .frame(width: 24, height: 24)
                    Text("免打扰时段")
                        .ccText(font: .cc.baseBold, color: .cc.foreground)
                    Spacer()
                    Toggle("", isOn: $quietEnabled)
                        .labelsHidden()
                        .tint(Color.cc.primary)
                }
                .accessibilityIdentifier("settings.notifications.quiet")

                if quietEnabled {
                    Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 36)
                    HStack {
                        Text("开始时间")
                            .ccText(font: .cc.base, color: .cc.foreground)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietStart), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .padding(.leading, 36)
                    HStack {
                        Text("结束时间")
                            .ccText(font: .cc.base, color: .cc.foreground)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietEnd), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .padding(.leading, 36)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func timeBinding(for stored: Binding<String>) -> Binding<Date> {
        Binding<Date>(
            get: {
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                return formatter.date(from: stored.wrappedValue) ?? Date()
            },
            set: { date in
                let formatter = DateFormatter()
                formatter.dateFormat = "HH:mm"
                formatter.locale = Locale(identifier: "en_US_POSIX")
                stored.wrappedValue = formatter.string(from: date)
            }
        )
    }

    /// Shows the active server's name, or the bare host name when falling back to URL (N-08).
    private var serverDetail: String {
        if let active = store.activeBackend {
            let name = active.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
            return Self.hostOnly(active.url)
        }
        return store.serverURL.isEmpty ? "未连接" : Self.hostOnly(store.serverURL)
    }

    private static func hostOnly(_ raw: String) -> String {
        if let host = URL(string: raw)?.host, !host.isEmpty {
            return host
        }
        return raw
    }

    private var imageBudgetRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 18))
                .foregroundStyle(Color.cc.mutedForeground)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text("历史图片保留轮数")
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                Text("更早的图片发送时以文字占位替代，原图仍保留在本地")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
            }
            Spacer(minLength: 8)
            Stepper(
                value: Binding(
                    get: { store.imageTurnBudget },
                    set: { store.setImageTurnBudget($0) }
                ),
                in: 1...12
            ) {
                Text("\(store.imageTurnBudget) 轮")
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
            }
            .fixedSize()
            .accessibilityIdentifier("settings.imageBudget")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
