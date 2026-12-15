import SwiftUI

/// One row's edit payload. `id` is unique per sheet presentation so `.sheet(item:)`
/// re-creates the editor when a different job is picked.
struct JobDraft: Identifiable {
    let id: String
    let jobID: String?
    var name: String
    var schedule: String
    var prompt: String
    var deliver: String
    var skills: [String]
    var repeatTimesText: String
    var timezone: String
    var endAtDate: Date?

    init(job: CronJob?) {
        if let job {
            id = job.id
            jobID = job.id
            name = job.name
            schedule = job.schedule
            prompt = job.prompt
            deliver = job.deliver ?? "telegram"
            skills = job.skills ?? []
            repeatTimesText = job.repeatRule?.times.map(String.init) ?? ""
            timezone = (job.timezone?.isEmpty == false) ? (job.timezone ?? "Asia/Shanghai") : "Asia/Shanghai"
            endAtDate = job.endAtDate
        } else {
            id = "new-\(UUID().uuidString)"
            jobID = nil
            name = ""
            schedule = "0 9 * * *"
            prompt = ""
            deliver = "telegram"
            skills = []
            repeatTimesText = ""
            timezone = "Asia/Shanghai"
            endAtDate = nil
        }
    }
}

enum JobFilter: String, CaseIterable {
    case all, active, paused

    var title: String {
        switch self {
        case .all: return "全部"
        case .active: return "启用"
        case .paused: return "已暂停"
        }
    }
}

/// 设置 → 定时任务：查看、创建、暂停、立即运行与删除网关上的 cron 任务。
struct RoutinesView: View {
    @EnvironmentObject private var store: AppStore
    let onBack: () -> Void

    @State private var editor: JobDraft?
    @State private var runsJob: CronJob?
    @State private var pendingDelete: CronJob?
    @State private var filter: JobFilter = .all
    @State private var jobSearch = ""

    private var activeCount: Int { store.jobs.filter { !$0.isPaused }.count }

    private var visibleJobs: [CronJob] {
        let filtered: [CronJob]
        switch filter {
        case .all: filtered = store.jobs
        case .active: filtered = store.jobs.filter { !$0.isPaused }
        case .paused: filtered = store.jobs.filter { $0.isPaused }
        }
        let query = jobSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? filtered : filtered.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func count(for item: JobFilter) -> Int {
        switch item {
        case .all: return store.jobs.count
        case .active: return activeCount
        case .paused: return store.jobs.count - activeCount
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: "定时任务", leadingTitle: "返回", onLeading: onBack,
                       trailingTitle: "新建", onTrailing: { editor = JobDraft(job: nil) })

            CompatibilityBanner(capabilities: store.gatewayCapabilities, feature: "jobs_runs", title: "运行历史")
                .id(store.activeBackendID)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let error = store.jobsError, store.jobs.isEmpty {
                        messageCard(error, retry: true)
                    } else if store.jobsLoading && !store.jobsLoaded {
                        loadingCard
                    } else if store.jobs.isEmpty {
                        emptyCard
                    } else {
                        if let error = store.jobsError {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.danger)
                                .padding(.horizontal, 4)
                        }
                        summaryCard
                        if visibleJobs.isEmpty {
                            filteredEmptyCard
                        } else {
                            ForEach(visibleJobs) { job in
                                jobCard(job)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .refreshable {
                await store.refreshJobs(force: true)
            }
        }
        .background(Theme.bg)
        .task {
            await store.probeRunsIfNeeded()
            await store.refreshJobs()
        }
        .sheet(item: $editor) { draft in
            JobEditorView(draft: draft)
                .environmentObject(store)
        }
        .sheet(item: $runsJob) { job in
            JobRunsView(job: job)
                .environmentObject(store)
        }
        .confirmationDialog("删除这个定时任务？",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let job = pendingDelete {
                    pendingDelete = nil
                    Task { await store.deleteJob(job) }
                }
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("删除后无法恢复，服务器上排程的计划也会一并移除。")
        }
    }

    // MARK: - Cards

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("共 \(store.jobs.count) 个任务")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("· \(activeCount) 启用 · \(store.jobs.count - activeCount) 已暂停")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    Task { await store.refreshJobs(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.inputBG))
                }
                .buttonStyle(.plain)
                .disabled(store.jobsLoading)
                .accessibilityLabel("刷新任务")
            }
            HStack(spacing: 8) {
                ForEach(JobFilter.allCases, id: \.self) { item in
                    Button {
                        filter = item
                    } label: {
                        Text("\(item.title) \(count(for: item))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(filter == item ? Color.white : Theme.textPrimary)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(
                                Capsule().fill(filter == item ? Theme.accent : Theme.inputBG)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("routine.filter.\(item.rawValue)")
                }
            }
            TextField("搜索任务名称", text: $jobSearch)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("routine.search")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private var filteredEmptyCard: some View {
        Text(filter == .paused ? "没有已暂停的任务" : "没有启用中的任务")
            .font(.system(size: 13))
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private var loadingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在读取定时任务…")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 36)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 28))
                .foregroundStyle(Theme.textSecondary)
            Text("还没有定时任务")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Text("点右上角「新建」，让 Hermes 在服务器上按计划自动执行。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func messageCard(_ text: String, retry: Bool) -> some View {
        VStack(spacing: 10) {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.danger)
                .multilineTextAlignment(.center)
            if retry {
                Button("重试") {
                    Task { await store.refreshJobs(force: true) }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 26)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func jobCard(_ job: CronJob) -> some View {
        let busy = store.jobBusy.contains(job.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Text(job.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                Text(job.statusTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(job.isPaused ? Theme.textSecondary : Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(job.isPaused ? Theme.inputBG : Theme.accent)
                    )
            }

            if !job.prompt.isEmpty {
                Text(job.prompt)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
            }

            if let next = job.nextRunDate, !job.isPaused {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("下次运行：\(next.formatted(date: .abbreviated, time: .shortened)) · \(max(0, Int(next.timeIntervalSince(context.date) / 60))) 分钟后")
                        .font(.caption)
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("routine.nextRun.\(job.id)")
                }
            }

            HStack(spacing: 14) {
                Text(job.lastStatusTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(job.isLastFailure ? Theme.danger : Theme.textSecondary)
                if job.lastRunDate != nil {
                    Text("· 上次 \(job.lastRunText)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                Text("投递：\(job.deliverText)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }

            if job.repeatText != nil || job.skillsText != nil {
                HStack(spacing: 12) {
                    if let repeatText = job.repeatText {
                        Label(repeatText, systemImage: "repeat")
                    }
                    if let skillsText = job.skillsText {
                        Label(skillsText, systemImage: "wrench.and.screwdriver")
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }

            if let reason = job.pausedReason, !reason.isEmpty, job.isPaused {
                Text("暂停原因：\(reason)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            if let error = job.lastError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.danger)
                    .lineLimit(3)
            }

            HStack(spacing: 8) {
                actionButton(busy ? "…" : (job.isPaused ? "恢复" : "暂停")) {
                    Task { await store.setJobEnabled(job, enabled: job.isPaused) }
                }
                .disabled(busy)

                actionButton("立即运行") {
                    Task { await store.runJobNow(job) }
                }
                .disabled(busy)

                if store.gatewayCapabilities.jobsRuns && job.isValidRunHistoryID {
                    actionButton("记录") {
                        runsJob = job
                    }
                    .disabled(busy)
                    .accessibilityLabel("查看运行记录")
                    .accessibilityIdentifier("jobruns.open.\(job.id)")
                }

                actionButton("编辑") {
                    editor = JobDraft(job: job)
                }
                .disabled(busy)

                Spacer(minLength: 0)

                Button {
                    pendingDelete = job
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.danger)
                        .frame(width: 34, height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.inputBG))
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("删除任务")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.inputBG))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Editor

struct JobEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let draft: JobDraft

    @State private var name: String
    @State private var schedule: String
    @State private var prompt: String
    @State private var deliver: String
    @State private var selectedSkills: Set<String>
    @State private var repeatTimesText: String
    @State private var timezone: String
    @State private var hasEndAt: Bool
    @State private var endAtDate: Date
    @State private var saving = false
    @State private var localError: String?

    private static let timezonePresets: [(String, String)] = [
        ("北京时间", "Asia/Shanghai"),
        ("UTC", "UTC"),
        ("美西", "America/Los_Angeles"),
        ("美东", "America/New_York")
    ]

    private static let presets: [(String, String)] = [
        ("每天 08:00", "0 8 * * *"),
        ("工作日 09:00", "0 9 * * 1-5"),
        ("每周一 09:00", "0 9 * * 1"),
        ("每小时", "0 * * * *"),
        ("每 30 分钟", "every 30m")
    ]

    private static let deliverOptions: [(String, String)] = [
        ("telegram", "Telegram"),
        ("local", "仅保存"),
        ("origin", "原会话")
    ]

    init(draft: JobDraft) {
        self.draft = draft
        _name = State(initialValue: draft.name)
        _schedule = State(initialValue: draft.schedule)
        _prompt = State(initialValue: draft.prompt)
        _deliver = State(initialValue: draft.deliver)
        _selectedSkills = State(initialValue: Set(draft.skills))
        _repeatTimesText = State(initialValue: draft.repeatTimesText)
        _timezone = State(initialValue: draft.timezone)
        _hasEndAt = State(initialValue: draft.endAtDate != nil)
        _endAtDate = State(initialValue: draft.endAtDate ?? Date().addingTimeInterval(7 * 86_400))
    }

    private var availableSkillNames: [String] {
        var names = store.skills.map(\.name)
        for existing in selectedSkills where !names.contains(existing) {
            names.append(existing)
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            DarkHeader(title: draft.jobID == nil ? "新建定时任务" : "编辑定时任务",
                       leadingTitle: "取消", onLeading: { dismiss() },
                       trailingTitle: saving ? "保存中…" : "保存",
                       onTrailing: { if !saving { save() } })

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DarkField(title: "名称", placeholder: "例如：早间简报", text: $name)

                    DarkField(title: "计划时间", placeholder: "0 9 * * *  或  every 30m", text: $schedule)
                    Text("按北京时间（Asia/Shanghai）执行：支持 cron 表达式（0 9 * * *）或 every 30m / in 2h。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 7) {
                        Text("常用计划")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Self.presets, id: \.1) { preset in
                                    Button {
                                        schedule = preset.1
                                    } label: {
                                        Text(preset.0)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(schedule == preset.1 ? Color.white : Theme.textPrimary)
                                            .padding(.horizontal, 11)
                                            .frame(height: 32)
                                            .background(
                                                Capsule().fill(schedule == preset.1 ? Theme.accent : Theme.inputBG)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("执行内容")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        ZStack(alignment: .topLeading) {
                            if prompt.isEmpty {
                                Text("告诉 Hermes 每次要做什么，例如：总结今天的科技新闻并发给我。")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.textSecondary.opacity(0.8))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 12)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $prompt)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textPrimary)
                                .scrollContentBackground(.hidden)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(minHeight: 140)
                                .tint(Theme.accent)
                        }
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.inputBG))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(Theme.stroke.opacity(0.05), lineWidth: 1)
                        )
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text("结果投递")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 4) {
                            ForEach(Self.deliverOptions, id: \.0) { option in
                                Button {
                                    deliver = option.0
                                } label: {
                                    Text(option.1)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(deliver == option.0 ? Color.white : Theme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 34)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(deliver == option.0 ? Theme.accent : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.card))
                        Text("Telegram 会发到服务器配置的主聊天；「仅保存」只留在服务器上。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    DarkField(title: "重复次数（可选）",
                              placeholder: "留空表示不限次数，例如 5",
                              text: $repeatTimesText,
                              keyboard: .numberPad)

                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $hasEndAt) {
                            Text("设置结束时间（可选）")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                        }
                        .tint(Theme.accent)
                        if hasEndAt {
                            DatePicker("结束时间", selection: $endAtDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textPrimary)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))

                    VStack(alignment: .leading, spacing: 7) {
                        DarkField(title: "时区",
                                  placeholder: "Asia/Shanghai",
                                  text: $timezone)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Self.timezonePresets, id: \.1) { preset in
                                    Button {
                                        timezone = preset.1
                                    } label: {
                                        Text(preset.0)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(timezone == preset.1 ? Color.white : Theme.textPrimary)
                                            .padding(.horizontal, 11)
                                            .frame(height: 30)
                                            .background(
                                                Capsule().fill(timezone == preset.1 ? Theme.accent : Theme.inputBG)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("绑定技能（可选，多选）")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                            if !selectedSkills.isEmpty {
                                Text("已选 \(selectedSkills.count)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        if availableSkillNames.isEmpty {
                            Text(store.capabilitiesLoading ? "正在加载可用技能…" : "服务器未返回可选技能")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.vertical, 6)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(availableSkillNames, id: \.self) { skill in
                                        let picked = selectedSkills.contains(skill)
                                        Button {
                                            if picked {
                                                selectedSkills.remove(skill)
                                            } else {
                                                selectedSkills.insert(skill)
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                if picked {
                                                    Image(systemName: "checkmark")
                                                        .font(.system(size: 10, weight: .bold))
                                                }
                                                Text(skill)
                                                    .font(.system(size: 12, weight: .medium))
                                            }
                                            .foregroundStyle(picked ? Color.white : Theme.textPrimary)
                                            .padding(.horizontal, 11)
                                            .frame(height: 32)
                                            .background(
                                                Capsule().fill(picked ? Theme.accent : Theme.inputBG)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    if let message = localError ?? store.jobsError, !message.isEmpty {
                        Text(message)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.bg)
        .task {
            await store.refreshCapabilities()
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSchedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedSchedule.isEmpty else {
            localError = "名称和计划时间不能为空"
            return
        }
        let parsedRepeat = CronJob.parseRepeatTimes(repeatTimesText)
        if let repeatError = parsedRepeat.error {
            localError = repeatError
            return
        }
        localError = nil
        saving = true
        let orderedSkills = selectedSkills.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        Task {
            let endAtISO: String? = hasEndAt ? ISO8601DateFormatter().string(from: endAtDate) : nil
            let ok = await store.saveJob(id: draft.jobID,
                                         name: trimmedName,
                                         schedule: trimmedSchedule,
                                         prompt: prompt,
                                         deliver: deliver,
                                         skills: orderedSkills,
                                         repeatTimes: parsedRepeat.value,
                                         timezone: timezone,
                                         endAt: endAtISO)
            saving = false
            if ok { dismiss() }
        }
    }
}
