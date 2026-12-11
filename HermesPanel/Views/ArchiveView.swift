import SwiftUI

struct ArchiveView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "归档", leadingTitle: "返回", onLeading: onBack)

            if store.archivedConversations.isEmpty {
                VStack {
                    Spacer()
                    Text("暂无归档的对话")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(store.archivedConversations) { conversation in
                            row(conversation)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .background(Theme.bg)
    }

    private func row(_ conversation: Conversation) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle(conversation))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                store.unarchive(conversation)
            } label: {
                Text("恢复")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .contextMenu {
            Button(role: .destructive) {
                store.delete(conversation)
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func subtitle(_ conversation: Conversation) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return "\(conversation.messages.count) 条消息 · \(formatter.string(from: conversation.updatedAt))"
    }
}
