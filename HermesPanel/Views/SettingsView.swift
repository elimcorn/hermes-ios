import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import ChunUI

/// Settings screen built with ChunUI CCFormSection / CCFormRow / CCSegmentedControl,
/// imperative BottomAlert confirmations, and UIKit share sheets.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var route: Route = .root
    @State private var showBackupPicker = false

    // R-05 Storage & Media Cache
    @State private var mediaCacheSizeText: String = "计算中…"

    // R-10 Notifications
    @AppStorage(LocalNotifications.enabledKey) private var notificationsEnabled = true
    @AppStorage(LocalNotifications.jobFailureKey) private var jobFailureNotifications = true
    @AppStorage(LocalNotifications.quietEnabledKey) private var quietEnabled = false
    @AppStorage(LocalNotifications.quietStartKey) private var quietStart = "23:00"
    @AppStorage(LocalNotifications.quietEndKey) private var quietEnd = "08:00"
    @State private var notificationAuthStatus: UNAuthorizationStatus = .authorized

    @StateObject private var updates = UpdateChecker.shared

    enum Route {
        case root
        case models
        case archive
        case server
        case capabilities
        case routines
        case servers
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
            case .servers:
                BackendsView(onBack: { route = .root })
                    .environmentObject(store)
            }
        }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-uiDemoConnect") { route = .server }
            if ProcessInfo.processInfo.arguments.contains("-uiDemoCapabilities") { route = .capabilities }
            if ProcessInfo.processInfo.arguments.contains("-uiDemoRoutines") { route = .routines }
            if ProcessInfo.processInfo.arguments.contains("-uiDemoArchive") { route = .archive }
            if ProcessInfo.processInfo.arguments.contains("-uiDemoServers") { route = .servers }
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

    // MARK: - Root

    private var rootView: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "设置", trailingTitle: "完成", onTrailing: {
                AppHelper.shared.dismissSheet()
            })

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CCFormSection(
                        "服务器",
                        footer: "客户端最低版本：\(GatewayCapabilities.minimumVersion) · 协议 \(GatewayCapabilities.requiredProtocol)"
                    ) {
                        CCFormRow(
                            "网关版本",
                            icon: nil,
                            value: store.gatewayCapabilities.version ?? "未提供",
                            chevron: false
                        )
                        CCFormRow(
                            "服务器",
                            icon: nil,
                            value: serverDetail,
                            divider: false
                        ) {
                            route = .servers
                        }
                        .accessibilityIdentifier("settings.servers")
                    }

                    CCFormSection("模型") {
                        CCFormRow(
                            "模型管理",
                            icon: nil,
                            value: "\(store.models.count)",
                            divider: false
                        ) {
                            route = .models
                        }
                        .accessibilityIdentifier("settings.models")
                    }

                    CCFormSection("服务器能力") {
                        CCFormRow(
                            "技能与工具",
                            icon: nil,
                            value: store.capabilitiesLoaded ? "\(store.skills.count) / \(store.toolsets.count)" : nil
                        ) {
                            route = .capabilities
                        }
                        .accessibilityIdentifier("settings.capabilities")

                        CCFormRow(
                            "定时任务",
                            icon: nil,
                            value: store.jobsLoaded ? "\(store.jobs.count)" : nil,
                            divider: false
                        ) {
                            route = .routines
                        }
                        .accessibilityIdentifier("settings.routines")
                    }

                    CCFormSection("归档") {
                        CCFormRow(
                            "已归档的对话",
                            icon: nil,
                            value: "\(store.archivedConversations.count)",
                            divider: false
                        ) {
                            route = .archive
                        }
                    }

                    CCFormSection("对话") {
                        imageBudgetRow
                    }

                    CCFormSection("存储") {
                        CCFormRow(
                            "清理媒体缓存",
                            icon: nil,
                            value: mediaCacheSizeText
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

                        CCFormRow(
                            "清空未发送草稿",
                            icon: nil,
                            value: "\(store.drafts.count) 条",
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

                    notificationsSection

                    CCFormSection("诊断与更新") {
                        CCFormRow("导出诊断信息", icon: nil, subtitle: "最近 500 条脱敏事件") {
                            ChunUIBridge.presentShareSheet(items: [Diagnostics.shared.export()])
                        }
                        .accessibilityIdentifier("settings.diagnostics.export")

                        CCFormRow("分享异常退出诊断", icon: nil, subtitle: "MetricKit 本机记录") {
                            ChunUIBridge.presentShareSheet(items: [CrashDiagnostics.export()])
                        }
                        .accessibilityIdentifier("settings.crash.export")

                        CCFormRow("清空诊断日志", icon: nil, subtitle: "仅清除本机日志") {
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

                        CCFormRow("导出完整备份", icon: nil, subtitle: "会话、设置和服务器信息，不含密钥") {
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

                        CCFormRow("导入备份", icon: nil, subtitle: "导入前自动备份现有数据", divider: false) {
                            showBackupPicker = true
                        }
                        .accessibilityIdentifier("settings.backup.import")
                    }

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
                        .background(Color.cc.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
                        .accessibilityIdentifier("settings.update.available")
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle("外观")
                        CCSegmentedControl(
                            selection: Binding(
                                get: { store.appearance },
                                set: { store.setAppearance($0) }
                            ),
                            items: AppAppearance.allCases.map { ($0, $0.title) }
                        )
                    }

                    Text(appVersionText)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 28)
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
    }

    // MARK: - R-10 Notifications Section

    private var notificationsSection: some View {
        CCFormSection(
            "通知",
            footer: "免打扰时段内通知保持静音；同一对话 10 分钟内完成多次回复会自动合并提示。"
        ) {
            if notificationAuthStatus == .denied {
                CCFormRow("系统通知权限已关闭", icon: nil, value: "去设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .accessibilityIdentifier("settings.notifications.denied")
            }

            HStack {
                Text("后台任务完成通知")
                    .ccText(font: .cc.base, color: .cc.foreground)
                Spacer()
                Toggle("", isOn: $notificationsEnabled)
                    .labelsHidden()
                    .tint(Color.cc.primary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)
            }
            .accessibilityIdentifier("settings.notifications.completion")

            HStack {
                Text("定时任务失败通知")
                    .ccText(font: .cc.base, color: .cc.foreground)
                Spacer()
                Toggle("", isOn: $jobFailureNotifications)
                    .labelsHidden()
                    .tint(Color.cc.primary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.cc.border).frame(height: 0.5).padding(.leading, 16)
            }
            .accessibilityIdentifier("settings.notifications.jobFailure")

            VStack(spacing: 10) {
                HStack {
                    Text("免打扰时段")
                        .ccText(font: .cc.base, color: .cc.foreground)
                    Spacer()
                    Toggle("", isOn: $quietEnabled)
                        .labelsHidden()
                        .tint(Color.cc.primary)
                }
                .accessibilityIdentifier("settings.notifications.quiet")

                if quietEnabled {
                    Rectangle().fill(Color.cc.border).frame(height: 0.5)
                    HStack {
                        Text("开始时间")
                            .ccText(font: .cc.base, color: .cc.foreground)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietStart), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    HStack {
                        Text("结束时间")
                            .ccText(font: .cc.base, color: .cc.foreground)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietEnd), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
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

    /// Shows the active server's name, or the bare address before names exist.
    private var serverDetail: String {
        if let active = store.activeBackend {
            return active.name.isEmpty ? active.url : active.name
        }
        return store.serverURL.isEmpty ? "未连接" : store.serverURL
    }

    private var imageBudgetRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("历史图片保留轮数")
                    .ccText(font: .cc.base, color: .cc.foreground)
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
                    .ccText(font: .cc.base, color: .cc.mutedForeground)
            }
            .fixedSize()
            .accessibilityIdentifier("settings.imageBudget")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
