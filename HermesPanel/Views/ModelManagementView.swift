import SwiftUI

/// 设置 → 模型管理：上面是已有模型（可删除），同级下面是添加模型入口。
struct ModelManagementView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var showAdd = false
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
                                HStack(spacing: 12) {
                                    Text(item.element.label)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)

                                    Spacer(minLength: 8)

                                    Button {
                                        pendingDelete = item.element
                                    } label: {
                                        Text("删除")
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(Theme.danger)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 44)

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
                            Text("名字 / API 地址 / Key")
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
        .alert("删除模型", isPresented: deleteBinding, presenting: pendingDelete) { entry in
            Button("删除", role: .destructive) {
                store.deleteModel(entry)
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: { entry in
            Text("将从列表中移除「\(entry.label)」。")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }
}
