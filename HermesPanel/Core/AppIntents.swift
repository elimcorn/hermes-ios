import AppIntents
import Foundation

/// N-18: Siri & Shortcuts integration via App Intents.
@available(iOS 18.6, *)
struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建 Hermes 对话并发送"
    static let description = IntentDescription("打开 Hermes Panel 并可选发送一条初始消息。")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "消息内容", default: "")
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if let url = URL(string: "hermespanel://new") {
                return .result(opensIntent: OpenURLIntent(url))
            }
            return .result()
        }
        AppGroupStore.savePendingShare(AppGroupStore.PendingSharePayload(
            text: trimmed,
            urlString: nil,
            imageBase64: nil,
            imageName: nil,
            targetConversationID: nil
        ))
        if let url = URL(string: "hermespanel://share") {
            return .result(opensIntent: OpenURLIntent(url))
        }
        return .result()
    }
}

@available(iOS 18.6, *)
struct OpenConversationIntent: AppIntent {
    static let title: LocalizedStringResource = "打开指定 Hermes 对话"
    static let description = IntentDescription("跳转到最近对话或指定对话 ID。")
    static let openAppWhenRun: Bool = true

    @Parameter(title: "对话 ID（留空打开最近对话）", default: "")
    var conversationID: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let trimmed = conversationID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetID = trimmed.isEmpty
            ? (AppGroupStore.loadSnapshot().recentConversations.first?.id ?? "")
            : trimmed
        guard !targetID.isEmpty, let url = URL(string: "hermespanel://chat/\(targetID)") else {
            if let newURL = URL(string: "hermespanel://new") {
                return .result(opensIntent: OpenURLIntent(newURL))
            }
            return .result()
        }
        return .result(opensIntent: OpenURLIntent(url))
    }
}

@available(iOS 18.6, *)
struct CheckRunStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "查看 Hermes 运行状态"
    static let description = IntentDescription("播报当前后台运行任务数与最近定时任务状态。")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = AppGroupStore.loadSnapshot()
        var parts: [String] = []
        if snap.activeRunCount > 0 {
            parts.append("当前有 \(snap.activeRunCount) 个任务正在运行")
        } else {
            parts.append("当前没有正在运行的任务")
        }
        if let jobName = snap.lastJobName {
            let status = snap.lastJobStatus ?? "未知"
            parts.append("最近定时任务「\(jobName)」状态：\(status)")
        }
        return .result(dialog: IntentDialog(stringLiteral: parts.joined(separator: "；") + "。"))
    }
}

@available(iOS 18.6, *)
struct HermesShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewChatIntent(),
            phrases: [
                "用 \(.applicationName) 新建对话",
                "在 \(.applicationName) 提问"
            ],
            shortTitle: "新建对话",
            systemImageName: "plus.bubble"
        )
        AppShortcut(
            intent: OpenConversationIntent(),
            phrases: [
                "打开 \(.applicationName) 最近对话"
            ],
            shortTitle: "打开对话",
            systemImageName: "bubble.left.and.bubble.right"
        )
        AppShortcut(
            intent: CheckRunStatusIntent(),
            phrases: [
                "查看 \(.applicationName) 运行状态"
            ],
            shortTitle: "查看状态",
            systemImageName: "waveform.path.ecg"
        )
    }
}
