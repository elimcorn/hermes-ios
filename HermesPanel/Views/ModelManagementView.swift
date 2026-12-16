import SwiftUI
import ChunUI

/// 设置 → 模型管理：列表顺序就是自动顺延的优先级，可设默认、编辑或删除。
struct ModelManagementView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "模型管理", leadingTitle: "返回", onLeading: onBack)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CCFormSection("已有模型", footer: "列表顺序即自动顺延的优先级；“默认”用于新对话。") {
                        if store.models.isEmpty {
                            Text("暂无模型，先添加一个")
                                .ccText(font: .cc.sm, color: .cc.mutedForeground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 16)
                        } else {
                            ForEach(Array(store.models.enumerated()), id: \.element.id) { item in
                                row(item.element)

                                if item.offset != store.models.count - 1 {
                                    Rectangle()
                                        .fill(Color.cc.border)
                                        .frame(height: 0.5)
                                        .padding(.leading, 16)
                                }
                            }
                        }
                    }

                    CCFormSection("添加模型") {
                        CCFormRow(
                            "添加新模型",
                            icon: PikaIcon.Name.plus,
                            value: "名字 / ID / 地址 / Key",
                            divider: false
                        ) {
                            AppHelper.shared.presentSheet(.form) {
                                AddModelView().environmentObject(store)
                            }
                        }
                        .accessibilityIdentifier("settings.addModel")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
        }
        .background(Color.cc.background)
    }

    private func row(_ entry: ModelEntry) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .ccText(font: .cc.baseBold, color: .cc.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    if store.effectiveDefaultModel?.id == entry.id {
                        Text("默认")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.cc.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.cc.primary.opacity(0.14)))
                    }

                    if let health = store.health(for: entry) {
                        Text(health.label)
                            .font(.system(size: 10))
                            .foregroundStyle(store.isUnavailable(entry) ? Color.cc.destructive : Color.cc.mutedForeground)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.cc.muted))
                    }
                }

                Text(entry.subtitle)
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .lineLimit(1)

                if let specs = entry.specsText {
                    Text(specs)
                        .ccText(font: .cc.sm, color: .cc.mutedForeground.opacity(0.85))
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
                        AppHelper.shared.presentSheet(.form) {
                            AddModelView(editing: entry).environmentObject(store)
                        }
                    } label: {
                        Label("编辑", pika: PikaIcon.Name.edit)
                    }
                }
                Button(role: .destructive) {
                    AppHelper.shared.showBottomAlert(
                        title: "删除模型",
                        message: "将从列表中移除「\(entry.label)」，正在使用它的对话会回到默认模型。",
                        actions: [
                            CCAlertAction(title: "删除", role: .destructive) {
                                store.deleteModel(entry)
                            }
                        ]
                    )
                } label: {
                    Label("删除", pika: PikaIcon.Name.trash)
                }
            } label: {
                PikaIcon(PikaIcon.Name.more, size: 16, color: .cc.mutedForeground)
                    .frame(width: 32, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(entry.displayName) 更多操作")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
    }
}
