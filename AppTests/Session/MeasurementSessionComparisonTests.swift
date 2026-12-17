import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Measurement session: comparisons")
@MainActor
struct MeasurementSessionComparisonTests {
	private let comparison = SessionFixtures.draft("a.example, b.example")

	/// Starts the comparison draft, the first target accepted as `m1` and the second answered with `second`.
	private func startComparison(_ app: TestApp, second: FakeAPI.Reply) {
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), second)
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1", target: "a.example"))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2", target: "b.example"))
		app.session.draft = comparison
		app.session.start(from: .composer)
	}

	@Test("The second target is measured on the first target's probes")
	func secondTargetOnFirstProbes() async throws {
		let app = TestApp()

		startComparison(app, second: .created(id: "m2", probesCount: 3))

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let requests = app.api.createdRequests
		#expect(requests.map(\.target) == ["a.example", "b.example"])
		#expect(requests.last?.locations == .previousMeasurement(id: "m1"))
		#expect(requests.first?.locations != .previousMeasurement(id: "m1"))
		#expect(app.session.comparisonFailure == nil)
	}

	@Test("Both targets are polled and the run finishes with both")
	func bothTargetsArePolled() async throws {
		let app = TestApp()

		startComparison(app, second: .created(id: "m2", probesCount: 3))

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let run = try #require(app.session.run)
		#expect(run.targets.map(\.id) == ["m1", "m2"])
		#expect(run.targets.allSatisfy { $0.snapshot?.measurement.status == .finished })
		#expect(Set(app.api.polledIDs).isSuperset(of: ["m1", "m2"]))
	}

	@Test("A comparison is one record with both measurements, finished")
	func comparisonIsOneRecord() async throws {
		let app = TestApp()

		startComparison(app, second: .created(id: "m2", probesCount: 3))

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let runID = try #require(app.session.runID)
		await waitUntil { app.history.record(id: runID)?.status == .finished }
		#expect(app.records.count == 1)
		#expect(app.history.record(id: runID)?.measurementIDs == ["m1", "m2"])
		#expect(app.history.record(id: runID)?.run?.targets.count == 2)
	}

	@Test("A refused second target is dropped and the first target's results stand", arguments: [
		FakeAPI.Reply.rateLimited(),
		.validation(["target": "\"target\" does not match any of the allowed types"]),
		.serverError(),
		.failure(.notConnectedToInternet),
	])
	func refusedSecondTargetIsDropped(reply: FakeAPI.Reply) async throws {
		let app = TestApp()

		startComparison(app, second: reply)

		await waitUntil { app.session.comparisonFailure != nil }
		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let run = try #require(app.session.run)
		#expect(run.targets.count == 1)
		#expect(run.targets.first?.id == "m1")
		#expect(run.targets.first?.snapshot?.measurement.status == .finished)
		#expect(app.session.failure(from: .composer) == nil)
		#expect(app.session.pollingFailure == nil)
	}

	@Test("A refused second target says why")
	func refusedSecondTargetSaysWhy() async throws {
		let app = TestApp()

		startComparison(app, second: .rateLimited(remaining: 0, reset: 300))

		await waitUntil { app.session.comparisonFailure != nil }
		guard case .rateLimited(let remaining, _) = app.session.comparisonFailure else {
			Issue.record("Expected rate limited, got \(String(describing: app.session.comparisonFailure))")
			return
		}

		#expect(remaining == 0)
	}

	@Test("A refused second target is dropped from the record too")
	func refusedSecondTargetUpdatesRecord() async throws {
		let app = TestApp()

		startComparison(app, second: .rateLimited())

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let runID = try #require(app.session.runID)
		await waitUntil { app.history.follower(of: runID) == nil }
		let record = try #require(app.history.record(id: runID))
		#expect(record.measurementIDs == ["m1"])
		#expect(record.sentRun?.targets.count == 1)
		#expect(record.results != nil)
		#expect(record.median == 20)
	}

	@Test("When the first target is refused, the second is never sent")
	func refusedFirstTargetSendsNoSecond() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.rateLimited(), .created(id: "m2", probesCount: 3))
		app.session.draft = comparison

		app.session.start(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil && !app.session.isStarting(from: .composer) }
		#expect(app.api.createdRequests.count == 1)
		#expect(app.session.comparisonFailure == nil)
		#expect(app.records.isEmpty)
	}

	@Test("A new run clears the previous comparison's failure")
	func newRunClearsComparisonFailure() async throws {
		let app = TestApp()
		startComparison(app, second: .rateLimited())
		await waitUntil { app.session.comparisonFailure != nil && !app.session.isRunning }

		_ = try await SessionFixtures.runToEnd(app, id: "m3")

		#expect(app.session.comparisonFailure == nil)
	}
}

@Suite("Measurement session: Run on the Same Probes")
@MainActor
struct MeasurementSessionSameProbesTests {
	@Test("Run on the Same Probes sends the draft on the current run's probes")
	func runsDraftOnCurrentProbes() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2", target: "globalping.io"))
		app.session.draft = SessionFixtures.draft("globalping.io", location: "Asia", limit: 7)

		app.session.startOnSameProbes(from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let request = try #require(app.api.createdRequests.last)
		#expect(app.api.createdRequests.count == 2)
		#expect(request.target == "globalping.io")
		#expect(request.locations == .previousMeasurement(id: "m1"))
		#expect(request.limit != 7)
	}

	@Test("Run on the Same Probes takes the draft's type and options")
	func takesDraftTypeAndOptions() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2", type: .dns))
		var draft = SessionFixtures.draft(type: .dns)
		draft.dns.query = DnsOptions.Query(type: .mx)
		app.session.draft = draft
		let expectedOptions = try draft.requests(maximumLimit: 50).first?.options

		app.session.startOnSameProbes(from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let request = try #require(app.api.createdRequests.last)
		#expect(request.type == .dns)
		#expect(request.locations == .previousMeasurement(id: "m1"))
		#expect(request.options == expectedOptions)
	}

	@Test("The run on the same probes is recorded as a run of its own")
	func sameProbesRunIsRecorded() async throws {
		let app = TestApp()
		let first = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))

		app.session.startOnSameProbes(from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let second = try #require(app.session.runID)
		#expect(second != first.id)
		await waitUntil { app.history.record(id: second)?.status == .finished }
		#expect(app.history.record(id: second)?.measurementIDs == ["m2"])
	}

	@Test("On the probes of an expired measurement the failure is that the probes are gone", arguments: [FakeAPI.Reply.notFound, .noProbes])
	func expiredProbesAreNotFound(reply: FakeAPI.Reply) async throws {
		let app = TestApp()
		let first = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueueCreate(reply)

		app.session.startOnSameProbes(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil && !app.session.isStarting(from: .composer) }
		#expect(app.session.failure(from: .composer) == .notFound)
		#expect(app.session.run == first)
		#expect(app.records.count == 1)
	}

	@Test("On the probes of an expired measurement from the quick measure, the panel shows the failure")
	func expiredProbesFromQuickMeasure() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, id: "m1", from: .quickMeasure)
		app.api.enqueueCreate(.noProbes)

		app.session.startOnSameProbes(from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil }
		#expect(app.session.failure(from: .quickMeasure) == .notFound)
		#expect(app.session.failure(from: .composer) == nil)
	}

	@Test("Other refusals on the same probes keep their own failure")
	func otherRefusalsOnSameProbes() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueueCreate(.rateLimited())

		app.session.startOnSameProbes(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		guard case .rateLimited = app.session.failure(from: .composer) else {
			Issue.record("Expected rate limited, got \(String(describing: app.session.failure(from: .composer)))")
			return
		}
	}
}

@Suite("Measurement session: Run Again")
@MainActor
struct MeasurementSessionRerunTests {
	@Test("Running a record again on the same probes reuses its first measurement's probes")
	func rerunOnSameProbes() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		let record = try #require(app.history.record(id: original.id))
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))

		app.session.rerun(record, onSameProbes: true, from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let request = try #require(app.api.createdRequests.last)
		#expect(request.locations == .previousMeasurement(id: "m1"))
		#expect(request.target == "example.com")
		#expect([request] == record.rerunRequests(onSameProbes: true))
	}

	@Test("Running a record again from the same locations sends its locations and probe count")
	func rerunFromSameLocations() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, draft: SessionFixtures.draft(location: "Asia", limit: 4), id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		let record = try #require(app.history.record(id: original.id))
		app.api.enqueueCreate(.created(id: "m2", probesCount: 4))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))

		app.session.rerun(record, onSameProbes: false, from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let request = try #require(app.api.createdRequests.last)
		#expect(request.locations == app.api.createdRequests.first?.locations)
		#expect(request.limit == 4)
		#expect([request] == record.rerunRequests(onSameProbes: false))
	}

	@Test("A run started again shares the original's Run Again chain")
	func rerunSharesGroup() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		let record = try #require(app.history.record(id: original.id))
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))

		app.session.rerun(record, onSameProbes: true, from: .composer)

		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let againID = try #require(app.session.runID)
		#expect(againID != original.id)
		await waitUntil { app.history.record(id: againID)?.status == .finished }
		#expect(app.history.record(id: againID)?.groupID == record.groupID)
		#expect(record.groupID == original.id)
	}

	@Test("Running a rerun again stays in the first run's chain")
	func rerunChainKeepsFirstGroup() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3), .created(id: "m3", probesCount: 3))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))
		app.api.enqueuePolls("m3", SessionFixtures.finished("m3"))

		app.session.rerun(try #require(app.history.record(id: original.id)), onSameProbes: false, from: .composer)
		await waitUntil { app.session.probeSourceID == "m2" && !app.session.isRunning }
		let secondID = try #require(app.session.runID)
		await waitUntil { app.history.record(id: secondID)?.status == .finished }
		app.session.rerun(try #require(app.history.record(id: secondID)), onSameProbes: true, from: .composer)
		await waitUntil { app.session.probeSourceID == "m3" && !app.session.isRunning }
		let thirdID = try #require(app.session.runID)
		await waitUntil { app.history.record(id: thirdID)?.status == .finished }

		#expect(app.records.map(\.groupID) == [original.id, original.id, original.id])
		#expect(app.api.createdRequests.last?.locations == .previousMeasurement(id: "m2"))
	}

	@Test("Running a comparison again measures both targets, the second on the new first measurement's probes")
	func rerunComparison() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), .created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1", target: "a.example"))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2", target: "b.example"))
		app.session.draft = SessionFixtures.draft("a.example, b.example")
		app.session.start(from: .composer)
		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		let originalID = try #require(app.session.runID)
		await waitUntil { app.history.record(id: originalID)?.status == .finished }
		app.api.enqueueCreate(.created(id: "m3", probesCount: 3), .created(id: "m4", probesCount: 3))
		app.api.enqueuePolls("m3", SessionFixtures.finished("m3", target: "a.example"))
		app.api.enqueuePolls("m4", SessionFixtures.finished("m4", target: "b.example"))

		app.session.rerun(try #require(app.history.record(id: originalID)), onSameProbes: false, from: .composer)

		await waitUntil { app.session.probeSourceID == "m3" && app.session.run?.isFinished == true && !app.session.isRunning }
		let requests = app.api.createdRequests
		#expect(requests.count == 4)
		#expect(requests[2].target == "a.example")
		#expect(requests[3].target == "b.example")
		#expect(requests[3].locations == .previousMeasurement(id: "m3"))
		#expect(app.session.run?.targets.map(\.id) == ["m3", "m4"])
	}

	@Test("Running again from the quick measure shows a refusal on the panel")
	func rerunFailureShowsOnItsOrigin() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		app.api.enqueueCreate(.rateLimited())

		app.session.rerun(try #require(app.history.record(id: original.id)), onSameProbes: true, from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil }
		#expect(app.session.failure(from: .composer) == nil)
		#expect(app.session.run == original)
	}

	@Test("Running again on the probes of an expired measurement says the probes are gone")
	func rerunOnExpiredProbes() async throws {
		let app = TestApp()
		let original = try await SessionFixtures.runToEnd(app, id: "m1")
		await waitUntil { app.history.record(id: original.id)?.status == .finished }
		app.api.enqueueCreate(.noProbes)

		app.session.rerun(try #require(app.history.record(id: original.id)), onSameProbes: true, from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		#expect(app.session.failure(from: .composer) == .notFound)
	}
}
