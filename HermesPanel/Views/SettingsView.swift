import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Settings screen: unified `.font(.body)` typography (R-01), storage & media cache
/// management (R-05), draft clearing (R-08), notification & quiet-hours controls (R-10),
/// diagnostics, backup/restore, and appearance.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var route: Route = .root
    @State private var diagnosticShare = false
    @State private var diagnosticText = ""
    @State private var showClearDiagnostics = false
    @State private var showBackupPicker = false
    @State private var pendingBackup: BackupPackage?
    @State private var backupShare = false
    @State private var backupFileURL: URL?

    // R-05 Storage & Media Cache
    @State private var mediaCacheSizeText: String = "计算中…"
    @State private var showClearMediaCache = false
    @State private var showClearDrafts = false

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
            Theme.bg.ignoresSafeArea()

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
            DarkHeader(title: "设置", trailingTitle: "完成", onTrailing: { dismiss() })

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("服务器")

                    HStack {
                        Text("网关版本").foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text(store.gatewayCapabilities.version ?? "未提供")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .font(.body)
                    .padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("客户端最低版本：\(GatewayCapabilities.minimumVersion) · 协议 \(GatewayCapabilities.requiredProtocol)")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 4)

                    navRow(title: "服务器",
                           detail: serverDetail) { route = .servers }
                        .accessibilityIdentifier("settings.servers")

                    SectionTitle("模型")
                        .padding(.top, 12)

                    navRow(title: "模型管理",
                           detail: "\(store.models.count)") { route = .models }
                        .accessibilityIdentifier("settings.models")

                    SectionTitle("服务器能力")
                        .padding(.top, 12)

                    navRow(title: "技能与工具",
                           detail: store.capabilitiesLoaded ? "\(store.skills.count) / \(store.toolsets.count)" : "") {
                        route = .capabilities
                    }
                        .accessibilityIdentifier("settings.capabilities")

                    navRow(title: "定时任务",
                           detail: store.jobsLoaded ? "\(store.jobs.count)" : "") {
                        route = .routines
                    }
                        .accessibilityIdentifier("settings.routines")

                    SectionTitle("归档")
                        .padding(.top, 12)

                    navRow(title: "已归档的对话",
                           detail: "\(store.archivedConversations.count)") { route = .archive }

                    SectionTitle("对话")
                        .padding(.top, 12)

                    imageBudgetRow

                    // R-05 / R-08 Storage section
                    SectionTitle("存储")
                        .padding(.top, 12)

                    storageSection

                    // R-10 Notifications section
                    SectionTitle("通知")
                        .padding(.top, 12)

                    notificationsSection

                    SectionTitle("诊断与更新")
                        .padding(.top, 12)
                    Button {
                        diagnosticText = Diagnostics.shared.export()
                        diagnosticShare = true
                    } label: {
                        settingsAction("导出诊断信息", detail: "最近 500 条脱敏事件")
                    }
                    .accessibilityIdentifier("settings.diagnostics.export")
                    Button {
                        diagnosticText = CrashDiagnostics.export()
                        diagnosticShare = true
                    } label: {
                        settingsAction("分享异常退出诊断", detail: "MetricKit 本机记录")
                    }
                    .accessibilityIdentifier("settings.crash.export")
                    Button { showClearDiagnostics = true } label: {
                        settingsAction("清空诊断日志", detail: "仅清除本机日志")
                    }
                    .accessibilityIdentifier("settings.diagnostics.clear")
                    Button {
                        do {
                            let data = try store.exportBackupData()
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent("HermesPanel-Backup.json")
                            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                            backupFileURL = url
                            backupShare = true
                        } catch { store.notice = "备份导出失败：\(error.localizedDescription)" }
                    } label: {
                        settingsAction("导出完整备份", detail: "会话、设置和服务器信息，不含密钥")
                    }
                    .accessibilityIdentifier("settings.backup.export")
                    Button { showBackupPicker = true } label: {
                        settingsAction("导入备份", detail: "导入前自动备份现有数据")
                    }
                    .accessibilityIdentifier("settings.backup.import")
                    if let update = updates.available {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("发现新版本 Build \(update.build)").font(.headline)
                            Text(update.releaseNotes).font(.caption).foregroundStyle(Theme.textSecondary)
                            HStack {
                                Link("在浏览器中下载", destination: update.downloadURL)
                                Spacer()
                                Button("跳过此版本") { updates.skip() }
                            }.font(.caption)
                        }.padding(12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityIdentifier("settings.update.available")
                    }

                    SectionTitle("外观")
                        .padding(.top, 12)

                    appearancePicker

                    Text(appVersionText)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 18)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $diagnosticShare) { TextShareSheet(text: diagnosticText) }
        .sheet(isPresented: $backupShare) {
            if let backupFileURL { FileShareSheet(fileURL: backupFileURL) }
        }
        .fileImporter(isPresented: $showBackupPicker, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                pendingBackup = try DataTransfer.decodeBackup(Data(contentsOf: url))
            } catch { store.notice = "无法导入备份：\(error.localizedDescription)" }
        }
        .confirmationDialog("清空本机诊断日志？", isPresented: $showClearDiagnostics, titleVisibility: .visible) {
            Button("清空", role: .destructive) { Diagnostics.shared.clear() }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("清理媒体缓存？", isPresented: $showClearMediaCache, titleVisibility: .visible) {
            Button("清理媒体缓存", role: .destructive) {
                MediaCache.shared.clearAll()
                mediaCacheSizeText = MediaCache.shared.formattedSize()
                store.notice = "已清理媒体缓存"
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除本机下载的图片、音频和视频缓存，不影响聊天文字记录和服务器文件。")
        }
        .confirmationDialog("清空全部未发送草稿？", isPresented: $showClearDrafts, titleVisibility: .visible) {
            Button("清空草稿", role: .destructive) {
                store.clearAllDrafts()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除当前服务器下所有对话中尚未发送的输入草稿。")
        }
        .confirmationDialog("导入备份？", isPresented: Binding(get: { pendingBackup != nil }, set: { if !$0 { pendingBackup = nil } }), titleVisibility: .visible) {
            Button("导入并替换本机存档", role: .destructive) {
                guard let package = pendingBackup else { return }
                pendingBackup = nil
                do { store.notice = try store.importBackupData(try DataTransfer.encode(package)) }
                catch { store.notice = "备份导入失败：\(error.localizedDescription)" }
            }
            Button("取消", role: .cancel) { pendingBackup = nil }
        } message: {
            Text(pendingBackup.map { "\($0.conversationCount) 个对话、\($0.servers.count) 台服务器。系统会先备份当前数据；备份不含访问密钥。" } ?? "")
        }
    }

    // MARK: - R-05 / R-08 Storage Section

    private var storageSection: some View {
        VStack(spacing: 10) {
            Button {
                showClearMediaCache = true
            } label: {
                HStack(spacing: 10) {
                    Text("清理媒体缓存")
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 8)
                    Text(mediaCacheSizeText)
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.storage.clearMedia")

            Button {
                showClearDrafts = true
            } label: {
                HStack(spacing: 10) {
                    Text("清空未发送草稿")
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 8)
                    Text("\(store.drafts.count) 条")
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.drafts.isEmpty)
            .opacity(store.drafts.isEmpty ? 0.55 : 1)
            .accessibilityIdentifier("settings.storage.clearDrafts")
        }
    }

    // MARK: - R-10 Notifications Section

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if notificationAuthStatus == .denied {
                HStack(spacing: 10) {
                    Image(systemName: "bell.slash.fill")
                        .foregroundStyle(Theme.warning)
                    Text("系统通知权限已关闭")
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 8)
                    Button("去设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.accent)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("settings.notifications.denied")
            }

            Toggle(isOn: $notificationsEnabled) {
                Text("后台任务完成通知")
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
            }
            .tint(Theme.accent)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("settings.notifications.completion")

            Toggle(isOn: $jobFailureNotifications) {
                Text("定时任务失败通知")
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
            }
            .tint(Theme.accent)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("settings.notifications.jobFailure")

            VStack(spacing: 10) {
                Toggle(isOn: $quietEnabled) {
                    Text("免打扰时段")
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                }
                .tint(Theme.accent)
                .accessibilityIdentifier("settings.notifications.quiet")

                if quietEnabled {
                    Divider().background(Theme.hairline)
                    HStack {
                        Text("开始时间")
                            .font(.body)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietStart), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    HStack {
                        Text("结束时间")
                            .font(.body)
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        DatePicker("", selection: timeBinding(for: $quietEnd), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                }
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text("免打扰时段内通知保持静音；同一对话 10 分钟内完成多次回复会自动合并提示。")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 4)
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

    private func settingsAction(_ title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.body)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            Text(detail)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }

    private var imageBudgetRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("历史图片保留轮数")
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                Text("更早的图片发送时以文字占位替代，原图仍保留在本地")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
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
                    .font(.body)
                    .foregroundStyle(Theme.textSecondary)
            }
            .fixedSize()
            .accessibilityIdentifier("settings.imageBudget")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
    }

    private var appearancePicker: some View {
        HStack(spacing: 4) {
            ForEach(AppAppearance.allCases) { option in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeInOut(duration: 0.15)) {
                        store.setAppearance(option)
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(store.appearance == option ? Color.white : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(store.appearance == option ? Theme.accent : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("appearance.\(option.rawValue)")
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.card))
    }

    /// R-01: Unified row typography matching 「网关版本」 (`.font(.body)` 17pt, adaptive height).
    private func navRow(title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
