import SwiftUI
import UIKit

/// Settings has the two blocks the design asks for: model management (list with a
/// red delete per row, then one blue add button) and the archive entry. Appearance
/// and the server address stay available underneath.
struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var route: Route = .root
    @State private var showAdd = false
    @State private var editing: ModelEntry?

    enum Route {
        case root
        case archive
        case server
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            switch route {
            case .root:
                rootView
            case .archive:
                ArchiveView(onBack: { route = .root })
                    .environmentObject(store)
            case .server:
                ConnectView(isFirstRun: false, onFinished: { route = .root })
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

                    modelCard

                    Text("长按一行可设为默认、置顶或编辑；列表顺序即自动顺延的优先级。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.leading, 4)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        showAdd = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                            Text("添加新模型")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.addModel")

                    SectionTitle("归档")
                        .padding(.top, 12)

                    navRow(title: "已归档的对话",
                           detail: "\(store.archivedConversations.count)") { route = .archive }

                    SectionTitle("其他")
                        .padding(.top, 12)

                    appearancePicker

                    Button {
                        route = .server
                    } label: {
                        HStack(spacing: 10) {
                            Text("服务器")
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
        .sheet(isPresented: $showAdd) {
            AddModelView()
                .environmentObject(store)
        }
        .sheet(item: $editing) { entry in
            AddModelView(editing: entry)
                .environmentObject(store)
        }
    }

    private var modelCard: some View {
        VStack(spacing: 0) {
            if store.models.isEmpty {
                Text("暂无模型，先添加一个")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 16)
            } else {
                ForEach(Array(store.models.enumerated()), id: \.element.id) { item in
                    modelRow(item.element)

                    if item.offset != store.models.count - 1 {
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 1)
                            .padding(.leading, 14)
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func modelRow(_ entry: ModelEntry) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    if store.effectiveDefaultModel?.id == entry.id {
                        Text("默认")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    }
                }

                Text(entry.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                store.deleteModel(entry)
            } label: {
                Text("删除")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.delete.\(entry.id)")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                store.setDefaultModel(entry)
            } label: {
                Label("设为默认", systemImage: "star")
            }
            Button {
                store.moveModelToTop(entry)
            } label: {
                Label("置顶（优先顺延）", systemImage: "arrow.up.to.line")
            }
            if entry.isCustom {
                Button {
                    editing = entry
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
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
