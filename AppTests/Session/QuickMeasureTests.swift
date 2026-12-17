import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Quick measure")
@MainActor
struct QuickMeasureTests {
	private let quickDraft = SessionFixtures.draft("globalping.io", type: .dns, location: "Asia", limit: 5)

	/// A `UserDefaults` suite of the test's own, removed afterwards by the caller.
	private func makeDefaults() -> (UserDefaults, String) {
		let name = "io.globalping.mac.tests.quick.\(UUID().uuidString)"

		return (UserDefaults(suiteName: name)!, name)
	}

	// MARK: - Remembered choices

	@Test("Without remembered choices the quick measure pings from anywhere on 3 probes, with an empty target")
	func defaultDraft() {
		let (defaults, name) = makeDefaults()
		defer { defaults.removePersistentDomain(forName: name) }

		let draft = QuickMeasureDefaults.draft(in: defaults)

		#expect(draft.type == .ping)
		#expect(draft.limit == 3)
		#expect(QuickMeasureDefaults.limit == 3)
		#expect(draft.target.isEmpty)
	}

	@Test("Remembered choices come back as type, location and probe count, with an empty target")
	func rememberRoundTrips() {
		let (defaults, name) = makeDefaults()
		defer { defaults.removePersistentDomain(forName: name) }

		QuickMeasureDefaults.remember(quickDraft, in: defaults)
		let draft = QuickMeasureDefaults.draft(in: defaults)

		#expect(draft.type == .dns)
		#expect(draft.location == "Asia")
		#expect(draft.limit == 5)
		#expect(draft.target.isEmpty)
	}

	@Test("A quick run the API accepted remembers its type, location and probe count")
	func acceptedRunIsRemembered() async throws {
		let app = TestApp()

		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, from: .quickMeasure)

		let remembered = QuickMeasureDefaults.draft(in: app.defaults)
		#expect(remembered.type == .dns)
		#expect(remembered.location == "Asia")
		#expect(remembered.limit == 5)
		#expect(remembered.target.isEmpty)
	}

	@Test("A quick run the API refused is not remembered", arguments: [
		FakeAPI.Reply.rateLimited(),
		.noProbes,
		.validation(["locations.0.magic": "Unknown location."]),
		.failure(.notConnectedToInternet),
	])
	func refusedRunIsNotRemembered(reply: FakeAPI.Reply) async {
		let app = TestApp()
		let before = QuickMeasureDefaults.draft(in: app.defaults)
		app.api.enqueueCreate(reply)
		app.session.quickDraft = quickDraft

		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil && !app.session.isStarting(from: .quickMeasure) }
		let after = QuickMeasureDefaults.draft(in: app.defaults)
		#expect(after.type == before.type)
		#expect(after.location == before.location)
		#expect(after.limit == before.limit)
	}

	@Test("A quick draft the app refuses is not remembered")
	func invalidDraftIsNotRemembered() async {
		let app = TestApp()
		let before = QuickMeasureDefaults.draft(in: app.defaults)
		app.session.quickDraft = SessionFixtures.draft("", type: .dns, location: "Asia", limit: 5)

		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil }
		#expect(QuickMeasureDefaults.draft(in: app.defaults).type == before.type)
		#expect(QuickMeasureDefaults.draft(in: app.defaults).limit == before.limit)
		#expect(app.api.createdRequests.isEmpty)
	}

	@Test("A run from the composer doesn't change the quick measure's choices")
	func composerRunIsNotRemembered() async throws {
		let app = TestApp()
		let before = QuickMeasureDefaults.draft(in: app.defaults)

		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, from: .composer)

		let after = QuickMeasureDefaults.draft(in: app.defaults)
		#expect(after.type == before.type)
		#expect(after.location == before.location)
		#expect(after.limit == before.limit)
	}

	@Test("The quick measure sends its own draft, not the composer's")
	func quickSendsQuickDraft() async throws {
		let app = TestApp()
		app.session.draft = SessionFixtures.draft("composer.example")

		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, from: .quickMeasure)

		#expect(app.api.createdRequests.map(\.target) == ["globalping.io"])
		#expect(app.api.createdRequests.first?.type == .dns)
		#expect(app.session.draft.target == "composer.example")
	}

	// MARK: - The panel's run

	@Test("Before any quick run the panel has none")
	func noQuickRunAtFirst() {
		let app = TestApp()

		#expect(app.session.quickRun == nil)
		#expect(!app.session.hasQuickRun)
		#expect(!app.session.isQuickMeasuring)
	}

	@Test("A run from the quick measure is the panel's run and the latest run")
	func quickRunIsShown() async throws {
		let app = TestApp()

		let run = try await SessionFixtures.runToEnd(app, draft: quickDraft, from: .quickMeasure)

		#expect(app.session.quickRun == run)
		#expect(app.session.hasQuickRun)
		#expect(app.session.run == run)
		await waitUntil { app.history.record(id: run.id)?.status == .finished }
	}

	@Test("A run from the composer is not the panel's")
	func composerRunIsNotQuickRun() async throws {
		let app = TestApp()

		_ = try await SessionFixtures.runToEnd(app)

		#expect(app.session.quickRun == nil)
		#expect(!app.session.hasQuickRun)
		#expect(!app.session.isQuickMeasuring)
	}

	@Test("A composer run after a quick run takes it off the panel")
	func composerRunReplacesQuickRun() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, id: "m1", from: .quickMeasure)

		_ = try await SessionFixtures.runToEnd(app, id: "m2")

		#expect(app.session.quickRun == nil)
		#expect(!app.session.hasQuickRun)
	}

	@Test("A refused composer start leaves the panel's run")
	func refusedComposerStartKeepsQuickRun() async throws {
		let app = TestApp()
		let quick = try await SessionFixtures.runToEnd(app, draft: quickDraft, from: .quickMeasure)
		app.api.enqueueCreate(.rateLimited())

		app.session.start(from: .composer)
		await waitUntil { app.session.failure(from: .composer) != nil }

		#expect(app.session.quickRun == quick)
	}

	@Test("Dismissing the quick run takes it off the panel only: it goes on as the latest run")
	func dismissKeepsRunGoing() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 5))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40, target: "globalping.io")
		app.session.quickDraft = quickDraft
		app.session.start(from: .quickMeasure)
		await waitUntil { app.session.isRunning && app.session.hasQuickRun }
		let runID = try #require(app.session.runID)

		app.session.dismissQuickRun()

		#expect(app.session.quickRun == nil)
		#expect(!app.session.hasQuickRun)
		#expect(app.session.runID == runID)
		#expect(app.session.isRunning)
		#expect(app.session.isQuickMeasuring)
		await waitUntil { app.session.run?.isFinished == true && !app.session.isRunning }
		await waitUntil { app.history.record(id: runID)?.status == .finished }
		#expect(!app.session.isQuickMeasuring)
	}

	@Test("A new quick run after dismissing the last one shows on the panel")
	func newQuickRunShowsAgain() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, id: "m1", from: .quickMeasure)
		app.session.dismissQuickRun()
		#expect(app.session.quickRun == nil)

		let second = try await SessionFixtures.runToEnd(app, draft: quickDraft, id: "m2", from: .quickMeasure)

		#expect(app.session.quickRun == second)
	}

	// MARK: - Whether the quick measure is measuring

	@Test("The quick measure is measuring while its measurement is being created")
	func quickMeasuringWhileStarting() {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 5))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1", target: "globalping.io", type: .dns))
		app.session.quickDraft = quickDraft

		app.session.start(from: .quickMeasure)

		#expect(app.session.isQuickMeasuring)
		#expect(app.session.isStarting(from: .quickMeasure))
	}

	@Test("The quick measure is measuring while its run comes in, and not once it finished")
	func quickMeasuringWhileRunning() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 5))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", count: 40, target: "globalping.io")
		app.session.quickDraft = quickDraft
		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.isRunning }
		#expect(app.session.isQuickMeasuring)

		await waitUntil { !app.session.isRunning }
		#expect(!app.session.isQuickMeasuring)
	}

	@Test("A refused quick start is no longer measuring")
	func refusedQuickStartIsNotMeasuring() async {
		let app = TestApp()
		app.api.enqueueCreate(.rateLimited())
		app.session.quickDraft = quickDraft

		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.failure(from: .quickMeasure) != nil && !app.session.isStarting(from: .quickMeasure) }
		#expect(!app.session.isQuickMeasuring)
	}

	// MARK: - Run button phases

	@Test("While the quick measure's measurement is created the panel is starting, New Measurement idle")
	func phaseStartingForQuick() {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 5))
		app.api.enqueuePolls("m1", SessionFixtures.finished("m1", target: "globalping.io", type: .dns))
		app.session.quickDraft = quickDraft

		app.session.start(from: .quickMeasure)

		#expect(app.session.runPhase(for: .quickMeasure) == .starting)
		#expect(app.session.runPhase(for: .composer) == .idle)
	}

	@Test("While a quick run comes in, both the panel and New Measurement are running")
	func phaseRunningForQuickRun() async {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 5))
		SessionFixtures.enqueueSlowPolls(app.api, "m1", target: "globalping.io")
		app.session.quickDraft = quickDraft
		app.session.start(from: .quickMeasure)

		await waitUntil { app.session.isRunning }

		#expect(app.session.runPhase(for: .quickMeasure) == .running)
		#expect(app.session.runPhase(for: .composer) == .running)

		app.session.stop()
	}

	@Test("While a composer run comes in after a quick run, the panel is idle")
	func phaseIdleForPanelDuringComposerRun() async throws {
		let app = TestApp()
		_ = try await SessionFixtures.runToEnd(app, draft: quickDraft, id: "m1", from: .quickMeasure)
		app.api.enqueueCreate(.created(id: "m2", probesCount: 3))
		SessionFixtures.enqueueSlowPolls(app.api, "m2")
		app.session.draft = SessionFixtures.draft()
		app.session.start(from: .composer)

		await waitUntil { app.session.isRunning }

		#expect(app.session.runPhase(for: .composer) == .running)
		#expect(app.session.runPhase(for: .quickMeasure) == .idle)

		app.session.stop()
	}
}
