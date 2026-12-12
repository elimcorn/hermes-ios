import SwiftUI
import UIKit

struct CellFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The conversation list, shown as a drawer from the leading edge. The chat area
/// owns the full width while this is closed.
struct ConversationDrawer: View {
    @EnvironmentObject private var store: AppStore
    let width: CGFloat
    let frames: [String: CGRect]
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onLongPress: (Conversation, CGRect) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("对话")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Button(action: onNew) {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text("新建对话")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.cellBG)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .accessibilityIdentifier("drawer.new")
            .accessibilityLabel("新建对话")

            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
                .padding(.top, 12)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(store.activeConversations) { conversation in
                        DrawerRow(conversation: conversation,
                                  selected: store.selectedID == conversation.id)
                            .background(
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: CellFramePreferenceKey.self,
                                        value: [conversation.id: proxy.frame(in: .named("root"))]
                                    )
                                }
                            )
                            .onTapGesture { onSelect(conversation.id) }
                            .onLongPressGesture(minimumDuration: 0.35) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                if let frame = frames[conversation.id] {
                                    onLongPress(conversation, frame)
                                }
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebarBG.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.hairline).frame(width: 1)
        }
    }
}

struct DrawerRow: View {
    let conversation: Conversation
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(conversation.title)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.cellSelected : Color.clear)
        )
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 22)
            }
        }
        .contentShape(Rectangle())
        .accessibilityIdentifier("drawer.row.\(conversation.title)")
        .accessibilityLabel("对话 \(conversation.title)")
    }
}

/// Two actions only, per the approved design: delete (red) and archive (grey).
struct ConversationMenuCard: View {
    let onDelete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            row(title: "删除",
                icon: "trash",
                color: Theme.danger,
                action: onDelete)

            divider

            row(title: "归档",
                icon: "archivebox",
                color: Theme.textSecondary,
                action: onArchive)
        }
        .frame(width: 150)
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
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.\(title)")
    }
}
