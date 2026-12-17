import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("History retention")
@MainActor
struct HistoryRetentionTests {
	private let now = TestClock.start

	// MARK: - Deleting old records

	@Test("Maintenance deletes unpinned runs older than the retention and keeps newer ones")
	func maintainDeletesOldRuns() async throws {
		let app = TestApp()
		let old = try HistoryFixtures.recordFinished(daysAgo: 31, in: app.history, id: "old")
		let recent = try HistoryFixtures.recordFinished(daysAgo: 29, in: app.history, id: "recent")
		let oldID = old.id

		await app.history.maintain(now: now, retention: .month).value

		#expect(app.history.record(id: oldID) == nil)
		#expect(app.history.record(id: recent.id) != nil)
		#expect(app.records.count == 1)
	}

	@Test("Each retention keeps runs as many days as it says", arguments: [
		(HistoryRetention.month, 30),
		(.quarter, 90),
		(.year, 365),
	])
	func retentionKeepsItsDays(retention: HistoryRetention, days: Int) async throws {
		let app = TestApp()
		let beyond = try HistoryFixtures.recordFinished(daysAgo: Double(days) + 1, in: app.history, id: "beyond").id
		let within = try HistoryFixtures.recordFinished(daysAgo: Double(days) - 1, in: app.history, id: "within").id

		await app.history.maintain(now: now, retention: retention).value

		#expect(app.history.record(id: beyond) == nil)
		#expect(app.history.record(id: within) != nil)
	}

	@Test("Keeping the history forever deletes nothing however old")
	func foreverDeletesNothing() async throws {
		let app = TestApp()
		try HistoryFixtures.recordFinished(daysAgo: 2000, in: app.history, id: "ancient")
		try HistoryFixtures.recordFinished(daysAgo: 400, in: app.history, id: "old")

		await app.history.maintain(now: now, retention: .forever).value

		#expect(app.records.count == 2)
	}

	@Test("Pinned runs are kept however old")
	func pinnedRunsAreKept() async throws {
		let app = TestApp()
		let pinned = try HistoryFixtures.recordFinished(daysAgo: 400, in: app.history, pinned: true, id: "pinned")

		await app.history.maintain(now: now, retention: .month).value

		#expect(app.history.record(id: pinned.id) != nil)
	}

	@Test("A run still in progress is kept however old")
	func inProgressRunsAreKept() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(startedAt: now.addingTimeInterval(-40 * 86_400), ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)
		app.history.stopFollowing(run.id)

		await app.history.maintain(now: now, retention: .month).value

		#expect(app.history.record(id: run.id)?.status == .inProgress)
	}

	@Test("Old schedule runs follow the retention like any other run")
	func oldScheduleRunsAreDeleted() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let old = try HistoryFixtures.recordFinished(daysAgo: 31, in: app.history, schedule: schedule, id: "old").id
		let recent = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, schedule: schedule, id: "recent").id

		await app.history.maintain(now: now, retention: .month).value

		#expect(app.history.record(id: old) == nil)
		#expect(app.history.record(id: recent) != nil)
		#expect(app.schedules.count == 1)
	}

	@Test("Deleting old runs deletes every one of them in a large history")
	func manyOldRunsAreAllDeleted() async throws {
		let app = TestApp()

		for index in 0..<300 {
			let run = try HistoryFixtures.run(startedAt: now.addingTimeInterval(-Double(40 + index) * 86_400), ids: ["m\(index)"], results: [[.ping(avg: 10)]])
			try HistoryFixtures.record(run, in: app.history)
		}

		let kept = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "kept").id

		await app.history.maintain(now: now, retention: .month).value

		#expect(app.records.map(\.id) == [kept])
	}

	// MARK: - Trimming schedule runs

	@Test("A schedule run older than 7 days keeps only its figures")
	func oldScheduleRunIsTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 8, in: app.history, schedule: schedule)

		await app.history.maintain(now: now, retention: .forever).value

		#expect(record.isSummaryOnly)
		#expect(record.results == nil)
		#expect(record.status == .finished)
		#expect(record.probeCount == 3)
		#expect(record.fastest == 10)
		#expect(record.median == 20)
		#expect(record.slowest == 30)
		#expect(record.packetLoss == 0)
		#expect(record.failureCount == 0)
		#expect(record.measurementIDs == ["m1"])
		#expect(record.schedule?.id == schedule.id)
	}

	@Test("Seven days is how long schedule runs keep their full results")
	func fullResultsDaysIsSeven() {
		#expect(ScheduleRetention.fullResultsDays == 7)
	}

	@Test("A schedule run younger than 7 days keeps its results")
	func recentScheduleRunIsNotTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 6, in: app.history, schedule: schedule)

		await app.history.maintain(now: now, retention: .forever).value

		#expect(!record.isSummaryOnly)
		#expect(record.results != nil)
	}

	@Test("A pinned schedule run keeps everything after 7 days")
	func pinnedScheduleRunIsNotTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 30, in: app.history, schedule: schedule, pinned: true)

		await app.history.maintain(now: now, retention: .forever).value

		#expect(!record.isSummaryOnly)
		#expect(record.results != nil)
	}

	@Test("A run by hand keeps its results after 7 days")
	func runByHandIsNotTrimmed() async throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 20, in: app.history)

		await app.history.maintain(now: now, retention: .forever).value

		#expect(!record.isSummaryOnly)
		#expect(record.results != nil)
	}

	@Test("A schedule run still in progress keeps what it has after 7 days, to be resumed")
	func inProgressScheduleRunIsNotTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let run = try HistoryFixtures.run(startedAt: now.addingTimeInterval(-10 * 86_400), ids: ["m1"], results: [[.ping(avg: 10), .inProgress]])
		app.history.recordStarted(run, groupID: run.id, schedule: schedule)
		app.history.recordEnded(run, status: .inProgress)

		await app.history.maintain(now: now, retention: .forever).value

		let record = try #require(app.history.record(id: run.id))
		#expect(!record.isSummaryOnly)
		#expect(record.results?.json == run.resultsJSON)
	}

	@Test("Runs kept after their schedule was deleted are trimmed like schedule runs")
	func orphanedScheduleRunIsTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 8, in: app.history, schedule: schedule)
		app.history.delete(schedule, keepingRuns: true)

		await app.history.maintain(now: now, retention: .forever).value

		#expect(record.isScheduled)
		#expect(record.isSummaryOnly)
		#expect(record.results == nil)
	}

	@Test("Trimming every old schedule run in a large history")
	func manyScheduleRunsAreAllTrimmed() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)

		for index in 0..<300 {
			let run = try HistoryFixtures.run(startedAt: now.addingTimeInterval(-Double(8 * 86_400 + index * 300)), ids: ["m\(index)"], results: [[.ping(avg: 10)]])
			try HistoryFixtures.record(run, in: app.history, schedule: schedule)
		}

		await app.history.maintain(now: now, retention: .forever).value

		#expect(app.records.count == 300)
		#expect(app.records.allSatisfy { $0.isSummaryOnly && $0.results == nil })
	}

	@Test("A trimmed run's figures stay readable for the list")
	func trimmedRunKeepsFiguresAfterSecondPass() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 8, in: app.history, schedule: schedule)

		await app.history.maintain(now: now, retention: .forever).value
		await app.history.maintain(now: now.addingTimeInterval(86_400), retention: .forever).value

		#expect(record.isSummaryOnly)
		#expect(record.median == 20)
		#expect(app.records.count == 1)
	}

	// MARK: - Pruning

	@Test("Pruning deletes unpinned runs older than the chosen retention")
	func pruneDeletesOldRuns() async throws {
		let app = TestApp()
		let old = try HistoryFixtures.recordFinished(daysAgo: 100, in: app.history, id: "old").id
		let recent = try HistoryFixtures.recordFinished(daysAgo: 80, in: app.history, id: "recent").id

		await app.history.prune(keeping: .quarter, now: now).value

		#expect(app.history.record(id: old) == nil)
		#expect(app.history.record(id: recent) != nil)
	}

	@Test("Pruning to forever deletes nothing")
	func pruneForeverDeletesNothing() async throws {
		let app = TestApp()
		try HistoryFixtures.recordFinished(daysAgo: 1000, in: app.history, id: "old")
		try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "recent")

		await app.history.prune(keeping: .forever, now: now).value

		#expect(app.records.count == 2)
	}

	@Test("Pruning keeps pinned runs")
	func pruneKeepsPinnedRuns() async throws {
		let app = TestApp()
		let pinned = try HistoryFixtures.recordFinished(daysAgo: 100, in: app.history, pinned: true, id: "pinned").id
		let unpinned = try HistoryFixtures.recordFinished(daysAgo: 100, in: app.history, id: "unpinned").id

		await app.history.prune(keeping: .month, now: now).value

		#expect(app.history.record(id: pinned) != nil)
		#expect(app.history.record(id: unpinned) == nil)
	}

	@Test("Pruning keeps runs still in progress")
	func pruneKeepsInProgressRuns() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(startedAt: now.addingTimeInterval(-100 * 86_400), ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)

		await app.history.prune(keeping: .month, now: now).value

		#expect(app.history.record(id: run.id) != nil)
	}

	@Test("Pruning deletes stopped and incomplete runs past the retention too")
	func pruneDeletesEndedRunsOfEveryStatus() async throws {
		let app = TestApp()
		let start = now.addingTimeInterval(-100 * 86_400)
		let stopped = try HistoryFixtures.record(try HistoryFixtures.run(startedAt: start, ids: ["s"], results: [[.inProgress]]), in: app.history, status: .stopped).id
		let incomplete = try HistoryFixtures.record(try HistoryFixtures.run(startedAt: start, ids: ["i"], results: [[.inProgress]]), in: app.history, status: .incomplete).id

		await app.history.prune(keeping: .month, now: now).value

		#expect(app.history.record(id: stopped) == nil)
		#expect(app.history.record(id: incomplete) == nil)
	}

	@Test("Passes run one after another, so a shorter retention chosen right after a longer one wins")
	func passesRunInOrder() async throws {
		let app = TestApp()
		let old = try HistoryFixtures.recordFinished(daysAgo: 60, in: app.history, id: "old").id

		let first = app.history.prune(keeping: .year, now: now)
		let second = app.history.prune(keeping: .month, now: now)
		await second.value
		await first.value

		#expect(app.history.record(id: old) == nil)
	}

	@Test("Pruning measures age from the time it is given")
	func pruneUsesGivenTime() async throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 10, in: app.history).id

		await app.history.prune(keeping: .month, now: now).value
		#expect(app.history.record(id: record) != nil)

		await app.history.prune(keeping: .month, now: now.addingTimeInterval(25 * 86_400)).value
		#expect(app.history.record(id: record) == nil)
	}

	// MARK: - The setting

	@Test("Each retention setting keeps runs a number of days, or forever")
	func retentionDays() {
		#expect(HistoryRetention.forever.days == nil)
		#expect(HistoryRetention.month.days == 30)
		#expect(HistoryRetention.quarter.days == 90)
		#expect(HistoryRetention.year.days == 365)
		#expect(HistoryRetention.allCases == [.forever, .month, .quarter, .year])
	}

	@Test("The setting is stored under its key as the number of days, 0 for forever")
	func retentionIsStoredAsDays() {
		#expect(HistoryRetention.storageKey == "historyRetentionDays")
		#expect(HistoryRetention(rawValue: 0) == .forever)
		#expect(HistoryRetention(rawValue: 30) == .month)
		#expect(HistoryRetention(rawValue: 90) == .quarter)
		#expect(HistoryRetention(rawValue: 365) == .year)
	}

	@Test("Each retention setting has a title")
	func retentionTitles() {
		#expect(HistoryRetention.allCases.allSatisfy { !$0.title.isEmpty })
		#expect(Set(HistoryRetention.allCases.map(\.title)).count == HistoryRetention.allCases.count)
	}
}
