import SwiftUI
import ChunUI

/// C-08: Prompt Templates management view in Settings (add, edit, reorder, delete).
struct PromptTemplatesView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(
                title: "提示词模板",
                leadingTitle: "返回",
                trailingTitle: "新建",
                onLeading: onBack,
                onTrailing: { presentEditor(existing: nil) }
            )

            if store.sortedPromptTemplates.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.badge.star")
                        .font(.system(size: 30))
                        .foregroundStyle(Color.cc.mutedForeground)
                    Text("还没有提示词模板")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.cc.foreground)
                    Text("点击右上角「新建」添加常用提示词，输入框上方会自动显示前 5 条快捷按钮，输入「/」也可快速选择。")
                        .font(.subheadline)
                        .foregroundStyle(Color.cc.mutedForeground)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = store.sortedPromptTemplates
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, tpl in
                            templateCard(tpl, index: idx, total: items.count)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 32)
                }
            }
        }
        .background(Color.cc.background)
    }

    private func templateCard(_ tpl: PromptTemplate, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(tpl.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.cc.foreground)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if index > 0 {
                    Button {
                        store.movePromptTemplate(id: tpl.id, direction: -1)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.cc.mutedForeground)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上移")
                }
                if index < total - 1 {
                    Button {
                        store.movePromptTemplate(id: tpl.id, direction: 1)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.cc.mutedForeground)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("下移")
                }
            }

            Text(tpl.content)
                .font(.subheadline)
                .foregroundStyle(Color.cc.mutedForeground)
                .lineLimit(3)

            HStack(spacing: 16) {
                Button {
                    presentEditor(existing: tpl)
                } label: {
                    Label("编辑", systemImage: "pencil")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.cc.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(role: .destructive) {
                    store.deletePromptTemplate(id: tpl.id)
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(.caption)
                        .foregroundStyle(Color.cc.destructive)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
    }

    private func presentEditor(existing: PromptTemplate?) {
        AppHelper.shared.presentSheet(.compact(360)) {
            PromptTemplateEditorSheet(existing: existing) { title, content in
                if let existing {
                    store.updatePromptTemplate(id: existing.id, title: title, content: content)
                } else {
                    store.addPromptTemplate(title: title, content: content)
                }
            }
        }
    }
}

private struct PromptTemplateEditorSheet: View {
    let existing: PromptTemplate?
    let onSave: (String, String) -> Void

    @State private var title: String
    @State private var content: String

    init(existing: PromptTemplate?, onSave: @escaping (String, String) -> Void) {
        self.existing = existing
        self.onSave = onSave
        self._title = State(initialValue: existing?.title ?? "")
        self._content = State(initialValue: existing?.content ?? "")
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "新建提示词模板" : "编辑提示词模板")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.cc.foreground)

            TextField("标题（如：总结要点）", text: $title)
                .font(.body)
                .foregroundStyle(Color.cc.foreground)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

            TextEditor(text: $content)
                .font(.body)
                .foregroundStyle(Color.cc.foreground)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 130)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.cc.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.cc.border, lineWidth: 1))

            HStack(spacing: 10) {
                CCNeoButton("取消", variant: .outline, size: .medium, fullWidth: true) {
                    AppHelper.shared.dismissSheet()
                }
                CCNeoButton("保存", variant: .primary, size: .medium, fullWidth: true, disabled: !canSave) {
                    onSave(title, content)
                    AppHelper.shared.dismissSheet()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.cc.background.ignoresSafeArea())
    }
}
