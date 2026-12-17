import Foundation
import GlobalpingKit
import SwiftData
import Testing
@testable import Globalping

/// An undo manager that groups only what a test groups, as no event loop closes its groups.
@MainActor
private func makeUndoManager() -> UndoManager {
	let manager = UndoManager()
	manager.groupsByEvent = false

	return manager
}

/// Runs `body` as one undoable action.
@MainActor
private func undoable(_ manager: UndoManager, _ body: () -> Void) {
	manager.beginUndoGrouping()
	body()
	manager.endUndoGrouping()
}

@Suite("Deleting history records")
@MainActor
struct HistoryDeletionTests {
	@Test("Deleting records removes them from the history")
	func deleteRemovesRecords() throws {
		let app = TestApp()
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "m1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "m2")
		let kept = try HistoryFixtures.recordFinished(daysAgo: 2, in: app.history, id: "m3")

		app.history.delete([first, second], undoManager: nil)

		#expect(app.records.map(\.id) == [kept.id])
	}

	@Test("Undoing a deletion brings the records back")
	func undoRestoresRecords() throws {
		let app = TestApp()
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "m1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "m2")
		let ids = Set([first.id, second.id])
		let undo = makeUndoManager()

		undoable(undo) { app.history.delete([first, second], undoManager: undo) }
		#expect(app.records.isEmpty)
		#expect(undo.canUndo)

		undo.undo()

		#expect(Set(app.records.map(\.id)) == ids)
	}

	@Test("An undone deletion restores every field of the record, its results included")
	func undoRestoresEveryField() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			startedAt: TestClock.start.addingTimeInterval(-3600),
			ids: ["m1"],
			results: [[.ping(avg: 10), .ping(avg: 20, total: 4, drop: 1), .failed()]]
		)
		let groupID = UUID()
		let record = try HistoryFixtures.record(run, in: app.history, groupID: groupID)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		app.history.toggle(tag, on: record)
		record.notes = "Outage in Berlin"
		record.updateSearchText()
		record.isPinned = true
		app.history.save()

		let expected = (
			groupID: record.groupID,
			createdAt: record.createdAt,
			type: record.type,
			status: record.status,
			requestsJSON: record.requestsJSON,
			measurementIDs: record.measurementIDs,
			targets: record.targets,
			locationText: record.locationText,
			probeCount: record.probeCount,
			fastest: record.fastest,
			median: record.median,
			slowest: record.slowest,
			packetLoss: record.packetLoss,
			failureCount: record.failureCount,
			searchText: record.searchText,
			results: record.results?.json
		)
		let undo = makeUndoManager()

		undoable(undo) { app.history.delete([record], undoManager: undo) }
		undo.undo()

		let restored = try #require(app.history.record(id: run.id))
		#expect(restored.groupID == expected.groupID)
		#expect(restored.createdAt == expected.createdAt)
		#expect(restored.type == expected.type)
		#expect(restored.status == expected.status)
		#expect(restored.requestsJSON == expected.requestsJSON)
		#expect(restored.measurementIDs == expected.measurementIDs)
		#expect(restored.targets == expected.targets)
		#expect(restored.locationText == expected.locationText)
		#expect(restored.probeCount == expected.probeCount)
		#expect(restored.fastest == expected.fastest)
		#expect(restored.median == expected.median)
		#expect(restored.slowest == expected.slowest)
		#expect(restored.packetLoss == expected.packetLoss)
		#expect(restored.failureCount == expected.failureCount)
		#expect(restored.results?.json == expected.results)
		#expect(restored.isPinned)
		#expect(restored.notes == "Outage in Berlin")
		#expect(restored.tags == ["Prod"])
		#expect(restored.searchText == expected.searchText)
		#expect(restored.run?.targets.first?.snapshot == run.targets[0].snapshot)
	}

	@Test("An undone deletion of a schedule run restores its schedule, probe renewal and trimming")
	func undoRestoresScheduleRunFields() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft, reusesProbes: true)
		let run = try HistoryFixtures.run(startedAt: TestClock.start.addingTimeInterval(-8 * 86_400), ids: ["m1"], results: [HistoryFixtures.threeProbes])
		try HistoryFixtures.record(run, in: app.history, schedule: schedule, probeRenewal: .anchorExpired)
		await app.history.maintain(now: TestClock.start, retention: .forever).value
		let record = try #require(app.history.record(id: run.id))
		#expect(record.isSummaryOnly)
		let undo = makeUndoManager()

		undoable(undo) { app.history.delete([record], undoManager: undo) }
		#expect(schedule.runs.isEmpty)
		undo.undo()

		let restored = try #require(app.history.record(id: run.id))
		#expect(restored.schedule?.id == schedule.id)
		#expect(restored.isScheduled)
		#expect(restored.probeRenewal == .anchorExpired)
		#expect(restored.isSummaryOnly)
		#expect(restored.results == nil)
		#expect(restored.median == 20)
		#expect(schedule.runs.map(\.id) == [run.id])
	}

	@Test("Undoing a deletion of a run in progress restores it in progress")
	func undoRestoresStatus() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.ping(avg: 10), .inProgress]])
		let record = try HistoryFixtures.record(run, in: app.history, status: .stopped)
		let undo = makeUndoManager()

		undoable(undo) { app.history.delete([record], undoManager: undo) }
		undo.undo()

		#expect(app.history.record(id: run.id)?.status == .stopped)
		#expect(app.history.record(id: run.id)?.results?.json == run.resultsJSON)
	}

	@Test("Undoing a deletion saves the restored records")
	func undoSaves() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let undo = makeUndoManager()

		undoable(undo) { app.history.delete([record], undoManager: undo) }
		#expect(!app.context.hasChanges)
		undo.undo()

		#expect(!app.context.hasChanges)
		#expect(app.records.count == 1)
	}

	@Test("Deleting without an undo manager registers nothing to undo")
	func deleteWithoutUndoManager() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)

		app.history.delete([record], undoManager: nil)

		#expect(app.records.isEmpty)
	}

	@Test("Deleting a record deletes its results with it")
	func deleteRemovesResults() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)

		app.history.delete([record], undoManager: nil)

		#expect(((try? app.context.fetchCount(FetchDescriptor<RecordResults>())) ?? -1) == 0)
	}
}

@Suite("Deleting schedules")
@MainActor
struct HistoryScheduleDeletionTests {
	@Test("Deleting a schedule without keeping its runs deletes them, and only them")
	func deleteScheduleWithRuns() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let other = app.addSchedule(HistoryFixtures.scheduleDraft, name: "Other")
		try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, schedule: schedule, id: "s1")
		try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, schedule: schedule, id: "s2")
		let otherRun = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, schedule: other, id: "o1").id
		let byHand = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "h1").id

		app.history.delete(schedule, keepingRuns: false)

		#expect(app.schedules.map(\.id) == [other.id])
		#expect(Set(app.records.map(\.id)) == [otherRun, byHand])
	}

	@Test("Deleting a schedule but keeping its runs leaves them as schedule runs without a schedule")
	func deleteScheduleKeepingRuns() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, schedule: schedule, id: "s1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, schedule: schedule, id: "s2")

		app.history.delete(schedule, keepingRuns: true)

		#expect(app.schedules.isEmpty)
		#expect(Set(app.records.map(\.id)) == [first.id, second.id])
		#expect(app.records.allSatisfy { $0.schedule == nil && $0.isScheduled })
		#expect(app.records.allSatisfy { $0.results != nil && $0.median == 20 })
	}

	@Test("Deleting a schedule is saved")
	func deleteScheduleIsSaved() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, schedule: schedule)

		app.history.delete(schedule, keepingRuns: false)

		#expect(!app.context.hasChanges)
	}

	@Test("Deleting a schedule that never ran leaves the other runs alone", arguments: [true, false])
	func deleteScheduleWithoutRuns(keepingRuns: Bool) throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let byHand = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history).id

		app.history.delete(schedule, keepingRuns: keepingRuns)

		#expect(app.schedules.isEmpty)
		#expect(app.records.map(\.id) == [byHand])
	}
}

@Suite("The history's store")
@MainActor
struct HistoryStoreTests {
	/// A directory of the test's own, removed afterwards.
	private func temporaryDirectory() throws -> URL {
		let url = FileManager.default.temporaryDirectory.appending(path: "HistoryStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

		return url
	}

	@Test("A history in memory could open its store")
	func inMemoryOpensItsStore() {
		let app = TestApp()

		#expect(!app.history.couldNotOpenStore)
	}

	@Test("A store that is not a valid store is left byte for byte as it was, and the history runs in memory")
	func unreadableStoreFallsBackToMemory() throws {
		let app = TestApp()
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let storeURL = directory.appending(path: "History.store")
		let garbage = Data("This is not a SQLite database, but the history must not touch it.\n".utf8) + Data((0..<4096).map { UInt8($0 % 251) })
		try garbage.write(to: storeURL)

		let history = MeasurementHistory.live(client: app.service.client, storeURL: storeURL)

		#expect(history.couldNotOpenStore)
		#expect(try Data(contentsOf: storeURL) == garbage)
	}

	@Test("A history that could not open its store still records runs, in memory")
	func fallbackHistoryRecordsRuns() throws {
		let app = TestApp()
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let storeURL = directory.appending(path: "History.store")
		let garbage = Data(repeating: 0x42, count: 8192)
		try garbage.write(to: storeURL)
		let history = MeasurementHistory.live(client: app.service.client, storeURL: storeURL)
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])

		history.recordStarted(run, groupID: run.id)
		history.recordEnded(run, status: .finished)

		#expect(history.record(id: run.id)?.status == .finished)
		#expect(try Data(contentsOf: storeURL) == garbage)
	}

	@Test("A new store at a given place opens")
	func newStoreOpens() throws {
		let app = TestApp()
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let storeURL = directory.appending(path: "History.store")

		let history = MeasurementHistory.live(client: app.service.client, storeURL: storeURL)

		#expect(!history.couldNotOpenStore)
	}

	@Test("Runs recorded in a store are there when it is opened again")
	func storeKeepsRunsAcrossLaunches() throws {
		let app = TestApp()
		let directory = try temporaryDirectory()
		defer { try? FileManager.default.removeItem(at: directory) }
		let storeURL = directory.appending(path: "History.store")
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])

		do {
			let history = MeasurementHistory.live(client: app.service.client, storeURL: storeURL)
			history.recordStarted(run, groupID: run.id)
			history.recordEnded(run, status: .finished)
		}

		let reopened = MeasurementHistory.live(client: app.service.client, storeURL: storeURL)

		#expect(!reopened.couldNotOpenStore)
		#expect(reopened.record(id: run.id)?.status == .finished)
		#expect(reopened.record(id: run.id)?.results?.json == run.resultsJSON)
	}
}

@Suite("Running a record again")
@MainActor
struct HistoryRecordRerunTests {
	@Test("A run whose first measurement exists can run again on the same probes")
	func canRerunOnSameProbesWithMeasurement() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)

		#expect(record.canRerunOnSameProbes)
	}

	@Test("A run without a measurement can't run again on the same probes")
	func cannotRerunOnSameProbesWithoutMeasurement() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: [nil])
		app.history.recordStarted(run, groupID: run.id)

		let record = try #require(app.history.record(id: run.id))
		#expect(!record.canRerunOnSameProbes)
		#expect(record.rerunRequests(onSameProbes: true) == nil)
	}

	@Test("Running again on the same probes sends the run's requests on its first measurement's probes")
	func rerunOnSameProbesMirrorsTheRun() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		let record = try HistoryFixtures.record(run, in: app.history)

		let requests = try #require(record.rerunRequests(onSameProbes: true))

		#expect(requests == run.rerunRequests(onSameProbes: true))
		#expect(requests.first?.locations == .previousMeasurement(id: "m1"))
		#expect(requests.first?.target == "example.com")
	}

	@Test("A comparison runs again with both targets on the first measurement's probes")
	func comparisonRerunOnSameProbes() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1", "m2"], results: [[.ping(avg: 10)], [.ping(avg: 20)]])
		let record = try HistoryFixtures.record(run, in: app.history)

		let requests = try #require(record.rerunRequests(onSameProbes: true))

		#expect(requests == run.rerunRequests(onSameProbes: true))
		#expect(requests.map(\.target) == ["a.example", "b.example"])
	}

	@Test("A run from locations can run again from them")
	func canRerunFromLocationsOfRequests() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(location: "Europe", limit: 3, ids: ["m1"], results: [HistoryFixtures.threeProbes])
		let record = try HistoryFixtures.record(run, in: app.history)

		#expect(record.canRerunFromSameLocations)
		let requests = try #require(record.rerunRequests(onSameProbes: false))
		#expect(requests == run.rerunRequests(onSameProbes: false))
		#expect(requests.first?.locations == run.targets[0].request.locations)
		#expect(requests.first?.limit == 3)
	}

	@Test("A run from locations can run again from them even before its results came in")
	func canRerunFromLocationsWithoutResults() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(location: "Asia", ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.canRerunFromSameLocations)
		#expect(record.rerunRequests(onSameProbes: false)?.first?.locations == run.targets[0].request.locations)
	}

	@Test("A schedule run trimmed to its figures can still run again from its locations")
	func trimmedRunFromLocationsCanRerun() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let record = try HistoryFixtures.recordFinished(daysAgo: 8, in: app.history, schedule: schedule)
		await app.history.maintain(now: TestClock.start, retention: .forever).value
		#expect(record.isSummaryOnly)

		let locations = try HistoryFixtures.requests().first?.locations
		#expect(record.canRerunFromSameLocations)
		#expect(record.rerunRequests(onSameProbes: false)?.first?.locations == locations)
	}

	/// A run on the probes of the earlier measurement `old`, which the API reported were in Europe.
	private func runOnEarlierProbes(withResults: Bool) throws -> MeasurementRun {
		let requests = try HistoryFixtures.requests().map { $0.onProbes(of: "old") }
		var run = MeasurementRun(startedAt: TestClock.start.addingTimeInterval(-8 * 86_400), requests: requests)
		run.targets[0].id = "m1"

		if withResults {
			run.targets[0].snapshot = try HistoryFixtures.snapshot(
				id: "m1",
				results: HistoryFixtures.threeProbes,
				locations: #"[{"magic":"Europe","limit":null}]"#,
				limit: 3
			)
		}

		return run
	}

	@Test("A run on earlier probes knows its locations once its results are saved")
	func runOnEarlierProbesWithResultsCanRerun() throws {
		let app = TestApp()
		let run = try runOnEarlierProbes(withResults: true)
		let record = try HistoryFixtures.record(run, in: app.history)

		#expect(record.canRerunFromSameLocations)
		let requests = try #require(record.rerunRequests(onSameProbes: false))
		#expect(requests == run.rerunRequests(onSameProbes: false))
		#expect(requests.first?.locations != .previousMeasurement(id: "old"))
	}

	@Test("A run on earlier probes without results doesn't know its locations")
	func runOnEarlierProbesWithoutResultsCannotRerun() throws {
		let app = TestApp()
		let run = try runOnEarlierProbes(withResults: false)
		try HistoryFixtures.record(run, in: app.history, status: .stopped)

		let record = try #require(app.history.record(id: run.id))
		#expect(!record.canRerunFromSameLocations)
		#expect(record.rerunRequests(onSameProbes: false) == nil)
		#expect(record.canRerunOnSameProbes)
	}

	@Test("A schedule run on earlier probes trimmed to its figures no longer knows its locations")
	func trimmedRunOnEarlierProbesCannotRerunFromLocations() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft, reusesProbes: true)
		let run = try runOnEarlierProbes(withResults: true)
		let record = try HistoryFixtures.record(run, in: app.history, schedule: schedule)
		#expect(record.canRerunFromSameLocations)

		await app.history.maintain(now: TestClock.start, retention: .forever).value

		#expect(record.isSummaryOnly)
		#expect(!record.canRerunFromSameLocations)
		#expect(record.canRerunOnSameProbes)
		#expect(record.rerunRequests(onSameProbes: true)?.first?.locations == .previousMeasurement(id: "m1"))
	}
}
