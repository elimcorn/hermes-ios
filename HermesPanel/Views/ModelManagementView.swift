import SwiftUI

/// 设置 → 模型管理：列表顺序就是自动顺延的优先级，可设默认、编辑或删除。
struct ModelManagementView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var showAdd = false
    @State private var editing: ModelEntry?
    @State private var pendingDelete: ModelEntry?

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "模型管理", leadingTitle: "返回", onLeading: onBack)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("已有模型")

                    VStack(spacing: 0) {
                        if store.models.isEmpty {
                            Text("暂无模型，先添加一个")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 14)
                        } else {
                            ForEach(Array(store.models.enumerated()), id: \.element.id) { item in
                                row(item.element)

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

                    Text("列表顺序即自动顺延的优先级；“默认”用于新对话。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.leading, 4)

                    SectionTitle("添加模型")
                        .padding(.top, 10)

                    Button {
                        showAdd = true
                    } label: {
                        HStack(spacing: 10) {
                            Text("添加新模型")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer(minLength: 8)
                            Text("名字 / 模型 ID / 地址 / Key")
                                .font(.system(size: 12))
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
                    .accessibilityIdentifier("settings.addModel")
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.bg)
        .sheet(isPresented: $showAdd) {
            AddModelView()
                .environmentObject(store)
        }
        .sheet(item: $editing) { entry in
            AddModelView(editing: entry)
                .environmentObject(store)
        }
        .alert("删除模型", isPresented: deleteBinding, presenting: pendingDelete) { entry in
            Button("删除", role: .destructive) {
                store.deleteModel(entry)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { entry in
            Text("将从列表中移除「\(entry.label)」，正在使用它的对话会回到默认模型。")
        }
    }

    private func row(_ entry: ModelEntry) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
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

                    if let health = store.health(for: entry) {
                        Text(health.label)
                            .font(.system(size: 9))
                            .foregroundStyle(store.isUnavailable(entry) ? Theme.danger : Theme.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.inputBG))
                    }
                }

                Text(entry.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)

                if let specs = entry.specsText {
                    Text(specs)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            Spacer(minLength: 6)

            Menu {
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
                Button(role: .destructive) {
                    pendingDelete = entry
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(entry.displayName) 更多操作")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }
}
