import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

private let start = TestClock.start

@Suite("Schedule runner: refusals that pause")
@MainActor
struct ScheduleRunnerPauseTests {
	nonisolated static let refusals: [FakeAPI.Reply] = [
		.rateLimited(),
		.insufficientCredits(),
		.validation(["limit": "\"limit\" must be less than or equal to 50"]),
	]

	@Test("The hourly limit, running out of credits or settings no longer valid pause the schedule with a reason and a notification", arguments: refusals)
	func refusalPausesTheSchedule(_ refusal: FakeAPI.Reply) async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), name: "Office ping", every: 15)
		app.api.enqueueCreate(refusal)

		await app.runDue()

		#expect(!schedule.isEnabled)
		#expect(schedule.pausedReason?.isEmpty == false)
		#expect(schedule.nextDueAt == nil)

		let note = try #require(app.notes.first)
		#expect(app.notes.count == 1)
		#expect((note.title + " " + note.body).contains("Office ping"))
	}

	@Test("A schedule the app paused does not run again by itself", arguments: refusals)
	func pausedByTheAppStaysPaused(_ refusal: FakeAPI.Reply) async throws {
		let app = TestApp()
		app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.api.enqueueCreate(refusal)
		await app.runDue()

		app.clock.advance(minutes: 120)
		app.script("m1", [.ping(20)])
		await app.runDue()

		#expect(app.api.createdRequests.count == 1)
		#expect(app.notes.count == 1)
	}

	@Test("Editing a schedule the app paused resumes it", arguments: refusals)
	func editingResumes(_ refusal: FakeAPI.Reply) async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.api.enqueueCreate(refusal)
		await app.runDue()

		app.clock.advance(minutes: 5)
		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping(limit: 2),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: ScheduleAlertRules(),
			now: app.clock.now
		)
		app.history.save()
		#expect(schedule.isEnabled)
		#expect(schedule.pausedReason == nil)

		// Resumed, it runs when due: one interval after the refused run, or now if that is past.
		app.clock.now = max(app.clock.now, try #require(schedule.nextDueAt))
		app.script("m1", [.ping(20)])
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
		#expect(app.lastRun(of: schedule)?.status == .finished)
	}
}

@Suite("Schedule runner: outages")
@MainActor
struct ScheduleRunnerOutageTests {
	@Test("A run that can't reach the API is tried again a minute later, without alerting")
	func unreachableIsRetriedAMinuteLater() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.failure(.notConnectedToInternet))

		await app.runDue()

		#expect(schedule.alerting.isEmpty)
		#expect(schedule.isEnabled)
		#expect(app.notes.isEmpty)

		app.script("m1", [.ping(20)])
		app.clock.advance(by: 30)
		await app.runDue()
		#expect(app.api.createdRequests.count == 1)

		app.clock.advance(by: 30)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
		#expect(app.lastRun(of: schedule)?.status == .finished)
		#expect(app.notes.isEmpty)
	}

	@Test("While a run can't reach the API, the other schedules wait with it")
	func unreachableHoldsTheOthers() async throws {
		let app = TestApp()
		let first = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15)
		app.clock.advance(by: 1)
		let second = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 15)
		app.api.enqueueCreate(.failure(.notConnectedToInternet))

		await app.runDue()

		#expect(app.api.createdRequests.map(\.target) == ["a.example"])
		#expect(second.lastRunAt == nil)

		app.clock.advance(by: 60)
		app.script("a1", target: "a.example", [.ping(20)])
		app.script("b1", target: "b.example", [.ping(20)])
		await app.runDue()

		#expect(app.api.createdRequests.map(\.target) == ["a.example", "a.example", "b.example"])
		#expect(first.lastRunAt == app.clock.now)
		#expect(second.lastRunAt == app.clock.now)
	}

	@Test("A server error retries only that schedule a minute later, and the others keep their turn")
	func serverErrorRetriesOnlyThatSchedule() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(runFailed: true)
		let first = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15, rules: rules)
		app.clock.advance(by: 1)
		let second = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 15)
		app.api.enqueueCreate(.serverError(503))
		app.script("b1", target: "b.example", [.ping(20)])

		await app.runDue()

		#expect(app.api.createdRequests.map(\.target) == ["a.example", "b.example"])
		#expect(second.lastRunAt == app.clock.now)
		#expect(first.alerting.isEmpty)
		#expect(first.isEnabled)
		#expect(app.notes.isEmpty)

		app.script("a1", target: "a.example", [.ping(20)])
		app.clock.advance(by: 30)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)

		app.clock.advance(by: 30)
		await app.runDue()
		#expect(app.api.createdRequests.map(\.target) == ["a.example", "b.example", "a.example"])
		#expect(app.lastRun(of: first)?.status == .finished)
		#expect(app.notes.isEmpty)
	}
}

@Suite("Schedule runner: polling retries")
@MainActor
struct ScheduleRunnerPollRetryTests {
	/// A runner on `app`'s history and service whose waits are recorded.
	private func runner(for app: TestApp, sleep: RecordingSleep) -> ScheduleRunner {
		let clock = app.clock

		return ScheduleRunner(
			history: app.history,
			service: app.service,
			notifier: ScheduleNotifier { _ in },
			now: { clock.now },
			sleep: sleep.sleep
		)
	}

	private func runDue(_ runner: ScheduleRunner) async {
		runner.update()

		while let run = runner.runInProgress {
			await run.value
		}
	}

	@Test("A poll that keeps losing its connection is retried four times, 15 seconds apart, before the run counts as failed")
	func lostConnectionIsRetriedBeforeFailing() async throws {
		let app = TestApp()
		let sleep = RecordingSleep()
		let runner = runner(for: app, sleep: sleep)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.created(id: "m1"))
		app.api.enqueuePolls("m1", .failure(.networkConnectionLost))

		await runDue(runner)

		#expect(sleep.recorded.filter { $0 == .seconds(15) }.count == 4)
		#expect(schedule.alerting == [.runFailed])
		#expect(schedule.lastFailure?.isEmpty == false)
	}

	@Test("A run whose polls lose their connection for a while still finishes")
	func lostConnectionRecovers() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.created(id: "m1"))

		for _ in 0..<10 {
			app.api.enqueuePolls("m1", .failure(.networkConnectionLost))
		}

		app.api.enqueuePolls("m1", .measurement(MeasurementJSON.measurement(id: "m1", results: [.ping(avg: 20)])))

		await app.runDue()

		#expect(app.lastRun(of: schedule)?.status == .finished)
		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastFailure == nil)
	}

	@Test("A run whose polls meet server errors for a while still finishes")
	func serverErrorsWhilePollingRecover() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.created(id: "m1"))

		for _ in 0..<6 {
			app.api.enqueuePolls("m1", .serverError(502))
		}

		app.api.enqueuePolls("m1", .measurement(MeasurementJSON.measurement(id: "m1", results: [.ping(avg: 20)])))

		await app.runDue()

		#expect(app.lastRun(of: schedule)?.status == .finished)
		#expect(schedule.alerting.isEmpty)
	}

	@Test("A measurement the API no longer has is not polled again")
	func notFoundIsNotRetried() async throws {
		let app = TestApp()
		let sleep = RecordingSleep()
		let runner = runner(for: app, sleep: sleep)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.created(id: "m1"))
		app.api.enqueuePolls("m1", .notFound)

		await runDue(runner)

		#expect(app.api.polledIDs == ["m1"])
		#expect(schedule.alerting == [.runFailed])
	}
}

@Suite("Schedule runner: changes during a run")
@MainActor
struct ScheduleRunnerChangeDuringRunTests {
	@Test("A schedule edited while its run is in progress ignores that run's verdict")
	func editDuringRunIgnoresTheVerdict() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(latencyAbove: 100, runFailed: true)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: rules)
		app.script("m1", [.ping(300), .failed()], inProgressPolls: 30)
		await app.startRunAndWaitForPolling(of: schedule, measurementID: "m1")

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping("example.org"),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: rules,
			now: app.clock.now
		)
		app.history.save()
		app.runner.update()
		await app.runnerIdle()

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
		#expect(app.runs(of: schedule).count == 1)
	}

	@Test("A refusal of a schedule's old settings that arrives after it was edited neither pauses it nor counts as a failed run")
	func refusalOfOldSettingsAfterAnEditIsIgnored() async throws {
		let app = TestApp()
		let gate = FakeAPI.Gate()
		let schedule = app.addSchedule(ScheduleDrafts.ping("old.example.com"), rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.held(gate, .validation(["target": "\"target\" does not match any of the allowed types"])))

		app.runner.update()
		await waitUntil { app.api.createdRequests.count == 1 }

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping("new.example.com"),
			interval: schedule.interval,
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: schedule.alertRules,
			now: app.clock.now
		)
		app.history.save()
		gate.open()
		await app.runnerIdle()

		#expect(schedule.isEnabled)
		#expect(schedule.pausedReason == nil)
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().isEmpty)
	}

	@Test("A refusal of the hourly limit still pauses a schedule edited while its run was being created")
	func hourlyLimitAfterAnEditStillPauses() async throws {
		let app = TestApp()
		let gate = FakeAPI.Gate()
		let schedule = app.addSchedule(ScheduleDrafts.ping("old.example.com"))
		app.api.enqueueCreate(.held(gate, .rateLimited()))

		app.runner.update()
		await waitUntil { app.api.createdRequests.count == 1 }

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping("new.example.com"),
			interval: schedule.interval,
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: schedule.alertRules,
			now: app.clock.now
		)
		app.history.save()
		gate.open()
		await app.runnerIdle()

		#expect(!schedule.isEnabled)
		#expect(schedule.pausedReason != nil)
	}

	@Test("A schedule edited while its run is in progress keeps its DNS baseline")
	func editDuringRunKeepsTheDNSBaseline() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(dnsAnswersChanged: true)
		let schedule = app.addSchedule(ScheduleDrafts.dns(), every: 15, reusesProbes: true, rules: rules)
		await app.runNext(schedule, "m1", type: .dns, [.dnsA("192.0.2.1"), .dnsA("192.0.2.1")])
		let baseline = schedule.lastDnsAnswers

		app.clock.now = try #require(schedule.nextDueAt)
		app.script("m2", type: .dns, [.dnsA("192.0.2.2"), .dnsA("192.0.2.2")], inProgressPolls: 30)
		await app.startRunAndWaitForPolling(of: schedule, measurementID: "m2")

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.dns("example.org"),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: true,
			anchorMeasurementID: schedule.anchorMeasurementID,
			alertRules: rules,
			now: app.clock.now
		)
		app.history.save()
		#expect(baseline != nil)
		let afterEdit = schedule.lastDnsAnswers
		app.runner.update()
		await app.runnerIdle()

		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastDnsAnswers == afterEdit)
		#expect(app.notes.isEmpty)
	}

	@Test("Deleting a schedule with its runs during a run ends the run without recording onto it")
	func deletingDuringRunWithoutRuns() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, rules: ScheduleAlertRules(latencyAbove: 100))
		app.script("m1", [.ping(300)], inProgressPolls: 30)
		await app.startRunAndWaitForPolling(of: schedule, measurementID: "m1")

		app.runner.delete(schedule, keepingRuns: false)
		await app.runnerIdle()

		#expect(app.schedules.isEmpty)
		#expect(app.records.isEmpty)
		#expect(app.runner.runningID == nil)
	}

	@Test("Deleting a schedule but keeping its runs during a run leaves them as schedule runs without a schedule")
	func deletingDuringRunKeepingRuns() async throws {
		let app = TestApp()
		let earlier = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		await app.runNext(earlier, "m1", [.ping(20)])

		app.clock.advance(minutes: 15)
		app.script("m2", [.ping(20)], inProgressPolls: 30)
		await app.startRunAndWaitForPolling(of: earlier, measurementID: "m2")

		app.runner.delete(earlier, keepingRuns: true)
		await app.runnerIdle()

		#expect(app.schedules.isEmpty)
		#expect(app.records.count >= 1)

		for record in app.records {
			#expect(record.isScheduled)
			#expect(record.schedule == nil)
		}
	}

	@Test("Other schedules keep running after one was deleted during its run")
	func othersRunAfterADeletion() async throws {
		let app = TestApp()
		let deleted = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15)
		app.clock.advance(by: 1)
		let other = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 15)
		app.script("a1", target: "a.example", [.ping(20)], inProgressPolls: 30)
		app.script("b1", target: "b.example", [.ping(20)])
		await app.startRunAndWaitForPolling(of: deleted, measurementID: "a1")

		app.runner.delete(deleted, keepingRuns: false)
		await app.runnerIdle()
		await waitUntil { other.lastRunAt != nil }
		await app.runnerIdle()

		#expect(app.lastRun(of: other)?.status == .finished)
		#expect(app.schedules.map(\.id) == [other.id])
	}
}

@Suite("Schedule runner: retention")
@MainActor
struct ScheduleRunnerRetentionTests {
	@Test("The runner trims schedule runs older than a week to their figures once a day while the app runs")
	func retentionIsAppliedDaily() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 1440)
		await app.runNext(schedule, "m1", [.ping(20), .ping(30)])
		let old = try #require(app.lastRun(of: schedule))
		#expect(old.results != nil)
		#expect(!old.isSummaryOnly)

		for (day, id) in zip(1...8, ["m2", "m3", "m4", "m5", "m6", "m7", "m8", "m9"]) {
			app.clock.now = start.addingTimeInterval(TimeInterval(day) * 86_400)
			await app.runNext(schedule, id, [.ping(20), .ping(30)])
		}

		await waitUntil { old.isSummaryOnly }
		#expect(old.results == nil)
		#expect(old.median != nil)

		let latest = try #require(app.lastRun(of: schedule))
		#expect(!latest.isSummaryOnly)
		#expect(latest.results != nil)
	}
}
