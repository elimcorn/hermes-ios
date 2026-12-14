import SwiftUI
import UIKit

/// Settings has the two blocks the design asks for: model management (list with a
/// red delete per row, then one blue add button) and the archive entry. Appearance
/// and the server address stay available underneath.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var route: Route = .root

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
            if ProcessInfo.processInfo.arguments.contains("-uiDemoArchive") { route = .archive }
        }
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
                    SectionTitle("模型管理")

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

                    SectionTitle("其他")
                        .padding(.top, 12)

                    appearancePicker

                    navRow(title: "服务器",
                           detail: store.backends.isEmpty
                               ? (store.serverURL.isEmpty ? "未连接" : store.serverURL)
                               : "\(store.backends.count) 个") { route = .servers }
                        .accessibilityIdentifier("settings.servers")

                    Button {
                        route = .server
                    } label: {
                        HStack(spacing: 10) {
                            Text("当前服务器地址")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer(minLength: 8)
                            Text(store.serverURL.isEmpty ? "未连接" : store.serverURL)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.card.opacity(0.7))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.serverAddress")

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
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(store.appearance == option ? Color.white : Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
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

    private func navRow(title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        }
        .buttonStyle(.plain)
    }
}
