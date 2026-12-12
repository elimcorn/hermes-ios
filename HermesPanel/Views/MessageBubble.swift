import SwiftUI
import UIKit

struct MessageBubble: View {
    let message: ChatMessage
    var isStreaming: Bool = false
    /// Last message of a consecutive run from the same sender: gets the tail and the time.
    var isLastOfRun: Bool = true
    var selectedDisplayName: String?
    var onRetry: (() -> Void)?
    var onRetryWithModel: (() -> Void)?

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isUser { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 7) {
                attachments

                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if message.failed { failureBlock }

                metadataRow
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                bubbleShape
                    .fill(isUser ? Theme.bubbleOut : Theme.bubbleIn)
            )
            .overlay(
                bubbleShape
                    .stroke(Theme.bubbleStroke, lineWidth: 1)
            )

            if !isUser { Spacer(minLength: 44) }
        }
        .padding(.bottom, isLastOfRun ? 2 : -3)
    }

    /// The failure reason is a separate field, so it never enters the request history.
    private var failureBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text("失败")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.danger)
            }

            if let reason = message.failureReason, !reason.isEmpty {
                Text(reason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 14) {
                if let onRetry {
                    Button("重试", action: onRetry)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                if let onRetryWithModel {
                    Button("换模型", action: onRetryWithModel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var metadataRow: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if let served = message.servedModel,
               ModelDisplay.pretty(served) != selectedDisplayName {
                Text("实际 \(ModelDisplay.pretty(served))")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            if isLastOfRun {
                Text(Self.timeText(message.date))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(minHeight: 12)
    }

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: isUser ? 18 : (isLastOfRun ? 5 : 18),
            bottomTrailingRadius: isUser ? (isLastOfRun ? 5 : 18) : 18,
            topTrailingRadius: 18,
            style: .continuous
        )
    }

    @ViewBuilder
    private var attachments: some View {
        ForEach(message.attachments) { attachment in
            if attachment.kind == .image, let data = attachment.data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 168, height: 168)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                    Text(attachment.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.stroke.opacity(0.06))
                )
            }
        }
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }
}

/// Three-dot typing bubble, animated with a staggered scale.
struct TypingBubble: View {
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Theme.textSecondary)
                        .frame(width: 6, height: 6)
                        .scaleEffect(animating ? 1 : 0.55)
                        .opacity(animating ? 1 : 0.4)
                        .animation(
                            .easeInOut(duration: 0.55)
                                .repeatForever()
                                .delay(Double(index) * 0.16),
                            value: animating
                        )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 5,
                                       bottomTrailingRadius: 18, topTrailingRadius: 18,
                                       style: .continuous)
                    .fill(Theme.bubbleIn)
            )
            Spacer(minLength: 44)
        }
        .onAppear { animating = true }
        .accessibilityLabel("正在回复")
    }
}
