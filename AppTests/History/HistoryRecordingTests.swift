import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("History records runs")
@MainActor
struct HistoryRecordingTests {
	// MARK: - Started

	@Test("A started run is recorded with its ID, group, start time, type and measurement, in progress")
	func startedRunIsRecordedInProgress() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(startedAt: TestClock.start.addingTimeInterval(-60), ids: ["m1"])
		let groupID = UUID()

		app.history.recordStarted(run, groupID: groupID)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.id == run.id)
		#expect(record.groupID == groupID)
		#expect(record.createdAt == run.startedAt)
		#expect(record.type == .ping)
		#expect(record.status == .inProgress)
		#expect(record.measurementIDs == ["m1"])
		#expect(record.targets.first == "example.com")
		#expect(record.results == nil)
	}

	@Test("A started run keeps the requests as sent")
	func startedRunKeepsItsRequests() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"])

		app.history.recordStarted(run, groupID: run.id)

		let sent = try #require(app.history.record(id: run.id)?.sentRun)
		#expect(sent.id == run.id)
		#expect(sent.targets.map(\.request) == run.targets.map(\.request))
		#expect(sent.targets.map(\.id) == ["m1"])
	}

	@Test("Its starter follows a run once it is recorded")
	func starterFollowsStartedRun() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run()

		app.history.recordStarted(run, groupID: run.id)

		#expect(app.history.follower(of: run.id) == .starter)
	}

	@Test("A run by hand has no schedule and is not a schedule run")
	func runByHandIsNotScheduled() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run()

		app.history.recordStarted(run, groupID: run.id)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.schedule == nil)
		#expect(!record.isScheduled)
		#expect(record.probeRenewal == nil)
	}

	@Test("A schedule's run is linked to its schedule and marked as a schedule run")
	func scheduleRunIsLinkedToItsSchedule() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let run = try HistoryFixtures.run()

		app.history.recordStarted(run, groupID: run.id, schedule: schedule)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.schedule?.id == schedule.id)
		#expect(record.isScheduled)
		#expect(schedule.runs.map(\.id) == [run.id])
	}

	@Test("A schedule run keeps why it measured from new probes", arguments: [ScheduleProbeRenewal.anchorExpired, .probesOffline])
	func scheduleRunKeepsItsProbeRenewal(renewal: ScheduleProbeRenewal) throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft, reusesProbes: true)
		let run = try HistoryFixtures.run()

		app.history.recordStarted(run, groupID: run.id, schedule: schedule, probeRenewal: renewal)

		#expect(app.history.record(id: run.id)?.probeRenewal == renewal)
	}

	@Test("Each recorded run is a record of its own")
	func eachRunIsItsOwnRecord() throws {
		let app = TestApp()
		let first = try HistoryFixtures.run(startedAt: TestClock.start.addingTimeInterval(-120), ids: ["m1"])
		let second = try HistoryFixtures.run(startedAt: TestClock.start, ids: ["m2"])

		app.history.recordStarted(first, groupID: first.id)
		app.history.recordStarted(second, groupID: first.id)

		#expect(app.records.map(\.id) == [first.id, second.id])
		#expect(app.records.map(\.groupID) == [first.id, first.id])
	}

	// MARK: - Targets changed

	@Test("Creating the comparison measurement adds its ID to the record")
	func comparisonCreatedAddsItsMeasurement() throws {
		let app = TestApp()
		var run = try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)
		#expect(app.history.record(id: run.id)?.measurementIDs == ["m1"])

		run.targets[1].id = "m2"
		app.history.recordTargetsChanged(run)

		#expect(app.history.record(id: run.id)?.measurementIDs == ["m1", "m2"])
		#expect(app.history.record(id: run.id)?.sentRun?.targets.map(\.id) == ["m1", "m2"])
	}

	@Test("Dropping a comparison target that could not be created leaves the record with the first target only")
	func droppedComparisonLeavesFirstTarget() throws {
		let app = TestApp()
		var run = try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)

		run.targets.removeLast()
		app.history.recordTargetsChanged(run)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.measurementIDs == ["m1"])
		#expect(record.sentRun?.targets.count == 1)
		#expect(record.sentRun?.targets.first?.target == "a.example")
	}

	@Test("A change of targets keeps the run in progress and followed by its starter")
	func targetsChangedKeepsRunInProgress() throws {
		let app = TestApp()
		var run = try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)

		run.targets[1].id = "m2"
		app.history.recordTargetsChanged(run)

		#expect(app.history.record(id: run.id)?.status == .inProgress)
		#expect(app.history.follower(of: run.id) == .starter)
	}

	// MARK: - Ended

	@Test("An ended run saves each target's results exactly as the API sent them")
	func endedRunSavesResultsJSON() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.results?.json == run.resultsJSON)
		#expect(record.run?.targets.first?.snapshot == run.targets[0].snapshot)
	}

	@Test("An ended comparison saves both targets' results in order")
	func endedComparisonSavesBothTargets() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			target: "a.example, b.example",
			ids: ["m1", "m2"],
			results: [[.ping(avg: 10)], [.ping(avg: 40)]]
		)
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		let json = try #require(app.history.record(id: run.id)?.results?.json)
		let elements = try JSONValue.elements(ofArray: json)
		#expect(elements == [run.targets[0].snapshot?.rawJSON, run.targets[1].snapshot?.rawJSON].compactMap { $0 })
		#expect(app.history.record(id: run.id)?.run?.targets.map(\.snapshot) == run.targets.map(\.snapshot))
	}

	@Test("An ended run saves the list's figures from its results")
	func endedRunSavesFigures() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.probeCount == 3)
		#expect(record.fastest == 10)
		#expect(record.median == 20)
		#expect(record.slowest == 30)
		#expect(record.packetLoss == 0)
		#expect(record.failureCount == 0)
	}

	@Test("An ended run counts its failed probes and its mean packet loss")
	func endedRunCountsFailuresAndLoss() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			ids: ["m1"],
			results: [[.ping(avg: 10, total: 4, drop: 0), .ping(avg: 20, total: 4, drop: 2), .failed()]]
		)
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.failureCount == 1)
		#expect(record.packetLoss == 25)
	}

	@Test("A probe that got an HTTP error status counts as a failure, as does one that failed")
	func httpErrorStatusCountsAsFailure() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			type: .http,
			ids: ["m1"],
			results: [[.http(statusCode: 200), .http(statusCode: 500), .failed("connect ECONNREFUSED")]]
		)
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		#expect(app.history.record(id: run.id)?.failureCount == 2)
	}

	@Test("Failures are counted across both targets of a comparison")
	func failuresCountAcrossTargets() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			target: "a.example, b.example",
			ids: ["m1", "m2"],
			results: [[.ping(avg: 10), .failed()], [.failed(), .failed()]]
		)
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		#expect(app.history.record(id: run.id)?.failureCount == 3)
	}

	@Test("A comparison's figures are the first target's")
	func comparisonFiguresAreFirstTargets() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			target: "a.example, b.example",
			ids: ["m1", "m2"],
			results: [HistoryFixtures.threeProbes, [.ping(avg: 100), .ping(avg: 200), .ping(avg: 300)]]
		)
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .finished)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.fastest == 10)
		#expect(record.median == 20)
		#expect(record.slowest == 30)
		#expect(record.probeCount == 3)
	}

	@Test("An ended run takes the status it ended with", arguments: [HistoryStatus.finished, .stopped, .inProgress, .incomplete])
	func endedRunTakesItsStatus(status: HistoryStatus) throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: status)

		#expect(app.history.record(id: run.id)?.status == status)
	}

	@Test("A run stopped before its results came in keeps what it had")
	func stoppedRunKeepsPartialResults() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.ping(avg: 10), .inProgress]])
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: .stopped)

		let record = try #require(app.history.record(id: run.id))
		#expect(record.status == .stopped)
		#expect(record.results?.json == run.resultsJSON)
	}

	@Test("Its starter no longer follows a run once it ended", arguments: [HistoryStatus.finished, .stopped, .inProgress])
	func starterStopsFollowingEndedRun(status: HistoryStatus) throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		app.history.recordStarted(run, groupID: run.id)

		app.history.recordEnded(run, status: status)

		#expect(app.history.follower(of: run.id) == nil)
	}

	@Test("A run is saved to the store, not only kept in memory")
	func endedRunIsSaved() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [HistoryFixtures.threeProbes])
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .finished)

		#expect(!app.context.hasChanges)
	}

	// MARK: - Following

	@Test("Following a run its starter follows already is refused")
	func followingAFollowedRunIsRefused() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run()
		app.history.recordStarted(run, groupID: run.id)

		#expect(!app.history.startFollowing(run.id))
		#expect(app.history.follower(of: run.id) == .starter)
	}

	@Test("Stopping following leaves a run without a follower")
	func stopFollowingClearsTheFollower() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run()
		app.history.recordStarted(run, groupID: run.id)

		app.history.stopFollowing(run.id)

		#expect(app.history.follower(of: run.id) == nil)
		#expect(app.history.record(id: run.id)?.status == .inProgress)
	}

	@Test("A run no one follows can be followed again by its starter")
	func unfollowedRunCanBeFollowedAgain() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run()
		app.history.recordStarted(run, groupID: run.id)
		app.history.stopFollowing(run.id)

		#expect(app.history.startFollowing(run.id))
		#expect(app.history.follower(of: run.id) == .starter)
		#expect(!app.history.startFollowing(run.id))
	}

	@Test("An ended run can be followed again, as after signing in again")
	func endedRunCanBeFollowedAgain() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.inProgress]])
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .inProgress)

		#expect(app.history.startFollowing(run.id))
		#expect(app.history.follower(of: run.id) == .starter)
	}

	@Test("Following is kept for each run on its own")
	func followersArePerRun() throws {
		let app = TestApp()
		let first = try HistoryFixtures.run(ids: ["m1"])
		let second = try HistoryFixtures.run(ids: ["m2"])
		app.history.recordStarted(first, groupID: first.id)
		app.history.recordStarted(second, groupID: second.id)

		app.history.stopFollowing(first.id)

		#expect(app.history.follower(of: first.id) == nil)
		#expect(app.history.follower(of: second.id) == .starter)
	}
}
