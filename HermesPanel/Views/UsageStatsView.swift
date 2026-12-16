import SwiftUI
import ChunUI

/// C-06: Usage statistics aggregated from server sessions (`GET /api/sessions`) and local sessions.
struct UsageStatsView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    enum TimeRange: String, CaseIterable, Identifiable {
        case today
        case week
        case month
        case all

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: return "今日"
            case .week: return "7 天"
            case .month: return "30 天"
            case .all: return "全部"
            }
        }

        func cutoffDate(now: Date = Date()) -> Date? {
            let cal = Calendar.current
            switch self {
            case .today: return cal.startOfDay(for: now)
            case .week: return cal.date(byAdding: .day, value: -7, to: now)
            case .month: return cal.date(byAdding: .day, value: -30, to: now)
            case .all: return nil
            }
        }
    }

    struct AggregatedStats: Equatable {
        var sessionCount: Int = 0
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        var cacheReadTokens: Int = 0
        var cacheWriteTokens: Int = 0
        var reasoningTokens: Int = 0
        var apiCallCount: Int = 0
        var estimatedCostUSD: Double = 0
        var hasCostData: Bool = false
        var topModels: [(model: String, totalTokens: Int, sessions: Int)] = []

        var totalTokens: Int { inputTokens + outputTokens }

        var cacheHitText: String {
            let denom = inputTokens + cacheReadTokens
            guard cacheReadTokens > 0, denom > 0 else { return "—" }
            let pct = Double(cacheReadTokens) / Double(denom) * 100.0
            return String(format: "%.1f%%", locale: Locale(identifier: "en_US_POSIX"), pct)
        }

        var costText: String {
            guard hasCostData else { return "—" }
            if estimatedCostUSD < 0.01 && estimatedCostUSD > 0 {
                return "< $0.01"
            }
            return String(format: "$%.2f", locale: Locale(identifier: "en_US_POSIX"), estimatedCostUSD)
        }

        static func == (lhs: AggregatedStats, rhs: AggregatedStats) -> Bool {
            lhs.sessionCount == rhs.sessionCount
                && lhs.inputTokens == rhs.inputTokens
                && lhs.outputTokens == rhs.outputTokens
                && lhs.cacheReadTokens == rhs.cacheReadTokens
                && lhs.cacheWriteTokens == rhs.cacheWriteTokens
                && lhs.reasoningTokens == rhs.reasoningTokens
                && lhs.apiCallCount == rhs.apiCallCount
                && lhs.estimatedCostUSD == rhs.estimatedCostUSD
                && lhs.hasCostData == rhs.hasCostData
        }
    }

    @State private var range: TimeRange = .week
    @AppStorage("usage.monthlyBudgetUSD") private var monthlyBudgetUSD: Double = 20
    @AppStorage("usage.budgetAlertEnabled") private var budgetAlertEnabled: Bool = false

    struct DailyPoint: Identifiable {
        let id: String
        let label: String
        let tokens: Int
    }

    static func dailyTrend(sessions: [ServerSession], days: Int = 7, now: Date = Date()) -> [DailyPoint] {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.dateFormat = "MM/dd"
        var points: [DailyPoint] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: now)),
                  let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            let dayTotal = sessions
                .filter { $0.updatedAt >= day && $0.updatedAt < next }
                .reduce(0) { $0 + ($1.inputTokens ?? 0) + ($1.outputTokens ?? 0) }
            let label = fmt.string(from: day)
            points.append(DailyPoint(id: label, label: label, tokens: dayTotal))
        }
        return points
    }

    static func aggregateServer(sessions: [ServerSession], range: TimeRange, now: Date = Date()) -> AggregatedStats {
        let cutoff = range.cutoffDate(now: now)
        let filtered = sessions.filter { session in
            guard let cutoff else { return true }
            return session.updatedAt >= cutoff
        }
        var stats = AggregatedStats()
        stats.sessionCount = filtered.count
        var byModel: [String: (tokens: Int, count: Int)] = [:]
        for s in filtered {
            let inp = s.inputTokens ?? 0
            let out = s.outputTokens ?? 0
            stats.inputTokens += inp
            stats.outputTokens += out
            stats.cacheReadTokens += s.cacheReadTokens ?? 0
            stats.cacheWriteTokens += s.cacheWriteTokens ?? 0
            stats.reasoningTokens += s.reasoningTokens ?? 0
            stats.apiCallCount += s.apiCallCount ?? 0
            if let cost = s.estimatedCostUSD {
                stats.estimatedCostUSD += cost
                stats.hasCostData = true
            }
            let modelName = (s.model?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "未知模型"
            let prev = byModel[modelName] ?? (0, 0)
            byModel[modelName] = (prev.tokens + inp + out, prev.count + 1)
        }
        stats.topModels = byModel
            .map { (model: $0.key, totalTokens: $0.value.tokens, sessions: $0.value.count) }
            .sorted {
                if $0.totalTokens != $1.totalTokens { return $0.totalTokens > $1.totalTokens }
                return $0.sessions > $1.sessions
            }
            .prefix(6)
            .map { $0 }
        return stats
    }

    static func aggregateLocal(conversations: [Conversation], range: TimeRange, now: Date = Date()) -> (count: Int, input: Int, output: Int, cacheRead: Int) {
        let cutoff = range.cutoffDate(now: now)
        let localOnly = conversations.filter { conv in
            guard conv.serverSessionID == nil else { return false }
            guard let cutoff else { return true }
            return conv.updatedAt >= cutoff
        }
        var input = 0
        var output = 0
        var cacheRead = 0
        for c in localOnly {
            input += c.promptTokens
            output += c.completionTokens
            cacheRead += c.cacheReadTokens ?? 0
        }
        return (localOnly.count, input, output, cacheRead)
    }

    var body: some View {
        let serverStats = Self.aggregateServer(sessions: store.allServerSessionsForStats, range: range)
        let localStats = Self.aggregateLocal(conversations: store.conversations, range: range)

        VStack(spacing: 0) {
            DarkHeader(title: "用量统计", leadingTitle: "返回", onLeading: onBack)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    CCSegmentedControl(
                        selection: $range,
                        items: TimeRange.allCases.map { ($0, $0.title) }
                    )
                    .accessibilityIdentifier("usage.range")

                    CCFormSection("服务器会话汇总") {
                        if store.usageStatsLoading && store.allServerSessionsForStats.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在读取服务器用量…")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.mutedForeground)
                            }
                            .padding(16)
                        } else if serverStats.sessionCount == 0 {
                            Text("当前时间范围内暂无服务器会话用量数据。")
                                .font(.body)
                                .foregroundStyle(Color.cc.mutedForeground)
                                .padding(16)
                        } else {
                            VStack(spacing: 0) {
                                statRow("会话数", value: "\(serverStats.sessionCount)")
                                statRow("总输入", value: ContextLimits.abbreviated(serverStats.inputTokens))
                                statRow("总输出", value: ContextLimits.abbreviated(serverStats.outputTokens))
                                statRow("缓存命中率", value: serverStats.cacheHitText)
                                if serverStats.cacheWriteTokens > 0 {
                                    statRow("缓存写入", value: ContextLimits.abbreviated(serverStats.cacheWriteTokens))
                                }
                                if serverStats.reasoningTokens > 0 {
                                    statRow("推理用量", value: ContextLimits.abbreviated(serverStats.reasoningTokens))
                                }
                                statRow("估算费用", value: serverStats.costText)
                                statRow("调用次数", value: serverStats.apiCallCount > 0 ? "\(serverStats.apiCallCount)" : "—", divider: false)
                            }
                        }
                    }

                    if !serverStats.topModels.isEmpty {
                        CCFormSection("模型 Top 排行") {
                            VStack(spacing: 0) {
                                ForEach(Array(serverStats.topModels.enumerated()), id: \.offset) { idx, item in
                                    statRow(
                                        ModelDisplay.pretty(item.model),
                                        value: "\(ContextLimits.abbreviated(item.totalTokens)) · \(item.sessions) 会话",
                                        divider: idx < serverStats.topModels.count - 1
                                    )
                                }
                            }
                        }
                    }

                    let trend = Self.dailyTrend(sessions: store.allServerSessionsForStats)
                    let maxTrend = max(trend.map(\.tokens).max() ?? 1, 1)
                    if trend.contains(where: { $0.tokens > 0 }) {
                        CCFormSection("近 7 天用量趋势") {
                            HStack(alignment: .bottom, spacing: 8) {
                                ForEach(trend) { pt in
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(pt.tokens > 0 ? Color.cc.primary : Color.cc.muted)
                                            .frame(height: max(6, CGFloat(pt.tokens) / CGFloat(maxTrend) * 64))
                                        Text(pt.label)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(Color.cc.mutedForeground)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                    }

                    CCFormSection("月度预算提醒（本机计算）") {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用月度预算提醒")
                                    .font(.body)
                                    .foregroundStyle(Color.cc.foreground)
                                Text(String(format: "预算上限 $%.0f · 当前区间 %@", monthlyBudgetUSD, serverStats.costText))
                                    .ccText(font: .cc.sm, color: (budgetAlertEnabled && serverStats.estimatedCostUSD > monthlyBudgetUSD) ? .cc.destructive : .cc.mutedForeground)
                            }
                            Spacer()
                            Toggle("", isOn: $budgetAlertEnabled)
                                .labelsHidden()
                                .tint(Color.cc.primary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }

                    CCFormSection("本机对话记录（估算）") {
                        VStack(spacing: 0) {
                            statRow("本机对话数", value: "\(localStats.count)")
                            statRow("最近一轮输入累计", value: ContextLimits.abbreviated(localStats.input))
                            statRow("最近一轮输出累计", value: ContextLimits.abbreviated(localStats.output), divider: false)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .refreshable {
                await store.loadUsageStatsSessions()
            }
        }
        .background(Color.cc.background)
        .task {
            await store.loadUsageStatsSessions()
        }
    }

    private func statRow(_ title: String, value: String, divider: Bool = true) -> some View {
        HStack {
            Text(title)
                .font(.body)
                .foregroundStyle(Color.cc.foreground)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .font(.body.monospacedDigit())
                .foregroundStyle(Color.cc.mutedForeground)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle()
                    .fill(Color.cc.border)
                    .frame(height: 0.5)
                    .padding(.leading, 16)
            }
        }
    }
}
