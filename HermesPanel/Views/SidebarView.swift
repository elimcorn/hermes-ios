import SwiftUI
import UIKit

struct CellFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var store: AppStore
    let frames: [String: CGRect]
    let onLongPress: (Conversation, CGRect) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 6) {
                    Button {
                        Keyboard.dismiss()
                        store.startNewConversation()
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.cellBG)
                            Image(systemName: "plus")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        .frame(width: 54, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.stroke.opacity(0.05), lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("新建对话")

                    ForEach(store.activeConversations) { conversation in
                        ConversationCell(conversation: conversation, selected: store.selectedID == conversation.id)
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: CellFramePreferenceKey.self,
                                        value: [conversation.id: proxy.frame(in: .named("root"))]
                                    )
                                }
                            )
                            .onTapGesture {
                                Keyboard.dismiss()
                                store.select(conversation.id)
                            }
                            .onLongPressGesture(minimumDuration: 0.4) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                if let frame = frames[conversation.id] {
                                    onLongPress(conversation, frame)
                                }
                            }
                            .accessibilityLabel("对话 \(conversation.title)")
                    }
                }
                .padding(.vertical, 10)
                .padding(.leading, 7)
                .padding(.trailing, 5)
            }
            .scrollIndicators(.visible)
        }
        .frame(width: Theme.sidebarWidth)
        .background(Theme.sidebarBG)
    }
}

struct ConversationCell: View {
    let conversation: Conversation
    let selected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(selected ? Theme.cellSelected : Theme.cellBG)

            if selected {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(colors: [Theme.accent.opacity(0.18), .clear],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                    )
            }

            Text(conversation.badge)
                .font(.system(size: 15, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
        }
        .frame(width: 54, height: Theme.cellHeight)
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Theme.stroke.opacity(selected ? 0.10 : 0.05), lineWidth: 1)
        )
        .shadow(color: selected ? Theme.accent.opacity(0.18) : .clear, radius: 8, y: 2)
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 34)
                    .offset(x: -4)
            }
        }
        .contentShape(Rectangle())
    }
}

struct ConversationMenuCard: View {
    let onRename: () -> Void
    let onDelete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(title: "重命名",
                icon: "pencil",
                color: Theme.textPrimary,
                action: onRename)

            divider

            row(title: "归档",
                icon: "archivebox",
                color: Theme.textSecondary,
                action: onArchive)

            divider

            row(title: "删除",
                icon: "trash",
                color: Theme.danger,
                action: onDelete)
        }
        .frame(width: 132)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.stroke.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.leading, 12)
    }

    private func row(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
