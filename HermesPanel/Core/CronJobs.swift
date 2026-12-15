import Foundation

/// One scheduled job as reported by the gateway's `/api/jobs` endpoint.
/// The JSON carries more fields than the phone needs; only what the list and
/// the editor show is decoded, and every optional field is tolerated so an
/// older or newer gateway still renders.
struct CronJob: Decodable, Identifiable, Hashable {
    struct Repeat: Decodable, Hashable {
        var times: Int?
        var completed: Int?
    }

    private struct ScheduleObject: Decodable {
        var kind: String?
        var expr: String?
        var runAt: String?
        var display: String?

        enum CodingKeys: String, CodingKey {
            case kind, expr, display
            case runAt = "run_at"
        }
    }

    var id: String
    var name: String
    var prompt: String
    var schedule: String
    var scheduleDisplay: String?
    var enabled: Bool
    var state: String?
    var nextRunAt: String?
    var lastRunAt: String?
    var lastStatus: String?
    var lastError: String?
    var deliver: String?
    var skills: [String]?
    var pausedReason: String?
    var repeatRule: Repeat?
    var timezone: String?
    var endAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, prompt, schedule, enabled, state, deliver, skills, timezone
        case scheduleDisplay = "schedule_display"
        case nextRunAt = "next_run_at"
        case lastRunAt = "last_run_at"
        case lastStatus = "last_status"
        case lastError = "last_error"
        case pausedReason = "paused_reason"
        case repeatRule = "repeat"
        case endAt = "end_at"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? ""
        name = (try? container.decode(String.self, forKey: .name)) ?? ""
        prompt = (try? container.decode(String.self, forKey: .prompt)) ?? ""
        if let text = try? container.decode(String.self, forKey: .schedule) {
            schedule = text
        } else if let object = try? container.decode(ScheduleObject.self, forKey: .schedule) {
            schedule = object.expr ?? object.runAt ?? object.display ?? ""
        } else {
            schedule = ""
        }
        scheduleDisplay = try? container.decodeIfPresent(String.self, forKey: .scheduleDisplay)
        enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        state = try? container.decodeIfPresent(String.self, forKey: .state)
        nextRunAt = try? container.decodeIfPresent(String.self, forKey: .nextRunAt)
        lastRunAt = try? container.decodeIfPresent(String.self, forKey: .lastRunAt)
        lastStatus = try? container.decodeIfPresent(String.self, forKey: .lastStatus)
        lastError = try? container.decodeIfPresent(String.self, forKey: .lastError)
        deliver = try? container.decodeIfPresent(String.self, forKey: .deliver)
        skills = try? container.decodeIfPresent([String].self, forKey: .skills)
        pausedReason = try? container.decodeIfPresent(String.self, forKey: .pausedReason)
        repeatRule = try? container.decodeIfPresent(Repeat.self, forKey: .repeatRule)
        timezone = try? container.decodeIfPresent(String.self, forKey: .timezone)
        endAt = try? container.decodeIfPresent(String.self, forKey: .endAt)
    }

    /// Memberwise init for previews and tests.
    init(id: String, name: String, prompt: String, schedule: String,
         scheduleDisplay: String? = nil, enabled: Bool = true, state: String? = nil,
         nextRunAt: String? = nil, lastRunAt: String? = nil, lastStatus: String? = nil,
         lastError: String? = nil, deliver: String? = nil, skills: [String]? = nil,
         pausedReason: String? = nil, repeatRule: Repeat? = nil, timezone: String? = nil, endAt: String? = nil) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.scheduleDisplay = scheduleDisplay
        self.enabled = enabled
        self.state = state
        self.nextRunAt = nextRunAt
        self.lastRunAt = lastRunAt
        self.lastStatus = lastStatus
        self.lastError = lastError
        self.deliver = deliver
        self.skills = skills
        self.pausedReason = pausedReason
        self.repeatRule = repeatRule
        self.timezone = timezone
        self.endAt = endAt
    }

    /// Validates optional repeat count text. Empty means unlimited; otherwise must be a positive integer.
    static func parseRepeatTimes(_ raw: String) -> (value: Int?, error: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        guard let count = Int(trimmed), count > 0 else {
            return (nil, "重复次数需为正整数（留空表示不限次数）")
        }
        return (count, nil)
    }

    var title: String { name.isEmpty ? "未命名任务" : name }
    /// Gateway `/api/jobs/{job_id}/runs` strictly validates 12-char lowercase hex IDs.
    var isValidRunHistoryID: Bool {
        id.count == 12 && id.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
    var isPaused: Bool { !enabled || state == "paused" }
    var isRunning: Bool { state == "running" }

    /// What the schedule reads as on the list row.
    var scheduleText: String {
        if let display = scheduleDisplay, !display.isEmpty { return display }
        if !schedule.isEmpty { return schedule }
        return "—"
    }

    var statusTitle: String {
        if isRunning { return "运行中" }
        switch (state ?? "").lowercased() {
        case "paused": return "已暂停"
        case "completed", "finished": return "已完成"
        case "error", "failed": return "出错"
        case "disabled": return "已停用"
        default: return enabled ? "已启用" : "已暂停"
        }
    }

    var lastStatusTitle: String {
        guard let raw = lastStatus, !raw.isEmpty else { return "尚未运行" }
        switch raw.lowercased() {
        case "ok", "success", "succeeded": return "上次成功"
        case "error", "failed": return "上次失败"
        case "blocked_config": return "上次被配置阻塞"
        case "interrupted": return "上次被中断"
        default: return "上次：\(raw)"
        }
    }

    var isLastFailure: Bool {
        guard let raw = lastStatus?.lowercased() else { return false }
        return raw != "ok" && raw != "success" && raw != "succeeded"
    }

    var deliverText: String {
        guard let deliver, !deliver.isEmpty else { return "仅保存" }
        if deliver == "local" { return "仅保存" }
        if deliver == "origin" { return "原会话" }
        if deliver == "telegram" { return "Telegram" }
        return deliver
    }

    var nextRunDate: Date? { CronJobDate.parse(nextRunAt) }
    var lastRunDate: Date? { CronJobDate.parse(lastRunAt) }
    var endAtDate: Date? { CronJobDate.parse(endAt) }
    var endAtText: String? {
        guard let date = endAtDate else { return nil }
        return BeijingTime.short(date)
    }

    var nextRunText: String {
        guard let date = nextRunDate else { return isPaused ? "—" : "未排程" }
        return BeijingTime.short(date)
    }

    var lastRunText: String {
        guard let date = lastRunDate else { return "—" }
        return BeijingTime.short(date)
    }

    /// Repeat progress, e.g. "已执行 2/5 次"; nil when the job never repeats.
    var repeatText: String? {
        guard let repeatRule else { return nil }
        let completed = repeatRule.completed ?? 0
        if let times = repeatRule.times, times > 0 {
            return "已执行 \(completed)/\(times) 次"
        }
        return completed > 0 ? "已执行 \(completed) 次" : nil
    }

    /// Skills attached to the job, joined for the card row.
    var skillsText: String? {
        guard let skills, !skills.isEmpty else { return nil }
        return skills.joined(separator: "、")
    }

    /// Active jobs first (soonest next run on top), paused/finished last,
    /// with a stable title order for ties.
    static func sortedForList(_ jobs: [CronJob]) -> [CronJob] {
        jobs.sorted { lhs, rhs in
            if lhs.isPaused != rhs.isPaused { return !lhs.isPaused }
            let left = lhs.nextRunDate ?? .distantFuture
            let right = rhs.nextRunDate ?? .distantFuture
            if left != right { return left < right }
            return lhs.title.localizedCompare(rhs.title) == .orderedAscending
        }
    }

    /// One-line subtitle for the list row: schedule + next run.
    var subtitle: String {
        if isPaused { return scheduleText }
        if isRunning { return "\(scheduleText) · 正在运行" }
        return "\(scheduleText) · 下次 \(nextRunText)"
    }
}

/// Tolerant parser for the ISO-8601 timestamps the gateway stores.
enum CronJobDate {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let naive: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = withFraction.date(from: text) { return date }
        if let date = plain.date(from: text) { return date }
        if let date = naive.date(from: text) { return date }
        // Some gateways store "+00:00" instead of "Z"; ISO8601DateFormatter handles
        // that on modern iOS, but a fractional + offset mix can still slip through.
        let normalized = text.replacingOccurrences(of: "+00:00", with: "Z")
        return withFraction.date(from: normalized) ?? plain.date(from: normalized)
    }
}

/// The user reads every time in Beijing time, whatever the device timezone is.
enum BeijingTime {
    private static let zone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current

    private static let shortFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = zone
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private static let fullFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func short(_ date: Date) -> String { shortFormatter.string(from: date) }
    static func full(_ date: Date) -> String { fullFormatter.string(from: date) }
}


/// One historical execution of a scheduled job (`GET /api/jobs/{job_id}/runs`).
struct CronRun: Decodable, Identifiable, Hashable {
    var id: String
    var jobID: String?
    var status: String?
    var claimedAt: String?
    var startedAt: String?
    var finishedAt: String?
    var durationMS: Int?
    var error: String?
    var deliveryOutcome: String?
    var outputPreview: String?
    var hasOutput: Bool?
    var output: String?
    var outputTruncated: Bool?

    enum CodingKeys: String, CodingKey {
        case id, status, error, output
        case jobID = "job_id"
        case claimedAt = "claimed_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case durationMS = "duration_ms"
        case deliveryOutcome = "delivery_outcome"
        case outputPreview = "output_preview"
        case hasOutput = "has_output"
        case outputTruncated = "output_truncated"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        jobID = try? c.decodeIfPresent(String.self, forKey: .jobID)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        claimedAt = try? c.decodeIfPresent(String.self, forKey: .claimedAt)
        startedAt = try? c.decodeIfPresent(String.self, forKey: .startedAt)
        finishedAt = try? c.decodeIfPresent(String.self, forKey: .finishedAt)
        if let ms = try? c.decode(Int.self, forKey: .durationMS) {
            durationMS = ms
        } else if let dbl = try? c.decode(Double.self, forKey: .durationMS) {
            durationMS = Int(dbl.rounded())
        } else if let str = try? c.decode(String.self, forKey: .durationMS),
                  let dbl = Double(str.trimmingCharacters(in: .whitespaces)) {
            durationMS = Int(dbl.rounded())
        } else {
            durationMS = nil
        }
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        deliveryOutcome = try? c.decodeIfPresent(String.self, forKey: .deliveryOutcome)
        outputPreview = try? c.decodeIfPresent(String.self, forKey: .outputPreview)
        hasOutput = try? c.decodeIfPresent(Bool.self, forKey: .hasOutput)
        output = try? c.decodeIfPresent(String.self, forKey: .output)
        outputTruncated = try? c.decodeIfPresent(Bool.self, forKey: .outputTruncated)
    }

    init(id: String, jobID: String? = nil, status: String? = nil,
         claimedAt: String? = nil, startedAt: String? = nil, finishedAt: String? = nil,
         durationMS: Int? = nil, error: String? = nil, deliveryOutcome: String? = nil,
         outputPreview: String? = nil, hasOutput: Bool? = nil,
         output: String? = nil, outputTruncated: Bool? = nil) {
        self.id = id
        self.jobID = jobID
        self.status = status
        self.claimedAt = claimedAt
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.durationMS = durationMS
        self.error = error
        self.deliveryOutcome = deliveryOutcome
        self.outputPreview = outputPreview
        self.hasOutput = hasOutput
        self.output = output
        self.outputTruncated = outputTruncated
    }

    var normalizedStatus: String {
        (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var isRunning: Bool {
        normalizedStatus == "claimed" || normalizedStatus == "running"
    }

    var isFailure: Bool {
        switch normalizedStatus {
        case "failed", "cancelled", "missed", "unknown": return true
        default: return false
        }
    }

    var statusTitle: String {
        switch normalizedStatus {
        case "completed": return "成功"
        case "failed": return "失败"
        case "running": return "运行中"
        case "claimed": return "排队中"
        case "cancelled": return "已取消"
        case "missed": return "已错过"
        default: return "未知"
        }
    }

    var statusIcon: String {
        switch normalizedStatus {
        case "completed": return "checkmark.circle.fill"
        case "failed": return "xmark.octagon.fill"
        case "running": return "arrow.triangle.2.circlepath"
        case "claimed": return "clock"
        case "cancelled": return "minus.circle"
        case "missed": return "exclamationmark.triangle"
        default: return "questionmark.circle"
        }
    }

    var primaryTimestampRaw: String? {
        if let claimedAt, !claimedAt.isEmpty { return claimedAt }
        if let startedAt, !startedAt.isEmpty { return startedAt }
        return nil
    }

    var primaryTimeText: String {
        Self.formatTimestamp(primaryTimestampRaw, full: false)
    }

    static func formatTimestamp(_ raw: String?, full: Bool) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        if let date = CronJobDate.parse(raw) {
            return full ? BeijingTime.full(date) : BeijingTime.short(date)
        }
        return raw
    }

    /// Formats duration according to the R-05 spec.
    static func formatDuration(ms: Int?) -> String {
        guard let ms, ms >= 0 else { return "—" }
        if ms < 1000 { return "不到 1 秒" }
        let seconds = Double(ms) / 1000.0
        if seconds < 60 {
            return String(format: "%.1f 秒", seconds)
        }
        let totalSeconds = Int(seconds.rounded(.down))
        if totalSeconds < 3600 {
            let m = totalSeconds / 60
            let s = totalSeconds % 60
            return String(format: "%d 分 %02d 秒", m, s)
        }
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        return String(format: "%d 小时 %02d 分", h, m)
    }

    var durationText: String {
        if isRunning, durationMS == nil { return "运行中" }
        return Self.formatDuration(ms: durationMS)
    }

    func mergingDetail(_ detail: CronRun) -> CronRun {
        var copy = self
        copy.jobID = detail.jobID ?? copy.jobID
        copy.status = detail.status ?? copy.status
        copy.claimedAt = detail.claimedAt ?? copy.claimedAt
        copy.startedAt = detail.startedAt ?? copy.startedAt
        copy.finishedAt = detail.finishedAt ?? copy.finishedAt
        copy.durationMS = detail.durationMS ?? copy.durationMS
        copy.error = detail.error ?? copy.error
        copy.deliveryOutcome = detail.deliveryOutcome ?? copy.deliveryOutcome
        copy.outputPreview = detail.outputPreview ?? copy.outputPreview
        copy.hasOutput = detail.hasOutput ?? copy.hasOutput
        copy.output = detail.output ?? copy.output
        copy.outputTruncated = detail.outputTruncated ?? copy.outputTruncated
        return copy
    }
}

struct JobRunsPage: Decodable {
    var runs: [CronRun]
    var hasMore: Bool?
    var nextBefore: String?

    enum CodingKeys: String, CodingKey {
        case runs
        case hasMore = "has_more"
        case nextBefore = "next_before"
    }
}
