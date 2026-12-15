import SwiftUI
import UIKit

/// R-05: Scheduled job run history sheet (paginated list + push detail view).
struct JobRunsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let job: CronJob

    @State private var runs: [CronRun] = []
    @State private var hasMore = false
    @State private var nextBefore: String?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var errorMessage: String?
    @State private var loadedOnce = false
    @State private var statusFilter = "all"
    @State private var outputSearch = ""

    private var visibleRuns: [CronRun] {
        runs.filter { run in
            let statusMatches = statusFilter == "all"
                || (statusFilter == "success" && !run.isFailure && !run.isRunning)
                || (statusFilter == "failure" && run.isFailure)
                || (statusFilter == "running" && run.isRunning)
            let query = outputSearch.trimmingCharacters(in: .whitespacesAndNewlines)
            let textMatches = query.isEmpty || (run.outputPreview ?? "").localizedCaseInsensitiveContains(query)
                || (run.output ?? "").localizedCaseInsensitiveContains(query)
                || (run.error ?? "").localizedCaseInsensitiveContains(query)
            return statusMatches && textMatches
        }
    }

    private var hasRunningItem: Bool {
        runs.contains { $0.isRunning }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let error = errorMessage, runs.isEmpty {
                    errorState(error)
                } else if loading && !loadedOnce {
                    loadingState
                } else if runs.isEmpty {
                    emptyState
                } else {
                    listContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .navigationTitle("\(job.title) · 运行记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("jobruns.close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await loadInitial() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(loading)
                    .accessibilityLabel("刷新运行记录")
                    .accessibilityIdentifier("jobruns.refresh")
                }
            }
        }
        .task {
            await loadInitial()
        }
        .task(id: hasRunningItem) {
            guard hasRunningItem else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await refreshHeadSilently()
            }
        }
    }

    // MARK: - States

    private var loadingState: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在读取运行记录…")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 40)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "clock.badge.questionmark")
                .font(.system(size: 28))
                .foregroundStyle(Theme.textSecondary)
            Text("暂无运行记录")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Text("该任务执行后，每次运行的耗时与输出会记录在这里。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 40)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.danger)
                .multilineTextAlignment(.center)
            Button("重试") {
                Task { await loadInitial() }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.accent)
            .buttonStyle(.plain)
        }
        .padding(24)
    }

    private var listContent: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                TextField("搜索输出", text: $outputSearch)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("jobruns.search")
                HStack {
                    ForEach([("all", "全部"), ("success", "成功"), ("failure", "失败"), ("running", "运行中")], id: \.0) { value in
                        Button(value.1) { statusFilter = value.0 }
                            .font(.caption)
                            .accessibilityIdentifier("jobruns.filter.\(value.0)")
                    }
                }
                if let error = errorMessage {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }

                ForEach(visibleRuns) { run in
                    NavigationLink {
                        JobRunDetailView(job: job, initialRun: run) {
                            Task { await loadInitial() }
                        }
                        .environmentObject(store)
                    } label: {
                        runRow(run)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jobruns.row.\(run.id)")
                }

                if hasMore {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 6) {
                            if loadingMore {
                                ProgressView().controlSize(.small)
                            }
                            Text(loadingMore ? "加载中…" : "加载更多")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                    }
                    .buttonStyle(.plain)
                    .disabled(loadingMore)
                    .accessibilityIdentifier("jobruns.loadMore")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .refreshable {
            await loadInitial()
        }
        .accessibilityIdentifier("jobruns.list")
    }

    private func runRow(_ run: CronRun) -> some View {
        let tint = Self.statusColor(for: run)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: run.statusIcon)
                        .font(.system(size: 11, weight: .semibold))
                    Text(run.statusTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(tint.opacity(0.14)))

                Text(run.primaryTimeText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)

                Spacer(minLength: 4)

                Text(run.durationText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textSecondary)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let error = run.error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(error.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            } else if let preview = run.outputPreview, !preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(preview.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(run.isFailure ? Theme.danger.opacity(0.08) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(run.isFailure ? Theme.danger.opacity(0.32) : Theme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Networking

    private func loadInitial() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await store.fetchJobRuns(jobID: job.id, limit: 20, before: nil)
            runs = page.runs
            hasMore = page.hasMore ?? false
            nextBefore = page.nextBefore
            errorMessage = nil
            loadedOnce = true
        } catch is CancellationError {
        } catch {
            errorMessage = AppStore.friendly(error)
        }
    }

    private func refreshHeadSilently() async {
        guard !loading else { return }
        do {
            let page = try await store.fetchJobRuns(jobID: job.id, limit: 20, before: nil)
            let incomingIDs = Set(page.runs.map(\.id))
            let tail = runs.filter { !incomingIDs.contains($0.id) }
            runs = page.runs + tail
            if tail.isEmpty {
                hasMore = page.hasMore ?? false
                nextBefore = page.nextBefore
            }
        } catch {}
    }

    private func loadMore() async {
        guard !loadingMore, hasMore, let cursor = nextBefore, !cursor.isEmpty else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await store.fetchJobRuns(jobID: job.id, limit: 20, before: cursor)
            var existing = Set(runs.map(\.id))
            for item in page.runs where existing.insert(item.id).inserted {
                runs.append(item)
            }
            hasMore = page.hasMore ?? false
            nextBefore = page.nextBefore
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = AppStore.friendly(error)
        }
    }

    static func statusColor(for run: CronRun) -> Color {
        switch run.normalizedStatus {
        case "completed": return .green
        case "failed", "cancelled", "missed": return Theme.danger
        case "running": return Theme.accent
        case "claimed": return Theme.warning
        default: return Theme.textSecondary
        }
    }
}

/// Detail page for one historical cron run.
private struct JobRunDetailView: View {
    @EnvironmentObject private var store: AppStore

    let job: CronJob
    let initialRun: CronRun
    let onRerunTriggered: () -> Void

    @State private var run: CronRun
    @State private var loadingDetail = false
    @State private var detailError: String?
    @State private var rerunning = false

    init(job: CronJob, initialRun: CronRun, onRerunTriggered: @escaping () -> Void) {
        self.job = job
        self.initialRun = initialRun
        self.onRerunTriggered = onRerunTriggered
        _run = State(initialValue: initialRun)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerCard
                timestampsCard

                if let error = run.error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    errorCard(error)
                }

                outputCard

                if let detailError {
                    Text("读取完整输出失败：\(detailError)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, 4)
                }

                if run.isFailure {
                    rerunButton
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Theme.bg)
        .navigationTitle("运行详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDetail()
        }
    }

    private var headerCard: some View {
        let tint = JobRunsView.statusColor(for: run)
        return HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: run.statusIcon)
                    .font(.system(size: 13, weight: .semibold))
                Text(run.statusTitle)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(0.14)))

            Spacer(minLength: 4)

            if let delivery = run.deliveryOutcome, !delivery.isEmpty {
                Text("投递：\(delivery)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private var timestampsCard: some View {
        VStack(spacing: 8) {
            timeRow("排队时间", CronRun.formatTimestamp(run.claimedAt, full: true))
            Divider().overlay(Theme.hairline)
            timeRow("开始时间", CronRun.formatTimestamp(run.startedAt, full: true))
            Divider().overlay(Theme.hairline)
            timeRow("结束时间", CronRun.formatTimestamp(run.finishedAt, full: true))
            Divider().overlay(Theme.hairline)
            timeRow("耗时", run.durationText)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private func timeRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func errorCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("错误信息", systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Spacer()
                Button("复制") {
                    UIPasteboard.general.string = text
                    store.notice = "已复制错误信息"
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.danger.opacity(0.08)))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.danger.opacity(0.32), lineWidth: 1)
        )
    }

    private var outputCard: some View {
        let bodyText = (run.output ?? run.outputPreview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("运行输出")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if loadingDetail {
                    ProgressView().controlSize(.mini)
                }
                Spacer()
                if !bodyText.isEmpty {
                    Button("复制") {
                        UIPasteboard.general.string = bodyText
                        store.notice = "已复制运行输出"
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jobruns.copyOutput")
                }
            }

            if run.outputTruncated == true {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.warning)
                    Text("输出超过 200,000 字符，已由服务器截断")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.warning)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.warning.opacity(0.12)))
            }

            if bodyText.isEmpty {
                Text("本次运行无文本输出")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, 8)
            } else {
                Text(bodyText)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
    }

    private var rerunButton: some View {
        Button {
            guard !rerunning else { return }
            rerunning = true
            Task {
                await store.runJobNow(job)
                rerunning = false
                onRerunTriggered()
            }
        } label: {
            HStack(spacing: 6) {
                if rerunning {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(rerunning ? "正在触发…" : "重新运行")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent))
        }
        .buttonStyle(.plain)
        .disabled(rerunning || store.jobBusy.contains(job.id))
        .accessibilityLabel("重新运行该定时任务")
        .accessibilityIdentifier("jobruns.rerun")
    }

    private func loadDetail() async {
        guard !loadingDetail else { return }
        loadingDetail = true
        defer { loadingDetail = false }
        do {
            let detail = try await store.fetchJobRunDetail(jobID: job.id, runID: run.id)
            run = run.mergingDetail(detail)
            detailError = nil
        } catch is CancellationError {
        } catch {
            detailError = AppStore.friendly(error)
        }
    }
}
