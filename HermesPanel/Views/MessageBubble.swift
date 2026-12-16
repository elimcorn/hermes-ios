import SwiftUI
import ChunUI
import UIKit

private struct StepsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    /// Live text override while streaming; falls back to `message.text` once committed.
    var displayText: String? = nil
    var isStreaming: Bool = false
    /// Last message of a consecutive run from the same sender: gets the tail and the time.
    var isLastOfRun: Bool = true
    var selectedDisplayName: String?
    var onRetry: (() -> Void)?
    var onRetryWithModel: (() -> Void)?
    /// Called with the server-provided choice when the user answers an approval prompt.
    var onApproval: ((String) -> Void)?
    /// True while the approval answer is being submitted; buttons are disabled.
    var approvalBusy: Bool = false
    var onQuote: ((String) -> Void)? = nil
    var onCopy: (() -> Void)? = nil
    var onRegenerate: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onShareMessage: (() -> Void)? = nil
    var onExportConversation: (() -> Void)? = nil
    var onExportJSON: (() -> Void)? = nil
    var onExportPDF: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var onFork: (() -> Void)? = nil
    var isFavorited: Bool = false
    var onToggleFavorite: (() -> Void)? = nil
    var fontScale: ChatFontScale = .standard
    var baseURL: String = ""
    var authToken: String? = nil
    var highlighted: Bool = false

    /// nil = follow the default (open while running, collapsed once finished).
    @ObservedObject private var speaker = SpeechSpeaker.shared
    @State private var expanded: Bool?
    /// nil = follow the default (open while streaming with no answer text yet, collapsed once answer arrives).
    @State private var reasoningExpanded: Bool?
    /// Expanded tool-step IDs showing full arguments / output detail (2.2.6).
    @State private var expandedStepIDs: Set<String> = []
    /// Step IDs whose long output (> 320 chars) has been expanded in full.
    @State private var fullOutputStepIDs: Set<String> = []
    /// Measured height of the expanded step list, clamped so it scrolls inside a
    /// bounded window instead of stretching the bubble without limit.
    @State private var stepsHeight: CGFloat = 0

    private static let stepsMaxHeight: CGFloat = 220
    private static let longOutputLimit: Int = 320

    private var isUser: Bool { message.role == .user }
    private var effectiveText: String { displayText ?? message.text }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isUser { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 7) {
                attachments

                if let reasoning = message.reasoning, !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    reasoningSection(reasoning)
                }

                if !subagentSteps.isEmpty { subagentSection }

                if !message.steps.isEmpty { activitySection }

                if !message.steersList.isEmpty { steersBlock }

                if !effectiveText.isEmpty {
                    MarkdownMessageView(text: effectiveText, isStreaming: isStreaming, baseURL: baseURL, authToken: authToken, fontScale: fontScale)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if message.approval != nil { approvalCard }

                if message.failed { failureBlock }

                if !isUser && speaker.speakingMessageID == message.id {
                    Button {
                        speaker.stop()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 13))
                            Text("停止朗读")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.accent.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("message.speech.stop")
                }

                metadataRow
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                bubbleShape
                    .fill(highlighted ? Theme.warning.opacity(0.22) : (isUser ? Theme.bubbleOut : Theme.bubbleIn))
            )
            .overlay(
                bubbleShape
                    .stroke(highlighted ? Theme.warning : Theme.bubbleStroke, lineWidth: highlighted ? 1.5 : 1)
            )
            .contextMenu {
                if !effectiveText.isEmpty {
                    Button {
                        UIPasteboard.general.string = effectiveText
                        onCopy?()
                    } label: {
                        Label("复制全文", systemImage: "doc.on.doc")
                    }
                    let plain = SpeechSpeaker.plainTextForSpeech(effectiveText)
                    if !plain.isEmpty && plain != effectiveText {
                        Button {
                            UIPasteboard.general.string = plain
                            onCopy?()
                        } label: {
                            Label("复制纯文本", systemImage: "text.alignleft")
                        }
                    }
                }
                if !MarkdownBlocks.code(in: effectiveText).isEmpty {
                    Button("复制代码") { UIPasteboard.general.string = MarkdownBlocks.code(in: effectiveText) }
                }
                if let onQuote {
                    Button("引用回复") { onQuote(MarkdownBlocks.quote(effectiveText)) }
                }
                if isUser, let onEdit {
                    Button(action: onEdit) {
                        Label("编辑并重发", systemImage: "pencil")
                    }
                }
                if !isUser, !isStreaming, !SpeechSpeaker.plainTextForSpeech(effectiveText).isEmpty {
                    let isSpeakingThis = speaker.speakingMessageID == message.id
                    Button {
                        speaker.toggle(messageID: message.id, markdownText: effectiveText)
                    } label: {
                        Label(isSpeakingThis ? "停止朗读" : "朗读",
                              systemImage: isSpeakingThis ? "stop.circle" : "speaker.wave.2")
                    }
                }
                if !isUser, !isStreaming, let onRegenerate {
                    Button(action: onRegenerate) {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                }
                if let onShareMessage {
                    Button(action: onShareMessage) {
                        Label("分享此消息", systemImage: "square.and.arrow.up")
                    }
                }
                if let onToggleFavorite {
                    Button(action: onToggleFavorite) {
                        Label(isFavorited ? "取消收藏" : "收藏", systemImage: isFavorited ? "star.slash" : "star")
                    }
                }
                if !isStreaming, let onFork {
                    Button(action: onFork) {
                        Label("从此处分叉", systemImage: "arrow.triangle.branch")
                    }
                }
                if let onExportConversation {
                    Button(action: onExportConversation) {
                        Label("导出对话 (Markdown)", systemImage: "doc.text")
                    }
                }
                if let onExportJSON {
                    Button(action: onExportJSON) {
                        Label("导出对话 (JSON)", systemImage: "curlybraces")
                    }
                }
                if let onExportPDF {
                    Button(action: onExportPDF) {
                        Label("导出对话 (PDF)", systemImage: "doc.richtext")
                    }
                }
                if !isStreaming, let onDelete {
                    Button(role: .destructive, action: onDelete) {
                        Label("删除此消息", systemImage: "trash")
                    }
                }
            }

            if !isUser { Spacer(minLength: 44) }
        }
        .padding(.bottom, isLastOfRun ? 2 : -3)
    }

    // MARK: - Activity steps

    private var stepsExpanded: Bool {
        expanded ?? (isStreaming || message.steps.contains { $0.state == .running })
    }

    private var activitySection: some View {
        let steps = message.steps
        let failed = steps.contains { $0.state == .failed }
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded = !stepsExpanded }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: failed ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(failed ? Theme.danger : Theme.textSecondary)
                    Text(activityHeader(steps: steps, failed: failed))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Image(systemName: stepsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if stepsExpanded {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(steps) { step in
                                activityRow(step).id(step.id)
                            }
                        }
                        .padding(.leading, 2)
                        .padding(.trailing, 4)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: StepsHeightKey.self, value: geo.size.height)
                            }
                        )
                    }
                    .frame(height: min(max(stepsHeight, 1), Self.stepsMaxHeight))
                    .onPreferenceChange(StepsHeightKey.self) { stepsHeight = $0 }
                    .onChange(of: steps.count) { _, _ in
                        guard let last = steps.last else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                    .onAppear {
                        guard let last = steps.last else { return }
                        DispatchQueue.main.async { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.stroke.opacity(0.06))
        )
    }

    private func activityHeader(steps: [TurnActivity], failed: Bool) -> String {
        if message.approval != nil { return "等待你的授权 · \(steps.count) 步" }
        let running = steps.contains { $0.state == .running }
        if running { return "正在执行 · \(steps.count) 步" }
        if failed { return "执行了 \(steps.count) 步 · 有失败" }
        return "执行了 \(steps.count) 步"
    }

    // MARK: - Reasoning Section (2.2.5)

    private var isReasoningExpanded: Bool {
        reasoningExpanded ?? (isStreaming && effectiveText.isEmpty)
    }

    private func reasoningSection(_ reasoning: String) -> some View {
        let trimmed = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    reasoningExpanded = !isReasoningExpanded
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "brain")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text(isStreaming && effectiveText.isEmpty ? "正在思考…" : "思考过程")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text("· \(trimmed.count) 字")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary.opacity(0.8))
                    Image(systemName: isReasoningExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("message.reasoning.toggle")

            if isReasoningExpanded {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(trimmed)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 160)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.accent.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.accent.opacity(0.18), lineWidth: 0.75)
        )
    }

    // MARK: - Live Subagents / Delegate Monitor (2.2.4)

    private var subagentSteps: [TurnActivity] {
        message.steps.filter(\.isSubagent)
    }

    private var subagentSection: some View {
        let agents = subagentSteps
        let activeCount = agents.filter { $0.state == .running }.count
        let failedCount = agents.filter { $0.state == .failed }.count
        let header: String = {
            if activeCount > 0 { return "子代理运行中 · \(activeCount)/\(agents.count)" }
            if failedCount > 0 { return "子代理任务 · \(agents.count) 项（有失败）" }
            return "子代理任务 · \(agents.count) 项已完成"
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(activeCount > 0 ? Theme.accent : (failedCount > 0 ? Theme.danger : Theme.online))
                Text(header)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }

            ForEach(agents) { agent in
                HStack(alignment: .top, spacing: 6) {
                    Circle()
                        .fill(agent.state == .running ? Theme.accent : (agent.state == .failed ? Theme.danger : Theme.online))
                        .frame(width: 6, height: 6)
                        .padding(.top, 4)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(agent.tool)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if !agent.summary.isEmpty {
                            Text(agent.summary)
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 4)
                    if let duration = agent.durationText {
                        Text(duration)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.stroke.opacity(0.06))
        )
        .accessibilityIdentifier("message.subagents")
    }

    // MARK: - Expandable Tool Step Row (2.2.6)

    private func activityRow(_ step: TurnActivity) -> some View {
        let isDetailOpen = expandedStepIDs.contains(step.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: stepIcon(step))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(stepColor(step.state))
                    .frame(width: 12, alignment: .center)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(step.tool)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if step.hasExpandableDetail {
                            Image(systemName: isDetailOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if !isDetailOpen, !step.summary.isEmpty {
                        Text(step.summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(step.state == .failed ? Theme.danger : Theme.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if let duration = step.durationText {
                    Text(duration)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard step.hasExpandableDetail else { return }
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isDetailOpen {
                        expandedStepIDs.remove(step.id)
                    } else {
                        expandedStepIDs.insert(step.id)
                    }
                }
            }

            if isDetailOpen {
                stepDetailBox(step)
            }
        }
    }

    private func stepDetailBox(_ step: TurnActivity) -> some View {
        let isFull = fullOutputStepIDs.contains(step.id)
        return VStack(alignment: .leading, spacing: 6) {
            if let args = step.arguments?.trimmingCharacters(in: .whitespacesAndNewlines), !args.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("参数")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(args)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }

            if let detail = step.detailText, !detail.isEmpty {
                let isLong = detail.count > Self.longOutputLimit
                let shown = (isLong && !isFull) ? String(detail.prefix(Self.longOutputLimit)) + "…" : detail
                VStack(alignment: .leading, spacing: 3) {
                    Text("输出")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(shown)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(step.state == .failed ? Theme.danger : Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if isLong {
                        Button(isFull ? "收起长输出" : "展开全部（\(detail.count) 字）") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                if isFull {
                                    fullOutputStepIDs.remove(step.id)
                                } else {
                                    fullOutputStepIDs.insert(step.id)
                                }
                            }
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.codeBG)
        )
        .padding(.leading, 17)
    }

    private func stepColor(_ state: TurnActivity.State) -> Color {
        switch state {
        case .running: return Theme.accent
        case .done: return Theme.textSecondary
        case .failed: return Theme.danger
        }
    }

    private func stepIcon(_ step: TurnActivity) -> String {
        switch step.state {
        case .running: return "circle.dotted"
        case .done: return Self.toolIcon(step.tool)
        case .failed: return "xmark.octagon.fill"
        }
    }

    static func toolIcon(_ tool: String) -> String {
        let name = tool.lowercased()
        if name.contains("terminal") || name.contains("shell") { return "terminal.fill" }
        if name.contains("code") || name.contains("python") { return "chevron.left.forwardslash.chevron.right" }
        if name.contains("browser") || name.contains("browse") { return "globe" }
        if name.contains("search") || name.contains("web") { return "magnifyingglass" }
        if name.contains("file") || name.contains("read") || name.contains("write") || name.contains("patch") {
            return "doc.text"
        }
        if name.contains("agent") || name.contains("delegate") { return "person.2.fill" }
        if name.contains("memory") { return "brain" }
        if name.contains("skill") { return "sparkles" }
        if name.contains("cron") || name.contains("job") { return "clock" }
        return "wrench.and.screwdriver.fill"
    }

    // MARK: - Approval card

    /// Deny first (most prominent), then once, then the broader grants.
    private var orderedChoices: [String] {
        guard let choices = message.approval?.choices else { return [] }
        let rank: [String: Int] = ["deny": 0, "once": 1, "approve": 1, "session": 2, "always": 3]
        return choices.enumerated().sorted { lhs, rhs in
            let l = rank[lhs.element] ?? 9
            let r = rank[rhs.element] ?? 9
            return l == r ? lhs.offset < rhs.offset : l < r
        }.map { $0.element }
    }

    private func confirmMessage(for choice: String) -> String {
        switch choice {
        case "always":
            return "选择“始终允许”后，该工具在之后不再询问。请确认你信任这项操作。"
        case "session":
            return "选择“本会话内允许”后，该工具在本会话中不再询问，会话结束后失效。"
        default:
            return "请确认你信任这项操作。"
        }
    }

    private func approvalLabel(_ choice: String) -> String {
        switch choice {
        case "once", "approve": return "仅本次允许"
        case "session": return "本会话内允许"
        case "always": return "始终允许"
        case "deny": return "拒绝"
        default: return choice
        }
    }

    private var approvalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text("需要你的授权")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }

            if let detail = message.approval?.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let command = message.approval?.command, !command.isEmpty {
                Text(command)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.stroke.opacity(0.08))
                    )
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(orderedChoices, id: \.self) { choice in
                    approvalButton(choice)
                }
            }
            .opacity(approvalBusy ? 0.55 : 1)
            .disabled(approvalBusy)

            if approvalBusy {
                Text("正在提交授权…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.danger.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.danger.opacity(0.35), lineWidth: 1)
        )
    }

    private func approvalButton(_ choice: String) -> some View {
        let isDeny = choice == "deny"
        let isPrimary = choice == "once" || choice == "approve"
        let tint: Color = isDeny ? Theme.danger : (isPrimary ? Theme.accent : Theme.textSecondary)
        return Button {
            if choice == "always" || choice == "session" {
                AppHelper.shared.showBottomAlert(
                    title: "确认\(approvalLabel(choice))？",
                    message: confirmMessage(for: choice),
                    actions: [
                        CCAlertAction(title: "确认\(approvalLabel(choice))", role: .default) {
                            onApproval?(choice)
                        },
                        CCAlertAction(title: "取消", role: .secondary)
                    ]
                )
            } else {
                onApproval?(choice)
            }
        } label: {
            Text(approvalLabel(choice))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isDeny ? Color.white : tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDeny ? Theme.danger : tint.opacity(isPrimary ? 0.14 : 0.08))
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("approval.\(choice)")
    }

    /// Shows what was injected into the running turn, so a steer is not invisible.
    private var steersBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(message.steersList.enumerated()), id: \.offset) { _, text in
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "text.append")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 1)
                    Text("插入指令：\(text)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.accent.opacity(0.08))
        )
    }

    /// The failure reason is a separate field, so it never enters the request history.
    private var failureBlock: some View {
        let stopped = message.failureReason == "已停止"
        let tint = stopped ? Theme.textSecondary : Theme.danger
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: stopped ? "stop.circle" : "exclamationmark.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(stopped ? "已停止" : "失败")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
            }

            if let reason = message.failureReason, !reason.isEmpty, !stopped {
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
            if message.edited == true {
                Text("已编辑")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            if isFavorited {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.warning)
            }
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
            if attachment.kind == .image {
                if let data = attachment.data, let image = UIImage(data: data) {
                    Button {
                        AppHelper.shared.presentSheet(.sheet) {
                            ImageAttachmentPreviewSheet(attachment: attachment)
                        }
                    } label: {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 168, height: 168)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看图片 \(attachment.name)")
                } else if let rawURL = attachment.remoteURL, let url = URL(string: rawURL) {
                    Button {
                        AppHelper.shared.presentSheet(.sheet) {
                            ImageAttachmentPreviewSheet(attachment: attachment)
                        }
                    } label: {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case let .success(img):
                                img.resizable()
                                    .scaledToFill()
                                    .frame(width: 168, height: 168)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            case .empty:
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Theme.stroke.opacity(0.08))
                                    ProgressView()
                                }
                                .frame(width: 168, height: 168)
                            case .failure:
                                imageFallbackChip(attachment.name)
                            @unknown default:
                                imageFallbackChip(attachment.name)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看图片 \(attachment.name)")
                } else {
                    imageFallbackChip(attachment.name)
                }
            } else {
                let iconName: String = {
                    switch attachment.kind {
                    case .video: return "video.fill"
                    case .audio: return "waveform"
                    default: return "doc.fill"
                    }
                }()
                let chip = HStack(spacing: 7) {
                    Image(systemName: iconName)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.accent)
                    Text(attachment.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let note = attachment.placeholderNote, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    } else if attachment.isTruncated == true {
                        Text("已截断")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.warning)
                    }
                    Spacer(minLength: 0)
                    if attachment.data != nil {
                        Image(systemName: "eye")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.stroke.opacity(0.06))
                )

                if let rawData = attachment.data {
                    Button {
                        let safeName = attachment.name.replacingOccurrences(of: "/", with: "_")
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("ql-\(attachment.id)-\(safeName)")
                        if (try? rawData.write(to: url, options: .atomic)) != nil {
                            AppHelper.shared.presentSheet(.sheet) {
                                QuickLookPreviewView(fileURL: url)
                            }
                        }
                    } label: {
                        chip
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("预览附件 \(attachment.name)")
                } else {
                    chip
                }
            }
        }
    }

    private func imageFallbackChip(_ name: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "photo")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Text("[图片] \(name)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.stroke.opacity(0.06))
        )
    }

    static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }
}

/// Three-dot typing bubble driven by TimelineView phase modulo (zero repeatForever).
struct TypingBubble: View {
    var body: some View {
        HStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let elapsed = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        let wave = (sin(elapsed * 5.2 - Double(index) * 0.9) + 1) * 0.5
                        Circle()
                            .fill(Color.cc.mutedForeground)
                            .frame(width: 6, height: 6)
                            .scaleEffect(0.55 + 0.45 * wave)
                            .opacity(0.4 + 0.6 * wave)
                    }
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
        .accessibilityLabel("正在回复")
    }
}


/// Full-screen preview sheet for local or remote image attachments.
private struct ImageAttachmentPreviewSheet: View {
    let attachment: ChatAttachment

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: attachment.name.isEmpty ? "图片" : attachment.name,
                       leadingTitle: "关闭",
                       onLeading: { AppHelper.shared.dismissSheet() })
            ZStack {
                Theme.bg.ignoresSafeArea()
                if let data = attachment.data, let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                } else if let rawURL = attachment.remoteURL, let url = URL(string: rawURL) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case let .success(img):
                            img.resizable()
                                .scaledToFit()
                                .padding(12)
                        case .empty:
                            ProgressView()
                        case .failure:
                            Text("图片加载失败")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                        @unknown default:
                            EmptyView()
                        }
                    }
                } else {
                    Text("[图片]")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
    }
}
