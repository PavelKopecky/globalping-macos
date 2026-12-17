import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// A measurement body as the API sends it once every probe of `HistoryFixtures.threeProbes` finished.
private func finishedBody(_ id: String, target: String = "example.com") -> FakeAPI.Reply {
	.measurement(MeasurementJSON.measurement(id: id, target: target, results: HistoryFixtures.threeProbes))
}

/// A measurement body still in progress.
private func inProgressBody(_ id: String) -> FakeAPI.Reply {
	.measurement(MeasurementJSON.measurement(id: id, results: [.ping(avg: 10), .inProgress, .inProgress]))
}

/// Records a run as the app leaves it when it quits while following it: in progress, followed by no one.
@MainActor
private func recordUnfinished(_ run: MeasurementRun, in app: TestApp) -> MeasurementRun {
	app.history.recordStarted(run, groupID: run.id)
	app.history.stopFollowing(run.id)

	return run
}

/// Records a run the user stopped before every result came in.
@MainActor
private func recordStopped(in app: TestApp, id: String = "m1") throws -> MeasurementRun {
	let run = try HistoryFixtures.run(ids: [id], results: [[.ping(avg: 10), .inProgress, .inProgress]])
	app.history.recordStarted(run, groupID: run.id)
	app.history.recordEnded(run, status: .stopped)

	return run
}

@Suite("History resumes unfinished runs")
@MainActor
struct HistoryResumeTests {
	@Test("An unfinished run is polled at launch and saved as finished with its results")
	func unfinishedRunIsResumedToFinished() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		let record = try #require(app.history.record(id: run.id))
		#expect(app.api.polledIDs.contains("m1"))
		#expect(record.median == 20)
		#expect(record.run?.targets.first?.snapshot?.measurement.status == .finished)
		#expect(record.results != nil)
	}

	@Test("Resuming a run that was polled until it finished leaves no one following it")
	func resumedRunIsNotFollowedAfterwards() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .finished && app.history.follower(of: run.id) == nil }
	}

	@Test("The history follows a run while it resumes it, so its starter can't follow it, while Finish stays offered")
	func historyFollowsWhileResuming() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		let progress = Array(repeating: inProgressBody("m1"), count: 40)

		for reply in progress {
			app.api.enqueuePolls("m1", reply)
		}

		app.api.enqueuePolls("m1", finishedBody("m1"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.follower(of: run.id) == .history }
		#expect(!app.history.startFollowing(run.id))
		// "While this history polls it, finishing it already, Finish waits": Finish is offered meanwhile.
		#expect(app.history.canFinish(try #require(app.history.record(id: run.id))))

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
	}

	@Test("A run whose measurement the API no longer has is marked incomplete")
	func expiredMeasurementMarksRecordIncomplete() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", .notFound)

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .incomplete }
		#expect(app.history.follower(of: run.id) == nil)
	}

	@Test("A run that can't be polled for lack of a connection stays in progress for the next launch")
	func connectionFailureLeavesRecordInProgress() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", .failure(.notConnectedToInternet))

		app.history.resumeUnfinished()

		await waitUntil { !app.api.polledIDs.isEmpty && app.history.follower(of: run.id) == nil }
		#expect(app.history.record(id: run.id)?.status == .inProgress)
		#expect(app.history.record(id: run.id)?.results == nil)
	}

	@Test("A run left in progress after a connection failure is resumed on the next launch")
	func inProgressRunIsResumedAgainLater() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", .failure(.notConnectedToInternet), .failure(.notConnectedToInternet), .failure(.notConnectedToInternet), .failure(.notConnectedToInternet), finishedBody("m1"))

		app.history.resumeUnfinished()
		await waitUntil { !app.api.polledIDs.isEmpty && app.history.follower(of: run.id) == nil }
		#expect(app.history.record(id: run.id)?.status == .inProgress)

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
	}

	@Test("A comparison whose second measurement was never created is marked incomplete once the first finishes")
	func comparisonWithoutSecondMeasurementIsIncomplete() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1", nil]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1", target: "a.example"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .incomplete }
		#expect(app.history.record(id: run.id)?.run?.targets.first?.snapshot?.measurement.status == .finished)
	}

	@Test("A comparison whose second measurement expired is incomplete, with the first target's results saved")
	func comparisonWithExpiredSecondIsIncomplete() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1", "m2"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1", target: "a.example"))
		app.api.enqueuePolls("m2", .notFound)

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .incomplete }
		let record = try #require(app.history.record(id: run.id))
		#expect(record.run?.targets.first?.snapshot?.measurement.status == .finished)
		#expect(record.median == 20)
	}

	@Test("Both measurements of an unfinished comparison are polled and saved")
	func comparisonIsResumedToFinished() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1", "m2"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1", target: "a.example"))
		app.api.enqueuePolls("m2", finishedBody("m2", target: "b.example"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		#expect(Set(app.api.polledIDs).isSuperset(of: ["m1", "m2"]))
		#expect(app.history.record(id: run.id)?.run?.targets.allSatisfy { $0.snapshot?.measurement.status == .finished } == true)
	}

	@Test("Every unfinished run is resumed, not only the latest")
	func everyUnfinishedRunIsResumed() async throws {
		let app = TestApp()
		let first = recordUnfinished(try HistoryFixtures.run(startedAt: TestClock.start.addingTimeInterval(-600), ids: ["m1"]), in: app)
		let second = recordUnfinished(try HistoryFixtures.run(ids: ["m2"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))
		app.api.enqueuePolls("m2", .notFound)

		app.history.resumeUnfinished()

		await waitUntil {
			app.history.record(id: first.id)?.status == .finished && app.history.record(id: second.id)?.status == .incomplete
		}
	}

	@Test("A run its starter still follows is not resumed")
	func followedRunIsNotResumed() async throws {
		let app = TestApp()
		let followed = try HistoryFixtures.run(ids: ["followed"])
		app.history.recordStarted(followed, groupID: followed.id)
		let other = recordUnfinished(try HistoryFixtures.run(ids: ["m2"]), in: app)
		app.api.enqueuePolls("followed", finishedBody("followed"))
		app.api.enqueuePolls("m2", finishedBody("m2"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: other.id)?.status == .finished }
		#expect(!app.api.polledIDs.contains("followed"))
		#expect(app.history.follower(of: followed.id) == .starter)
		#expect(app.history.record(id: followed.id)?.status == .inProgress)
	}

	@Test("Finished, stopped and incomplete runs are not resumed")
	func endedRunsAreNotResumed() async throws {
		let app = TestApp()
		try HistoryFixtures.record(try HistoryFixtures.run(ids: ["finished"], results: [HistoryFixtures.threeProbes]), in: app.history, status: .finished)
		try HistoryFixtures.record(try HistoryFixtures.run(ids: ["stopped"], results: [[.inProgress]]), in: app.history, status: .stopped)
		try HistoryFixtures.record(try HistoryFixtures.run(ids: ["incomplete"], results: [[.inProgress]]), in: app.history, status: .incomplete)
		let unfinished = recordUnfinished(try HistoryFixtures.run(ids: ["m4"]), in: app)
		app.api.enqueuePolls("m4", finishedBody("m4"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: unfinished.id)?.status == .finished }
		#expect(Set(app.api.polledIDs) == ["m4"])
	}

	@Test("Resuming creates no measurement")
	func resumingSendsNoPOST() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		app.history.resumeUnfinished()

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		#expect(app.api.createdRequests.isEmpty)
		#expect(!app.api.log.requests.contains { $0.httpMethod == "POST" })
	}

	@Test("Resuming one run by its ID polls it to its end")
	func resumeOneRun() async throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		app.history.resume(run.id)

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
	}
}

@Suite("History finishes runs that ended early")
@MainActor
struct HistoryFinishTests {
	@Test("Finishing a stopped run fetches the rest of its results and saves it as finished")
	func finishStoppedRun() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		let finished = try #require(try await app.history.finish(stopped.id))

		#expect(finished.id == stopped.id)
		#expect(finished.isFinished)
		let record = try #require(app.history.record(id: stopped.id))
		#expect(record.status == .finished)
		#expect(record.results?.json == finished.resultsJSON)
		#expect(record.median == 20)
	}

	@Test("Finishing a run left in progress when its polling failed saves it as finished")
	func finishInProgressRun() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.ping(avg: 10), .inProgress, .inProgress]])
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .inProgress)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		let finished = try #require(try await app.history.finish(run.id))

		#expect(finished.isFinished)
		#expect(app.history.record(id: run.id)?.status == .finished)
	}

	@Test("Finishing a run creates no measurement: it only reads")
	func finishSendsOnlyGETs() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		_ = try await app.history.finish(stopped.id)

		#expect(app.api.createdRequests.isEmpty)
		#expect(!app.api.log.requests.isEmpty)
		#expect(app.api.log.requests.allSatisfy { $0.httpMethod == "GET" })
	}

	@Test("Finishing a run the API no longer has throws not found and leaves the record as it was")
	func finishExpiredRunThrowsNotFound() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		let before = try #require(app.history.record(id: stopped.id)?.results?.json)
		app.api.enqueuePolls("m1", .notFound)

		do {
			_ = try await app.history.finish(stopped.id)
			Issue.record("Finish did not throw")
		} catch GlobalpingAPIError.notFound {
		} catch {
			Issue.record("Finish threw \(error) instead of not found")
		}

		let record = try #require(app.history.record(id: stopped.id))
		#expect(record.status == .stopped)
		#expect(record.results?.json == before)
		#expect(app.history.follower(of: stopped.id) == nil)
	}

	@Test("A run left in progress whose measurement expired stays in progress when Finish fails")
	func finishExpiredInProgressRunKeepsStatus() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.ping(avg: 10), .inProgress]])
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .inProgress)
		app.api.enqueuePolls("m1", .notFound)

		await #expect(throws: GlobalpingAPIError.self) {
			try await app.history.finish(run.id)
		}

		#expect(app.history.record(id: run.id)?.status == .inProgress)
		#expect(app.history.record(id: run.id)?.results?.json == run.resultsJSON)
	}

	@Test("Finishing a comparison whose second measurement was never created saves it incomplete")
	func finishComparisonWithoutSecondMeasurement() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(target: "a.example, b.example", ids: ["m1", nil], results: [[.ping(avg: 10), .inProgress, .inProgress]])
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .stopped)
		app.api.enqueuePolls("m1", finishedBody("m1", target: "a.example"))

		let finished = try await app.history.finish(run.id)

		#expect(finished?.targets.first?.snapshot?.measurement.status == .finished)
		#expect(app.history.record(id: run.id)?.status == .incomplete)
	}

	@Test("Finishing a comparison whose second measurement expired throws and leaves the record as it was")
	func finishComparisonWithExpiredSecond() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(
			target: "a.example, b.example",
			ids: ["m1", "m2"],
			results: [[.ping(avg: 10), .inProgress, .inProgress], [.inProgress, .inProgress, .inProgress]]
		)
		app.history.recordStarted(run, groupID: run.id)
		app.history.recordEnded(run, status: .stopped)
		app.api.enqueuePolls("m1", finishedBody("m1", target: "a.example"))
		app.api.enqueuePolls("m2", .notFound)

		await #expect(throws: GlobalpingAPIError.self) {
			try await app.history.finish(run.id)
		}

		#expect(app.history.record(id: run.id)?.status == .stopped)
		#expect(app.history.record(id: run.id)?.results?.json == run.resultsJSON)
	}

	@Test("A Finish that failed can be tried again")
	func failedFinishCanBeRetried() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		app.api.enqueuePolls("m1", .notFound, finishedBody("m1"))

		_ = try? await app.history.finish(stopped.id)
		#expect(app.history.canFinish(try #require(app.history.record(id: stopped.id))))
		let finished = try await app.history.finish(stopped.id)

		#expect(finished?.isFinished == true)
		#expect(app.history.record(id: stopped.id)?.status == .finished)
	}

	@Test("A finished run has nothing to finish")
	func finishedRunIsNotFinishedAgain() async throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		let result = try await app.history.finish(record.id)

		#expect(result == nil)
		#expect(app.api.polledIDs.isEmpty)
	}

	@Test("An incomplete run has nothing to finish")
	func incompleteRunIsNotFinished() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.inProgress]])
		try HistoryFixtures.record(run, in: app.history, status: .incomplete)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		let result = try await app.history.finish(run.id)

		#expect(result == nil)
		#expect(app.api.polledIDs.isEmpty)
		#expect(app.history.record(id: run.id)?.status == .incomplete)
	}

	@Test("A run its starter still follows is not finished by the history")
	func followedRunIsNotFinished() async throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"], results: [[.inProgress]])
		app.history.recordStarted(run, groupID: run.id)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		let result = try await app.history.finish(run.id)

		#expect(result == nil)
		#expect(app.api.polledIDs.isEmpty)
		#expect(app.history.follower(of: run.id) == .starter)
		#expect(app.history.record(id: run.id)?.status == .inProgress)
	}

	@Test("A run that isn't recorded has nothing to finish")
	func unknownRunIsNotFinished() async throws {
		let app = TestApp()

		let result = try await app.history.finish(UUID())

		#expect(result == nil)
		#expect(app.api.polledIDs.isEmpty)
	}

	@Test("Two Finishes of the same run at once poll it only once: the second has nothing to do")
	func concurrentFinishesShareTheRun() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		async let first = app.history.finish(stopped.id)
		async let second = app.history.finish(stopped.id)
		let results = try await [first, second]

		#expect(results.compactMap { $0 }.count == 1)
		#expect(app.history.record(id: stopped.id)?.status == .finished)
	}

	@Test("Once finished, no one follows the run")
	func finishedRunIsNotFollowed() async throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)
		app.api.enqueuePolls("m1", finishedBody("m1"))

		_ = try await app.history.finish(stopped.id)

		#expect(app.history.follower(of: stopped.id) == nil)
		#expect(!app.history.canFinish(try #require(app.history.record(id: stopped.id))))
	}
}

@Suite("Whether Finish is offered")
@MainActor
struct HistoryCanFinishTests {
	@Test("Finish is offered for a stopped run no one follows")
	func stoppedRunCanBeFinished() throws {
		let app = TestApp()
		let stopped = try recordStopped(in: app)

		#expect(app.history.canFinish(try #require(app.history.record(id: stopped.id))))
	}

	@Test("Finish is offered for a run left in progress no one follows")
	func unfollowedInProgressRunCanBeFinished() throws {
		let app = TestApp()
		let run = recordUnfinished(try HistoryFixtures.run(ids: ["m1"]), in: app)

		#expect(app.history.canFinish(try #require(app.history.record(id: run.id))))
	}

	@Test("Finish is not offered while the starter follows the run")
	func followedRunCannotBeFinished() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)

		#expect(!app.history.canFinish(try #require(app.history.record(id: run.id))))
	}

	@Test("Finish is not offered for a finished run")
	func finishedRunCannotBeFinished() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)

		#expect(!app.history.canFinish(record))
	}

	@Test("Finish is not offered for an incomplete run")
	func incompleteRunCannotBeFinished() throws {
		let app = TestApp()
		let record = try HistoryFixtures.record(try HistoryFixtures.run(ids: ["m1"], results: [[.inProgress]]), in: app.history, status: .incomplete)

		#expect(!app.history.canFinish(record))
	}

	@Test("Finish is offered again once its starter stops following a run")
	func canFinishFollowsTheFollower() throws {
		let app = TestApp()
		let run = try HistoryFixtures.run(ids: ["m1"])
		app.history.recordStarted(run, groupID: run.id)
		let record = try #require(app.history.record(id: run.id))
		#expect(!app.history.canFinish(record))

		app.history.stopFollowing(run.id)
		#expect(app.history.canFinish(record))

		#expect(app.history.startFollowing(run.id))
		#expect(!app.history.canFinish(record))
	}

	@Test("Runs that ended before all their results were in are the finishable ones: stopped, or left in progress")
	func finishableStatuses() {
		#expect(HistoryStatus.finishable == [.stopped, .inProgress])
		#expect(!HistoryStatus.finishable.contains(.finished))
		#expect(!HistoryStatus.finishable.contains(.incomplete))
	}
}
