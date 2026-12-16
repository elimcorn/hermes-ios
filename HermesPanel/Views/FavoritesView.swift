import SwiftUI
import ChunUI

/// C-17: Bookmarked messages list in Settings with jump-to-message and delete actions.
struct FavoritesView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "收藏消息", leadingTitle: "返回", onLeading: onBack)

            if store.favorites.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "star")
                        .font(.system(size: 30))
                        .foregroundStyle(Color.cc.mutedForeground)
                    Text("还没有收藏的消息")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.cc.foreground)
                    Text("在对话中长按任意消息并选择「收藏」，即可在这里快速回顾和定位。")
                        .font(.subheadline)
                        .foregroundStyle(Color.cc.mutedForeground)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.favorites) { item in
                            favoriteRow(item)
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

    private func favoriteRow(_ item: FavoriteMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.role == .user ? "我" : "Hermes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(item.role == .user ? Color.cc.primary : Color.cc.foreground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.cc.muted))
                Text(item.conversationTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.cc.mutedForeground)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.dateFormatter.string(from: item.savedAt))
                    .font(.caption2)
                    .foregroundStyle(Color.cc.mutedForeground)
            }

            Text(item.snippet)
                .font(.body)
                .foregroundStyle(Color.cc.foreground)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Button {
                    AppHelper.shared.dismissSheet()
                    store.openFavorite(item)
                } label: {
                    Label("定位到原消息", systemImage: "arrow.uturn.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.cc.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button(role: .destructive) {
                    store.removeFavorite(id: item.id)
                } label: {
                    Label("取消收藏", systemImage: "star.slash")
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
}
