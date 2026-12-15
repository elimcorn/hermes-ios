import XCTest
@testable import HermesPanel

/// 定时任务（`/api/jobs`）：解码、状态映射与时间显示。
final class RoutinesTests: XCTestCase {
    private struct JobsPage: Decodable { var jobs: [CronJob] }

    private func decode(_ json: String) throws -> [CronJob] {
        try JSONDecoder().decode(JobsPage.self, from: json.data(using: .utf8)!).jobs
    }

    func testJobsListDecodesGatewayShape() throws {
        let json = """
        {"jobs":[
          {"id":"a1","name":"早间简报","prompt":"总结科技新闻","schedule":{"kind":"cron","expr":"0 8 * * *","display":"0 8 * * *"},
           "schedule_display":"0 8 * * *","repeat":{"times":null,"completed":3},"enabled":true,"state":"scheduled",
           "next_run_at":"2026-12-15T00:00:00+00:00","last_run_at":"2026-12-14T00:00:00+00:00",
           "last_status":"ok","last_error":null,"deliver":"telegram","skills":[]},
          {"id":"b2","name":"被暂停的","prompt":"p","schedule":{"kind":"interval","minutes":30,"display":"every 30m"},
           "enabled":false,"state":"paused","next_run_at":null,"paused_reason":"等待确认","deliver":"local"},
          {"id":"c3","name":"","prompt":"","schedule":"every 1h","enabled":true,"state":"running",
           "last_status":"error","last_error":"boom","deliver":"origin"}
        ]}
        """
        let jobs = try decode(json)
        XCTAssertEqual(jobs.count, 3)

        XCTAssertEqual(jobs[0].id, "a1")
        XCTAssertEqual(jobs[0].schedule, "0 8 * * *")
        XCTAssertEqual(jobs[0].scheduleText, "0 8 * * *")
        XCTAssertFalse(jobs[0].isPaused)
        XCTAssertEqual(jobs[0].lastStatusTitle, "上次成功")
        XCTAssertFalse(jobs[0].isLastFailure)
        XCTAssertEqual(jobs[0].deliverText, "Telegram")
        XCTAssertNotNil(jobs[0].nextRunDate)

        XCTAssertTrue(jobs[1].isPaused)
        XCTAssertEqual(jobs[1].schedule, "every 30m")
        XCTAssertEqual(jobs[1].statusTitle, "已暂停")
        XCTAssertEqual(jobs[1].deliverText, "仅保存")
        XCTAssertEqual(jobs[1].pausedReason, "等待确认")
        XCTAssertNil(jobs[1].nextRunDate)

        XCTAssertEqual(jobs[2].title, "未命名任务")
        XCTAssertTrue(jobs[2].isRunning)
        XCTAssertEqual(jobs[2].lastStatusTitle, "上次失败")
        XCTAssertTrue(jobs[2].isLastFailure)
        XCTAssertEqual(jobs[2].deliverText, "原会话")
        XCTAssertEqual(jobs[2].lastError, "boom")
    }

    func testSubtitleShowsScheduleAndNextRunOrPaused() throws {
        let json = """
        {"jobs":[
          {"id":"a","name":"n","prompt":"p","schedule":{"kind":"cron","expr":"0 8 * * *"},
           "enabled":true,"state":"scheduled","next_run_at":"2026-12-15T00:00:00Z"},
          {"id":"b","name":"n","prompt":"p","schedule":{"kind":"cron","expr":"0 8 * * *"},
           "enabled":false,"state":"paused"},
          {"id":"c","name":"n","prompt":"p","schedule":{"kind":"cron","expr":"0 8 * * *"},
           "enabled":true,"state":"running"}
        ]}
        """
        let jobs = try decode(json)
        XCTAssertTrue(jobs[0].subtitle.hasPrefix("0 8 * * * · 下次 "))
        XCTAssertEqual(jobs[1].subtitle, "0 8 * * *")
        XCTAssertTrue(jobs[2].subtitle.contains("正在运行"))
    }

    func testDateParserAcceptsOffsetsAndFractions() {
        XCTAssertNotNil(CronJobDate.parse("2026-12-15T00:00:00Z"))
        XCTAssertNotNil(CronJobDate.parse("2026-12-15T00:00:00.123456+00:00"))
        XCTAssertNotNil(CronJobDate.parse("2026-12-15T08:00:00+08:00"))
        XCTAssertNotNil(CronJobDate.parse("2026-12-15T00:00:00"))
        XCTAssertNil(CronJobDate.parse(nil))
        XCTAssertNil(CronJobDate.parse(""))
        XCTAssertNil(CronJobDate.parse("not a date"))

        let date = CronJobDate.parse("2026-12-15T00:00:00Z")
        XCTAssertEqual(date.map(BeijingTime.full), "2026-12-15 08:00")
    }

    func testDraftDefaultsForNewJob() {
        let draft = JobDraft(job: nil)
        XCTAssertNil(draft.jobID)
        XCTAssertEqual(draft.schedule, "0 9 * * *")
        XCTAssertEqual(draft.deliver, "telegram")
        XCTAssertTrue(draft.name.isEmpty)
    }

    func testDraftFromExistingJobKeepsFields() {
        let job = CronJob(id: "x", name: "日报", prompt: "写日报", schedule: "0 9 * * *", deliver: "local")
        let draft = JobDraft(job: job)
        XCTAssertEqual(draft.id, "x")
        XCTAssertEqual(draft.jobID, "x")
        XCTAssertEqual(draft.name, "日报")
        XCTAssertEqual(draft.prompt, "写日报")
        XCTAssertEqual(draft.deliver, "local")
    }

    func testRepeatAndSkillsDisplay() throws {
        let json = """
        {"jobs":[
          {"id":"r1","name":"a","prompt":"p","schedule":"0 9 * * *","repeat":{"times":5,"completed":2},"skills":["arxiv","weather"]},
          {"id":"r2","name":"b","prompt":"p","schedule":"0 9 * * *","repeat":{"times":null,"completed":0}},
          {"id":"r3","name":"c","prompt":"p","schedule":"0 9 * * *"}
        ]}
        """
        let jobs = try decode(json)
        XCTAssertEqual(jobs[0].repeatText, "已执行 2/5 次")
        XCTAssertEqual(jobs[0].skillsText, "arxiv、weather")
        XCTAssertNil(jobs[1].repeatText)
        XCTAssertNil(jobs[1].skillsText)
        XCTAssertNil(jobs[2].repeatText)
    }

    func testSortedForListPutsActiveFirstByNextRun() {
        let paused = CronJob(id: "paused", name: "暂停", prompt: "", schedule: "* * * * *", enabled: false, state: "paused")
        let late = CronJob(id: "late", name: "晚", prompt: "", schedule: "* * * * *", nextRunAt: "2026-12-16T00:00:00Z")
        let soon = CronJob(id: "soon", name: "早", prompt: "", schedule: "* * * * *", nextRunAt: "2026-12-15T00:00:00Z")
        let unscheduled = CronJob(id: "none", name: "未排程", prompt: "", schedule: "* * * * *")
        let order = CronJob.sortedForList([paused, late, unscheduled, soon]).map(\.id)
        XCTAssertEqual(order, ["soon", "late", "none", "paused"])
    }

    func testJobFilterTitles() {
        XCTAssertEqual(JobFilter.all.title, "全部")
        XCTAssertEqual(JobFilter.active.title, "启用")
        XCTAssertEqual(JobFilter.paused.title, "已暂停")
    }
}
