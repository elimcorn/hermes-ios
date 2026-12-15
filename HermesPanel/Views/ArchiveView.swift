import SwiftUI
import ChunUI

struct ArchiveView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "归档", leadingTitle: "返回", onLeading: onBack)

            if store.archivedConversations.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    PikaIcon(PikaIcon.Name.folder, size: 28, color: .cc.mutedForeground)
                    Text("暂无归档的对话")
                        .ccText(font: .cc.sm, color: .cc.mutedForeground)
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
        .background(Color.cc.background)
    }

    private func row(_ conversation: Conversation) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(conversation.title)
                    .ccText(font: .cc.baseBold, color: .cc.foreground)
                    .lineLimit(1)
                Text(subtitle(conversation))
                    .ccText(font: .cc.sm, color: .cc.mutedForeground)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            CCNeoButton("恢复", variant: .outline, size: .small) {
                store.unarchive(conversation)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cc.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cc.border, lineWidth: 1))
        .contextMenu {
            Button(role: .destructive) {
                AppHelper.shared.showBottomAlert(
                    title: "删除归档对话？",
                    message: "删除后无法恢复。",
                    actions: [
                        CCAlertAction(title: "删除", role: .destructive) {
                            store.delete(conversation)
                        }
                    ]
                )
            } label: {
                Label("删除", pika: PikaIcon.Name.trash)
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
