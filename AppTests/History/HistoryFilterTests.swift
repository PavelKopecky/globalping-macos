import Foundation
import GlobalpingKit
import SwiftData
import Testing
@testable import Globalping

/// The Gregorian calendar in UTC, so days split the same wherever the tests run.
private let utc: Calendar = {
	var calendar = Calendar(identifier: .gregorian)
	calendar.timeZone = TimeZone(identifier: "UTC")!
	calendar.locale = Locale(identifier: "en_GB")

	return calendar
}()

@Suite("History filter")
@MainActor
struct HistoryFilterTests {
	private let now = TestClock.start

	/// Records a finished run started `hours` before now.
	@discardableResult
	private func record(
		_ app: TestApp,
		hoursAgo hours: Double = 1,
		target: String = "example.com",
		type: MeasurementType = .ping,
		location: String = "Europe",
		results: [MeasurementJSON.Result] = [.ping(avg: 10)],
		schedule: Schedule? = nil
	) throws -> MeasurementRecord {
		let resultsForType: [MeasurementJSON.Result] = type == .ping ? results : results.map { _ in type == .http ? .http(statusCode: 200) : .dns([("A", "192.0.2.1", 60)]) }
		let run = try HistoryFixtures.run(
			target: target,
			type: type,
			location: location,
			startedAt: now.addingTimeInterval(-hours * 3600),
			ids: [UUID().uuidString],
			results: [resultsForType]
		)

		return try HistoryFixtures.record(run, in: app.history, schedule: schedule)
	}

	private func matches(_ filter: HistoryFilter, in app: TestApp, limit: Int = 1000) throws -> [UUID] {
		try app.context.fetch(filter.descriptor(limit: limit, now: now, calendar: utc)).map(\.id)
	}

	// MARK: - Whether filters are set

	@Test("A new filter narrows nothing")
	func defaultHasNoFilters() {
		#expect(!HistoryFilter().hasFilters)
	}

	@Test("The search text alone is not a filter")
	func searchIsNotAFilter() {
		var filter = HistoryFilter()
		filter.searchText = "example"

		#expect(!filter.hasFilters)
	}

	@Test("Each filter other than the search narrows the list")
	func eachFilterCounts() {
		var type = HistoryFilter()
		type.type = .dns
		var byHand = HistoryFilter()
		byHand.source = .byHand
		var scheduled = HistoryFilter()
		scheduled.source = .scheduled
		var period = HistoryFilter()
		period.period = .week
		var pinned = HistoryFilter()
		pinned.pinnedOnly = true
		var failures = HistoryFilter()
		failures.failuresOnly = true

		for filter in [type, byHand, scheduled, period, pinned, failures] {
			#expect(filter.hasFilters)
		}
	}

	// MARK: - Order and paging

	@Test("Without filters every record matches, newest first")
	func allRecordsNewestFirst() throws {
		let app = TestApp()
		let old = try record(app, hoursAgo: 48).id
		let newest = try record(app, hoursAgo: 1).id
		let middle = try record(app, hoursAgo: 5).id

		#expect(try matches(HistoryFilter(), in: app) == [newest, middle, old])
	}

	@Test("The list loads only the first records up to its limit")
	func limitTakesTheNewest() throws {
		let app = TestApp()
		let ids = try (0..<5).map { try record(app, hoursAgo: Double($0 + 1)).id }

		#expect(try matches(HistoryFilter(), in: app, limit: 2) == Array(ids.prefix(2)))
	}

	// MARK: - Search

	@Test("The search finds records by their target whatever its case")
	func searchByTarget() throws {
		let app = TestApp()
		let wanted = try record(app, target: "globalping.io").id
		try record(app, target: "example.com")
		var filter = HistoryFilter()
		filter.searchText = "GlobalPing"

		#expect(try matches(filter, in: app) == [wanted])
	}

	@Test("Every word of the search must be found")
	func searchNeedsEveryWord() throws {
		let app = TestApp()
		let wanted = try record(app, target: "globalping.io", location: "Asia").id
		try record(app, target: "globalping.io", location: "Europe")
		try record(app, target: "example.com", location: "Asia")
		var filter = HistoryFilter()
		filter.searchText = "globalping asia"

		#expect(try matches(filter, in: app) == [wanted])
	}

	@Test("The search finds records by their location")
	func searchByLocation() throws {
		let app = TestApp()
		let wanted = try record(app, location: "Japan").id
		try record(app, location: "Germany")
		var filter = HistoryFilter()
		filter.searchText = "japan"

		#expect(try matches(filter, in: app) == [wanted])
	}

	@Test("The search finds records by their tags")
	func searchByTag() throws {
		let app = TestApp()
		let tagged = try record(app)
		try record(app, hoursAgo: 2)
		let tag = try #require(app.history.createTag(named: "Customer-Acme", color: .teal))
		app.history.toggle(tag, on: tagged)
		var filter = HistoryFilter()
		filter.searchText = "acme"

		#expect(try matches(filter, in: app) == [tagged.id])
	}

	@Test("The search finds records by their notes")
	func searchByNotes() throws {
		let app = TestApp()
		let noted = try record(app)
		try record(app, hoursAgo: 2)
		noted.notes = "Investigating the outage"
		noted.updateSearchText()
		app.history.save()
		var filter = HistoryFilter()
		filter.searchText = "OUTAGE"

		#expect(try matches(filter, in: app) == [noted.id])
	}

	@Test("A search that matches nothing finds nothing")
	func searchWithoutMatches() throws {
		let app = TestApp()
		try record(app)
		var filter = HistoryFilter()
		filter.searchText = "nowhere-to-be-found"

		#expect(try matches(filter, in: app).isEmpty)
	}

	@Test("Spaces around the search words don't matter")
	func searchIgnoresExtraSpaces() throws {
		let app = TestApp()
		let wanted = try record(app, target: "globalping.io").id
		var filter = HistoryFilter()
		filter.searchText = "  globalping   "

		#expect(try matches(filter, in: app) == [wanted])
	}

	// MARK: - Filters

	@Test("The type filter keeps runs of that type")
	func typeFilter() throws {
		let app = TestApp()
		try record(app, type: .ping)
		let dns = try record(app, hoursAgo: 2, type: .dns).id
		var filter = HistoryFilter()
		filter.type = .dns

		#expect(try matches(filter, in: app) == [dns])
	}

	@Test("By hand leaves schedule runs out, scheduled keeps only them")
	func sourceFilter() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let byHand = try record(app).id
		let scheduled = try record(app, hoursAgo: 2, schedule: schedule).id
		var filter = HistoryFilter()

		filter.source = .byHand
		#expect(try matches(filter, in: app) == [byHand])

		filter.source = .scheduled
		#expect(try matches(filter, in: app) == [scheduled])

		filter.source = .all
		#expect(try matches(filter, in: app) == [byHand, scheduled])
	}

	@Test("Runs kept after their schedule was deleted still count as scheduled")
	func orphanedScheduleRunsAreScheduled() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let orphan = try record(app, schedule: schedule).id
		app.history.delete(schedule, keepingRuns: true)
		var filter = HistoryFilter()

		filter.source = .scheduled
		#expect(try matches(filter, in: app) == [orphan])

		filter.source = .byHand
		#expect(try matches(filter, in: app).isEmpty)
	}

	@Test("Pinned only keeps pinned runs")
	func pinnedOnlyFilter() throws {
		let app = TestApp()
		let pinned = try record(app)
		try record(app, hoursAgo: 2)
		pinned.isPinned = true
		app.history.save()
		var filter = HistoryFilter()
		filter.pinnedOnly = true

		#expect(try matches(filter, in: app) == [pinned.id])
	}

	@Test("Failures only keeps runs in which probes failed")
	func failuresOnlyFilter() throws {
		let app = TestApp()
		let failed = try record(app, results: [.ping(avg: 10), .failed()]).id
		try record(app, hoursAgo: 2, results: [.ping(avg: 10), .ping(avg: 12)])
		var filter = HistoryFilter()
		filter.failuresOnly = true

		#expect(try matches(filter, in: app) == [failed])
	}

	@Test("Filters and the search narrow the list together")
	func filtersCombine() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let wanted = try record(app, target: "globalping.io", type: .dns, schedule: schedule)
		try record(app, hoursAgo: 2, target: "globalping.io", type: .dns)
		try record(app, hoursAgo: 3, target: "example.com", type: .dns, schedule: schedule)
		try record(app, hoursAgo: 4, target: "globalping.io", type: .ping, schedule: schedule)
		let unpinned = try record(app, hoursAgo: 5, target: "globalping.io", type: .dns, schedule: schedule)
		wanted.isPinned = true
		app.history.save()
		var filter = HistoryFilter()
		filter.searchText = "globalping"
		filter.type = .dns
		filter.source = .scheduled
		filter.pinnedOnly = true

		#expect(try matches(filter, in: app) == [wanted.id])
		#expect(unpinned.isScheduled)
	}

	// MARK: - Periods

	@Test("Any time reaches back without a limit")
	func anyTimeHasNoStart() {
		#expect(HistoryFilter.Period.anyTime.start(now: now, calendar: utc) == nil)
	}

	@Test("Today starts at the start of the day")
	func todayStartsAtMidnight() {
		#expect(HistoryFilter.Period.today.start(now: now, calendar: utc) == utc.startOfDay(for: now))
	}

	@Test("Longer periods reach further back, and none starts after now")
	func periodsReachFurtherBack() throws {
		let today = try #require(HistoryFilter.Period.today.start(now: now, calendar: utc))
		let week = try #require(HistoryFilter.Period.week.start(now: now, calendar: utc))
		let month = try #require(HistoryFilter.Period.month.start(now: now, calendar: utc))
		let quarter = try #require(HistoryFilter.Period.quarter.start(now: now, calendar: utc))

		#expect(today <= now)
		#expect(week < today)
		#expect(month < week)
		#expect(quarter < month)
		#expect(now.timeIntervalSince(week) <= 8 * 86_400)
		#expect(now.timeIntervalSince(month) <= 32 * 86_400)
		#expect(now.timeIntervalSince(quarter) <= 93 * 86_400)
	}

	@Test("A period keeps the runs created since its start", arguments: [
		HistoryFilter.Period.today, .week, .month, .quarter,
	])
	func periodFilter(period: HistoryFilter.Period) throws {
		let app = TestApp()
		let hours: [Double] = [1, 13, 30, 24 * 6, 24 * 20, 24 * 60, 24 * 200]
		let records = try hours.map { try record(app, hoursAgo: $0) }
		let start = try #require(period.start(now: now, calendar: utc))
		var filter = HistoryFilter()
		filter.period = period

		let expected = records.filter { $0.createdAt >= start }.map(\.id)

		#expect(try matches(filter, in: app) == expected)
		#expect(!expected.isEmpty)
		#expect(expected.count < records.count)
	}

	@Test("Each period has a title")
	func periodTitles() {
		#expect(HistoryFilter.Period.allCases.allSatisfy { !$0.title.isEmpty })
		#expect(HistoryFilter.Source.allCases.allSatisfy { !$0.title.isEmpty })
	}
}

@Suite("History days")
@MainActor
struct HistoryDayTests {
	private let now = TestClock.start

	@Test("Records are grouped by the day they were created on, in the order given")
	func groupsByDay() throws {
		let app = TestApp()
		let today = utc.startOfDay(for: now)
		let times: [TimeInterval] = [
			13 * 3600,
			9 * 3600,
			-4 * 3600,
			-3 * 86_400 + 3600,
			-3 * 86_400 + 600,
		]
		let records = try times.enumerated().map { index, offset in
			try HistoryFixtures.record(
				try HistoryFixtures.run(startedAt: today.addingTimeInterval(offset), ids: ["m\(index)"], results: [[.ping(avg: 10)]]),
				in: app.history
			)
		}

		let days = HistoryDay.group(records, calendar: utc)

		let grouped: [[UUID]] = days.map { $0.records.map(\.id) }
		let expected: [[UUID]] = [
			[records[0].id, records[1].id],
			[records[2].id],
			[records[3].id, records[4].id],
		]
		#expect(grouped == expected)
		try #require(days.count == 3)

		let yesterday = today.addingTimeInterval(-86_400)
		let threeDaysAgo = today.addingTimeInterval(-3 * 86_400)
		let sameDays = [
			utc.isDate(days[0].day, inSameDayAs: today),
			utc.isDate(days[1].day, inSameDayAs: yesterday),
			utc.isDate(days[2].day, inSameDayAs: threeDaysAgo),
		]
		#expect(sameDays == [true, true, true])
		#expect(Set(days.map(\.id)).count == 3)
	}

	@Test("No records make no days")
	func groupsNothing() {
		#expect(HistoryDay.group([], calendar: utc).isEmpty)
	}

	@Test("Today's records are titled Today")
	func todayTitle() {
		let day = HistoryDay(day: utc.startOfDay(for: now), records: [])

		#expect(day.title(now: now, calendar: utc) == "Today")
	}

	@Test("Yesterday's records are titled Yesterday")
	func yesterdayTitle() {
		let day = HistoryDay(day: utc.startOfDay(for: now.addingTimeInterval(-86_400)), records: [])

		#expect(day.title(now: now, calendar: utc) == "Yesterday")
	}

	@Test("Older days this year are titled with the weekday, day and month, without the year")
	func olderDayTitle() throws {
		let later = try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))
		let day = HistoryDay(day: try #require(utc.date(from: DateComponents(year: 2026, month: 12, day: 2))), records: [])

		let title = day.title(now: later, calendar: utc)

		#expect(title.contains("Wednesday"))
		#expect(title.contains("December"))
		#expect(title.contains("2"))
		#expect(!title.contains("2026"))
		#expect(title != "Today" && title != "Yesterday")
	}

	@Test("Days of another year are titled with the year")
	func otherYearTitle() throws {
		let day = HistoryDay(day: try #require(utc.date(from: DateComponents(year: 2025, month: 12, day: 2))), records: [])

		let title = day.title(now: now, calendar: utc)

		#expect(title.contains("2025"))
		#expect(title.contains("Tuesday"))
		#expect(title.contains("December"))
	}
}
