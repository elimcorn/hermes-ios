import WidgetKit
import SwiftUI
import AppIntents
#if canImport(ActivityKit)
import ActivityKit
#endif

// MARK: - C-11 Home Screen Widget (Small & Medium)

struct HermesWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: AppGroupStore.WidgetSnapshot
}

struct HermesWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HermesWidgetEntry {
        HermesWidgetEntry(date: Date(), snapshot: AppGroupStore.WidgetSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (HermesWidgetEntry) -> Void) {
        completion(HermesWidgetEntry(date: Date(), snapshot: AppGroupStore.loadSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HermesWidgetEntry>) -> Void) {
        let entry = HermesWidgetEntry(date: Date(), snapshot: AppGroupStore.loadSnapshot())
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct HermesWidgetView: View {
    let entry: HermesWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Hermes")
                    .font(.system(size: 13, weight: .bold))
                if entry.snapshot.activeRunCount > 0 {
                    Text("\(entry.snapshot.activeRunCount) 运行中")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.blue)
                }
                Spacer(minLength: 0)
                if let newURL = URL(string: "hermespanel://new") {
                    Link(destination: newURL) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.blue)
                    }
                }
            }

            if entry.snapshot.recentConversations.isEmpty {
                Spacer(minLength: 0)
                Text("暂无最近对话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                let limit = family == .systemSmall ? 2 : 3
                ForEach(entry.snapshot.recentConversations.prefix(limit)) { conv in
                    if let url = URL(string: "hermespanel://chat/\(conv.id)") {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(conv.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                if family != .systemSmall && !entry.snapshot.hidePreviews && !conv.preview.isEmpty {
                                    Text(conv.preview)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if family != .systemSmall, let jobName = entry.snapshot.lastJobName {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text("\(jobName) · \(entry.snapshot.lastJobNextRun ?? entry.snapshot.lastJobStatus ?? "")")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct HermesRecentWidget: Widget {
    let kind: String = "HermesRecentWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HermesWidgetProvider()) { entry in
            HermesWidgetView(entry: entry)
        }
        .configurationDisplayName("Hermes 最近对话")
        .description("快速打开最近 3 个对话、新建对话并查看运行与定时任务状态。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - E-01 Dynamic Island / Lock Screen Live Activity

@available(iOS 18.6, *)
struct StopRunLiveActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "停止当前生成"
    static let description = IntentDescription("停止 Hermes 当前后台运行的回复。")

    @Parameter(title: "Run ID")
    var runID: String

    init() {
        self.runID = ""
    }

    init(runID: String) {
        self.runID = runID
    }

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults(suiteName: AppGroupStore.suiteName) ?? .standard
        defaults.set(runID, forKey: "hermes.liveActivity.stopRequestedRunID")
        return .result()
    }
}

#if canImport(ActivityKit)
struct HermesRunLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HermesRunActivityAttributes.self) { context in
            // Lock Screen banner
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.conversationTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(context.attributes.modelName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("· \(context.state.statusLabel)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(context.state.status == "failed" ? .red : .blue)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if context.state.status == "running" || context.state.status == "waiting_approval" {
                        Button(intent: StopRunLiveActivityIntent(runID: context.attributes.runID)) {
                            Text("停止")
                                .font(.caption2.weight(.semibold))
                        }
                        .tint(.red)
                    }
                }
            }
            .padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.attributes.conversationTitle)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption2.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text("\(context.attributes.modelName) · \(context.state.statusLabel)")
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        if context.state.status == "running" {
                            Button(intent: StopRunLiveActivityIntent(runID: context.attributes.runID)) {
                                Text("停止").font(.caption2.weight(.semibold))
                            }
                            .tint(.red)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "sparkles")
                    .foregroundStyle(.blue)
            } compactTrailing: {
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption2.monospacedDigit())
                    .frame(width: 44)
            } minimal: {
                Image(systemName: "sparkles")
                    .foregroundStyle(.blue)
            }
        }
    }
}
#endif

@main
struct HermesPanelWidgetBundle: WidgetBundle {
    var body: some Widget {
        HermesRecentWidget()
        #if canImport(ActivityKit)
        HermesRunLiveActivityWidget()
        #endif
    }
}
