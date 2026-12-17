import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Measurement session: starting and following runs")
@MainActor
struct MeasurementSessionTests {
	// MARK: - Start

	@Test("Starting a valid draft creates its measurement once and polls it until it finishes")
	func startCreatesAndPolls() async throws {
		let app = TestApp()

		let run = try await SessionFixtures.runToEnd(app)

		#expect(app.api.createdRequests.count == 1)
		#expect(app.api.createdRequests.first?.target == "example.com")
		#expect(app.api.createdRequests.first?.type == .ping)
		#expect(app.api.createdRequests.first?.limit == 3)
		#expect(app.api.polledIDs.contains("m1"))
		#expect(run.targets.first?.id == "m1")
		#expect(run.targets.first?.snapshot?.measurement.results.count == 3)
		#expect(app.session.probeSourceID == "m1")
		#expect(app.session.runID == run.id)
	}

	@Test("A run is recorded in the history and saved there as finished with its results")
	func startRecordsTheRun() async throws {
		let app = TestApp()

		let run = try await SessionFixtures.runToEnd(app)

		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		let record = try #require(app.history.record(id: run.id))
		#expect(record.measurementIDs == ["m1"])
		#expect(record.results?.json == run.resultsJSON)
		#expect(record.median == 20)
		#expect(record.groupID == run.id)
		#expect(!record.isScheduled)
		#expect(app.history.follower(of: run.id) == nil)
	}

	@Test("The run is recorded as soon as the API accepted it, in progress")
	func runIsRecordedWhileInProgress() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1")
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.isRunning }
		let runID = try #require(app.session.runID)
		#expect(app.history.record(id: runID)?.status == .inProgress)
		#expect(app.history.follower(of: runID) == .starter)
		#expect(!app.history.canFinish(try #require(app.history.record(id: runID))))

		app.session.stop()
	}

	@Test("Results are running while they come in, and not once the run finished")
	func isRunningWhilePolling() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40)
		app.session.draft = SessionFixtures.draft()
		#expect(!app.session.isRunning)

		app.session.start(from: .composer)

		await waitUntil { app.session.isRunning }
		await waitUntil { !app.session.isRunning }
		#expect(app.session.run?.isFinished == true)
		#expect(app.session.pollingFailure == nil)
	}

	@Test("Snapshots fill the run in as they arrive")
	func runFillsIn() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40)
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.run?.targets.first?.snapshot != nil && app.session.isRunning }
		#expect(app.session.run?.isFinished == false)
		await waitUntil { app.session.run?.isFinished == true }
	}

	@Test("A new run replaces the previous one, which keeps its record")
	func newRunReplacesPrevious() async throws {
		let app = TestApp()
		let first = try await SessionFixtures.runToEnd(app, id: "m1")

		let second = try await SessionFixtures.runToEnd(app, draft: SessionFixtures.draft("globalping.io"), id: "m2")

		#expect(second.id != first.id)
		#expect(app.session.runID == second.id)
		#expect(app.session.probeSourceID == "m2")
		await waitUntil { app.history.record(id: second.id)?.status == .finished }
		#expect(app.history.record(id: first.id)?.status == .finished)
		#expect(app.records.count == 2)
	}

	@Test("A run replaced before it finished is no longer the session's: its starter stops following it, and it isn't marked stopped")
	func replacedRunIsLeftToHistory() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40)
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.isRunning }
		let firstID = try #require(app.session.runID)

		let second = try await SessionFixtures.runToEnd(app, draft: SessionFixtures.draft("globalping.io"), id: "m2")

		#expect(second.id != firstID)
		#expect(app.history.follower(of: firstID) != .starter)
		#expect(app.history.record(id: firstID)?.status != .stopped)
	}

	@Test("A quick measure started while a composer run comes in replaces it as the latest run")
	func quickStartWhileComposerRuns() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40)
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.isRunning }

		let quick = try await SessionFixtures.runToEnd(app, draft: SessionFixtures.draft("globalping.io"), id: "m2", from: .quickMeasure)

		#expect(app.api.createdRequests.map(\.target) == ["example.com", "globalping.io"])
		#expect(app.session.run == quick)
		#expect(app.session.quickRun == quick)
	}

	@Test("A new run starts a new Run Again chain")
	func newRunStartsItsOwnGroup() async throws {
		let app = TestApp()
		let first = try await SessionFixtures.runToEnd(app, id: "m1")
		let second = try await SessionFixtures.runToEnd(app, id: "m2")

		await waitUntil { app.history.record(id: second.id)?.status == .finished }
		#expect(app.history.record(id: first.id)?.groupID == first.id)
		#expect(app.history.record(id: second.id)?.groupID == second.id)
	}

	@Test("A run is started at the session's clock")
	func runStartsAtTheClock() async throws {
		let app = TestApp()
		app.clock.advance(minutes: 42)

		let run = try await SessionFixtures.runToEnd(app)

		#expect(run.startedAt == app.clock.now)
		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		#expect(app.history.record(id: run.id)?.createdAt == app.clock.now)
	}

	// MARK: - Drafts the app refuses

	@Test("A draft without a target is refused on its field, and nothing is sent")
	func emptyTargetIsRefused() async throws {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft("")

		app.session.start(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		guard case .invalidFields(let fields, _) = app.session.failure(from: .composer) else {
			Issue.record("Expected invalid fields, got \(String(describing: app.session.failure(from: .composer)))")
			return
		}

		#expect(fields[.target] != nil)
		#expect(app.api.createdRequests.isEmpty)
		#expect(app.session.run == nil)
		#expect(app.records.isEmpty)
		#expect(!app.session.isStarting(from: .composer))
	}

	@Test("A probe count over the anonymous limit is refused on its field, and nothing is sent")
	func limitOverMaximumIsRefused() async throws {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft(limit: 51)

		app.session.start(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		guard case .invalidFields(let fields, _) = app.session.failure(from: .composer) else {
			Issue.record("Expected invalid fields, got \(String(describing: app.session.failure(from: .composer)))")
			return
		}

		#expect(fields[.limit] != nil)
		#expect(app.api.createdRequests.isEmpty)
	}

	@Test("Signed in, a probe count up to 500 is sent")
	func signedInAllowsMoreProbes() async throws {
		let app = TestApp(credential: .apiToken("test-token"))

		_ = try await SessionFixtures.runToEnd(app, draft: SessionFixtures.draft(limit: 200))

		#expect(app.api.createdRequests.first?.limit == 200)
		#expect(app.session.failure(from: .composer) == nil)
	}

	// MARK: - API refusals

	/// Starts the composer's draft against a refusal and returns the failure.
	private func failure(of reply: FakeAPI.Reply, app: TestApp = TestApp()) async -> RunFailure? {
		app.api.enqueueCreate(reply)
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		await waitUntil { !app.session.isStarting(from: .composer) }

		return app.session.failure(from: .composer)
	}

	@Test("A validation error is shown on the fields it names, the rest apart")
	func validationMapsToFields() async {
		let failure = await failure(of: .validation([
			"target": "\"target\" does not match any of the allowed types",
			"locations.0.magic": "\"locations[0].magic\" is not allowed to be empty",
			"somethingElse": "\"somethingElse\" is not allowed",
		]))

		guard case .invalidFields(let fields, let other) = failure else {
			Issue.record("Expected invalid fields, got \(String(describing: failure))")
			return
		}

		#expect(Set(fields.keys) == [.target, .location])
		#expect(other.count == 1)
		#expect(failure?.fieldMessages[.target] != nil)
		#expect(failure?.fieldMessages[.location] != nil)
	}

	@Test("No probes found is the location field's failure")
	func noProbesMapsToLocation() async {
		let failure = await failure(of: .noProbes)

		guard case .noProbes(let message) = failure else {
			Issue.record("Expected no probes, got \(String(describing: failure))")
			return
		}

		#expect(!message.isEmpty)
		#expect(failure?.fieldMessages[.location] != nil)
	}

	@Test("The hourly limit is a rate limit failure with what is left and when it resets")
	func rateLimitMapsToRateLimited() async {
		let failure = await failure(of: .rateLimited(remaining: 2, reset: 600))

		guard case .rateLimited(let remaining, let resetsIn) = failure else {
			Issue.record("Expected rate limited, got \(String(describing: failure))")
			return
		}

		#expect(remaining == 2)
		#expect(resetsIn != nil)
	}

	@Test("Running out of credits is an insufficient credits failure with what is left")
	func insufficientCreditsMaps() async {
		let failure = await failure(of: .insufficientCredits(remaining: 0, credits: 7, reset: 900), app: TestApp(credential: .apiToken("test-token")))

		guard case .insufficientCredits(let remaining, let credits, let resetsIn) = failure else {
			Issue.record("Expected insufficient credits, got \(String(describing: failure))")
			return
		}

		#expect(remaining == 0)
		#expect(credits == 7)
		#expect(resetsIn != nil)
	}

	@Test("A rejected token asks to sign in again, saying how the account signed in")
	func unauthorizedMapsToSignInRequired() async {
		let failure = await failure(of: .unauthorized, app: TestApp(credential: .apiToken("test-token")))

		#expect(failure == .signInRequired(.rejected, kind: .apiToken))
	}

	@Test("A measurement the API doesn't know is not found")
	func notFoundMaps() async {
		#expect(await failure(of: .notFound) == .notFound)
	}

	@Test("A request that did not reach the API is a connection failure", arguments: [URLError.Code.notConnectedToInternet, .timedOut, .networkConnectionLost])
	func connectionFailureMaps(code: URLError.Code) async {
		let failure = await failure(of: .failure(code))

		guard case .connection(let message) = failure else {
			Issue.record("Expected a connection failure, got \(String(describing: failure))")
			return
		}

		#expect(!message.isEmpty)
	}

	@Test("A 5xx answer is a server error with its status", arguments: [500, 502, 503])
	func serverErrorMaps(status: Int) async {
		#expect(await failure(of: .serverError(status)) == .serverError(statusCode: status))
	}

	@Test("Any other answer is unexpected")
	func otherErrorIsUnexpected() async {
		let failure = await failure(of: .error(status: 418, type: "teapot", message: "I'm a teapot."))

		guard case .unexpected = failure else {
			Issue.record("Expected unexpected, got \(String(describing: failure))")
			return
		}
	}

	@Test("A refused start records nothing in the history")
	func refusedStartRecordsNothing() async {
		let app = TestApp()

		_ = await failure(of: .rateLimited(), app: app)

		#expect(app.records.isEmpty)
		#expect(app.session.run == nil)
		#expect(!app.session.isRunning)
	}

	@Test("A refused start leaves the previous run as it was")
	func refusedStartKeepsPreviousRun() async throws {
		let app = TestApp()
		let previous = try await SessionFixtures.runToEnd(app)

		_ = await failure(of: .validation(["target": "Bad target."]), app: app)

		#expect(app.session.run == previous)
		#expect(app.session.runID == previous.id)
		#expect(app.session.probeSourceID == "m1")
		#expect(app.records.count == 1)
	}

	@Test("A refused start doesn't stop the previous run that is still coming in")
	func refusedStartKeepsPollingPreviousRun() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 60)
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.isRunning }
		let runID = app.session.runID

		app.api.enqueueCreate(.rateLimited())
		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil }

		#expect(app.session.runID == runID)
		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		await waitUntil { app.history.record(id: runID!)?.status == .finished }
	}

	@Test("A later successful start clears the origin's failure")
	func successClearsFailure() async throws {
		let app = TestApp()
		_ = await failure(of: .rateLimited(), app: app)

		_ = try await SessionFixtures.runToEnd(app)

		#expect(app.session.failure(from: .composer) == nil)
	}

	// MARK: - One start at a time

	@Test("A start while another is being created is ignored")
	func secondStartIsIgnored() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), .created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1"))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2"))
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)
		app.session.start(from: .composer)

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning && !app.session.isStarting(from: .composer) }
		#expect(app.api.createdRequests.count == 1)
		#expect(app.api.pendingCreates == 1)
		#expect(app.records.count == 1)
	}

	@Test("A quick measure start while the composer's is being created is ignored")
	func startFromOtherOriginIsIgnored() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), .created(id: "m2", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1"))
		app.api.enqueuePolls("m2", SessionFixtures.finished("m2", target: "globalping.io"))
		app.session.draft = SessionFixtures.draft()
		app.session.quickDraft = SessionFixtures.draft("globalping.io")

		app.session.start(from: .composer)
		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning && app.session.startingOrigin == nil }
		#expect(app.api.createdRequests.map(\.target) == ["example.com"])
		#expect(app.session.failure(from: .quickMeasure) == nil)
	}

	@Test("While its measurement is being created, the origin is starting")
	func startingOriginIsSetRightAway() {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1"))
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		#expect(app.session.startingOrigin == .composer)
		#expect(app.session.isStarting(from: .composer))
		#expect(!app.session.isStarting(from: .quickMeasure))
	}

	@Test("Once a run is accepted, the origin is no longer starting")
	func startingEndsOnceAccepted() async throws {
		let app = TestApp()

		_ = try await SessionFixtures.runToEnd(app)

		#expect(app.session.startingOrigin == nil)
		#expect(!app.session.isStarting(from: .composer))
	}

	// MARK: - Failures per origin

	@Test("A composer failure doesn't show on the quick measure")
	func composerFailureStaysInComposer() async {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft("")

		app.session.start(from: .composer)

		await waitUntil { app.session.failure(from: .composer) != nil }
		#expect(app.session.failure(from: .quickMeasure) == nil)
		#expect(app.session.failures[.quickMeasure] == nil)
	}

	@Test("A quick measure failure doesn't show in the composer")
	func quickFailureStaysInQuickMeasure() async {
		let app = TestApp()
		app.session.quickDraft = SessionFixtures.draft("")

		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil }
		#expect(app.session.failure(from: .composer) == nil)
	}

	@Test("Each origin keeps its own failure")
	func failuresArePerOrigin() async {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft("")
		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil }

		app.api.enqueueCreate(.rateLimited())
		app.session.quickDraft = SessionFixtures.draft()
		app.session.start(from: .quickMeasure)
		await waitUntil { app.session.failure(from: .quickMeasure) != nil }

		guard case .invalidFields = app.session.failure(from: .composer) else {
			Issue.record("The composer's failure changed: \(String(describing: app.session.failure(from: .composer)))")
			return
		}

		guard case .rateLimited = app.session.failure(from: .quickMeasure) else {
			Issue.record("Expected rate limited on the quick measure, got \(String(describing: app.session.failure(from: .quickMeasure)))")
			return
		}
	}

	@Test("Clearing an origin's failure leaves the other's")
	func clearFailureIsPerOrigin() async {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft("")
		app.session.quickDraft = SessionFixtures.draft("")
		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil && !app.session.isStarting(from: .composer) }
		app.session.start(from: .quickMeasure)
		await waitUntil { app.session.failure(from: .quickMeasure) != nil }

		app.session.clearFailure(from: .composer)

		#expect(app.session.failure(from: .composer) == nil)
		#expect(app.session.failure(from: .quickMeasure) != nil)
	}

	// MARK: - Stop

	@Test("Stopping keeps the results received so far and saves the run as stopped")
	func stopKeepsResults() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1")
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.run?.targets.first?.snapshot != nil && app.session.isRunning }
		let runID = try #require(app.session.runID)

		app.session.stop()

		#expect(!app.session.isRunning)
		#expect(app.session.run?.targets.first?.snapshot != nil)
		#expect(app.session.runID == runID)
		await waitUntil { app.history.record(id: runID)?.status == .stopped }
		let record = try #require(app.history.record(id: runID))
		#expect(record.results != nil)
		#expect(app.history.follower(of: runID) == nil)
		#expect(app.history.canFinish(record))
	}

	// MARK: - Polling failures

	@Test("A measurement that disappears while polled ends polling with a failure, leaving the record in progress")
	func pollingNotFound() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.inProgress("m1"), .notFound)
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.pollingFailure != nil }
		#expect(app.session.pollingFailure == .notFound)
		#expect(!app.session.isRunning)
		let runID = try #require(app.session.runID)
		await waitUntil { app.history.follower(of: runID) == nil }
		#expect(app.history.record(id: runID)?.status == .inProgress)
		#expect(app.history.canFinish(try #require(app.history.record(id: runID))))
		#expect(app.session.failure(from: .composer) == nil)
	}

	@Test("A connection lost for good while polling ends polling with a connection failure")
	func pollingConnectionLost() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.inProgress("m1"), .failure(.networkConnectionLost))
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.pollingFailure != nil }
		guard case .connection = app.session.pollingFailure else {
			Issue.record("Expected a connection failure, got \(String(describing: app.session.pollingFailure))")
			return
		}

		let runID = try #require(app.session.runID)
		await waitUntil { app.history.follower(of: runID) == nil }
		#expect(app.history.record(id: runID)?.status == .inProgress)
		#expect(app.history.record(id: runID)?.results != nil)
		#expect(app.session.run?.targets.first?.snapshot != nil)
	}

	@Test("A connection lost for a moment while polling is retried and the run finishes")
	func pollingRecoversFromBriefConnectionLoss() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.inProgress("m1"), .failure(.networkConnectionLost), SessionFixtures.finished("m1"))
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		#expect(app.session.pollingFailure == nil)
	}

	@Test("A new run clears the previous run's polling failure")
	func newRunClearsPollingFailure() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", .notFound)
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.pollingFailure != nil }

		_ = try await SessionFixtures.runToEnd(app, id: "m2")

		#expect(app.session.pollingFailure == nil)
	}

	// MARK: - Run button phase

	@Test("Before any run both origins' buttons are idle")
	func phaseIdleAtFirst() {
		let app = TestApp()

		#expect(app.session.runPhase(for: .composer) == .idle)
		#expect(app.session.runPhase(for: .quickMeasure) == .idle)
	}

	@Test("While the composer's measurement is created its button is starting, the panel's idle")
	func phaseStartingForComposer() {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1"))
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)

		#expect(app.session.runPhase(for: .composer) == .starting)
		#expect(app.session.runPhase(for: .quickMeasure) == .idle)
	}

	@Test("While a composer run comes in, New Measurement is running and the panel is idle")
	func phaseRunningForComposerRun() async {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1")
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)

		await waitUntil { app.session.isRunning }

		#expect(app.session.runPhase(for: .composer) == .running)
		#expect(app.session.runPhase(for: .quickMeasure) == .idle)

		app.session.stop()
	}

	@Test("Once the run finished both buttons are idle again")
	func phaseIdleAfterFinish() async throws {
		let app = TestApp()

		_ = try await SessionFixtures.runToEnd(app)

		#expect(app.session.runPhase(for: .composer) == .idle)
		#expect(app.session.runPhase(for: .quickMeasure) == .idle)
	}

	@Test("Once stopped the button is idle")
	func phaseIdleAfterStop() async {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1")
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.isRunning }

		app.session.stop()

		#expect(app.session.runPhase(for: .composer) == .idle)
	}

	@Test("A refused start leaves the button idle")
	func phaseIdleAfterRefusal() async {
		let app = TestApp()
		app.api.enqueueCreate(.serverError())
		app.session.draft = SessionFixtures.draft()

		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil }

		#expect(app.session.runPhase(for: .composer) == .idle)
	}

	// MARK: - Account changes

	@Test("After signing in or out, failures from the previous account are cleared")
	func accountChangedClearsFailures() async {
		let app = TestApp()
		app.api.enqueueCreate(.rateLimited(), .rateLimited())
		app.session.draft = SessionFixtures.draft()
		app.session.quickDraft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil && !app.session.isStarting(from: .composer) }
		app.session.start(from: .quickMeasure)
		await waitUntil { app.session.failure(from: .quickMeasure) != nil }

		app.session.accountChanged()

		#expect(app.session.failure(from: .composer) == nil)
		#expect(app.session.failure(from: .quickMeasure) == nil)
	}

	@Test("A run whose polling stopped because the credential stopped working is polled again after signing in")
	func accountChangedResumesPolling() async throws {
		let app = TestApp(credential: .apiToken("old-token"))
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		app.api.enqueuePolls("m1", .unauthorized, SessionFixtures.finished("m1"))
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.pollingFailure != nil }
		guard case .signInRequired = app.session.pollingFailure else {
			Issue.record("Expected sign in required, got \(String(describing: app.session.pollingFailure))")
			return
		}

		let runID = try #require(app.session.runID)
		try app.account.tokens.signIn(.apiToken("new-token"))
		app.session.accountChanged()

		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		#expect(app.session.pollingFailure == nil)
		#expect(app.session.runID == runID)
		await waitUntil { app.history.record(id: runID)?.status == .finished }
		#expect(app.api.authorizations.last == "Bearer new-token")
	}

	// MARK: - Finish

	@Test("Finishing the current run that was stopped fetches the rest into it and its record")
	func finishCurrentRun() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 30, finishing: false)
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)
		await waitUntil { app.session.run?.targets.first?.snapshot != nil && app.session.isRunning }
		let runID = try #require(app.session.runID)
		app.session.stop()
		await waitUntil { app.history.record(id: runID)?.status == .stopped }
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1"))
		await waitUntil { app.history.canFinish(app.history.record(id: runID)!) }

		let result = await app.session.finish(try #require(app.history.record(id: runID)))

		guard case .success(let finished?) = result else {
			Issue.record("Expected the finished run, got \(result)")
			return
		}

		#expect(finished.id == runID)
		#expect(finished.isFinished)
		#expect(app.session.run?.isFinished == true)
		#expect(app.history.record(id: runID)?.status == .finished)
		#expect(app.api.createdRequests.count == 1)
	}

	@Test("Finishing a record of an earlier run leaves the current run as it is")
	func finishEarlierRunKeepsCurrent() async throws {
		let app = TestApp()
		let earlier = try HistoryFixtures.run(ids: ["old"], results: [[.ping(avg: 10), .inProgress, .inProgress]])
		try HistoryFixtures.record(earlier, in: app.history, status: .stopped)
		let current = try await SessionFixtures.runToEnd(app, id: "m1")
		app.api.enqueuePolls("old", SessionFixtures.finished("old"))

		let result = await app.session.finish(try #require(app.history.record(id: earlier.id)))

		guard case .success(let finished?) = result else {
			Issue.record("Expected the finished run, got \(result)")
			return
		}

		#expect(finished.id == earlier.id)
		#expect(app.session.run == current)
		#expect(app.history.record(id: earlier.id)?.status == .finished)
	}

	@Test("Finishing a finished run has nothing to do")
	func finishFinishedRun() async throws {
		let app = TestApp()
		let run = try await SessionFixtures.runToEnd(app)
		await waitUntil { app.history.record(id: run.id)?.status == .finished }
		let polls = app.api.polledIDs.count

		let result = await app.session.finish(try #require(app.history.record(id: run.id)))

		#expect(result == .success(nil))
		#expect(app.api.polledIDs.count == polls)
	}

	@Test("Finishing a run the API no longer has fails with not found and leaves the record as it was")
	func finishExpiredRun() async throws {
		let app = TestApp()
		let earlier = try HistoryFixtures.run(ids: ["old"], results: [[.ping(avg: 10), .inProgress, .inProgress]])
		let record = try HistoryFixtures.record(earlier, in: app.history, status: .stopped)
		app.api.enqueuePolls("old", .notFound)

		let result = await app.session.finish(record)

		#expect(result == .failure(.notFound))
		#expect(app.history.record(id: earlier.id)?.status == .stopped)
		#expect(app.history.record(id: earlier.id)?.results?.json == earlier.resultsJSON)
		#expect(app.api.createdRequests.isEmpty)
	}

	@Test("Finishing a run already being finished has nothing more to do")
	func finishTwiceAtOnce() async throws {
		let app = TestApp()
		let earlier = try HistoryFixtures.run(ids: ["old"], results: [[.ping(avg: 10), .inProgress, .inProgress]])
		let record = try HistoryFixtures.record(earlier, in: app.history, status: .stopped)
		app.api.enqueuePolls("old", SessionFixtures.finished("old"))

		let first = Task { await app.session.finish(record) }
		let second = Task { await app.session.finish(record) }
		let results = [await first.value, await second.value]

		let runs = results.compactMap { result -> MeasurementRun? in
			if case .success(let run?) = result {
				return run
			}

			return nil
		}

		#expect(runs.count == 1)
		#expect(results.contains(.success(nil)))
	}
}
