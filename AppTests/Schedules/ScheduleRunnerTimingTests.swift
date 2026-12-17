import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

private let start = TestClock.start

private func minutes(_ value: Double) -> TimeInterval {
	value * 60
}

@Suite("Schedule runner: timing")
@MainActor
struct ScheduleRunnerTimingTests {
	@Test("A new schedule runs right away and is next due one interval later")
	func newScheduleRunsRightAway() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])

		await app.runDue()

		#expect(app.api.createdRequests.count == 1)
		#expect(schedule.lastRunAt == start)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(15)))
	}

	@Test("A schedule's run is recorded in the history as a finished run of the schedule")
	func runIsRecordedForTheSchedule() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20), .ping(30)])

		await app.runDue()

		let record = try #require(app.lastRun(of: schedule))
		#expect(record.schedule?.id == schedule.id)
		#expect(record.isScheduled)
		#expect(record.status == .finished)
		#expect(record.measurementIDs == ["m1"])
		#expect(record.createdAt == start)
		#expect(app.runs(of: schedule).count == 1)
	}

	@Test("A schedule not yet due does not run until its due time")
	func notDueDoesNotRun() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 14)
		await app.runDue()
		#expect(app.api.createdRequests.count == 1)

		app.script("m2", [.ping(20)])
		app.clock.advance(minutes: 1)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
		#expect(schedule.lastRunAt == start.addingTimeInterval(minutes(15)))
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(30)))
	}

	@Test("A run that starts a little late keeps the schedule's grid")
	func lateRunKeepsTheGrid() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.script("m2", [.ping(20)])
		app.clock.advance(minutes: 18)
		await app.runDue()

		#expect(schedule.lastRunAt == start.addingTimeInterval(minutes(18)))
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(30)))
	}

	@Test("After the Mac slept through several due times the schedule runs once and skips the missed times")
	func missedTimesAreSkipped() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.script("m2", [.ping(20)])
		app.script("m3", [.ping(20)])
		app.clock.advance(minutes: 182)
		await app.runDue()

		#expect(app.api.createdRequests.count == 2)
		#expect(schedule.lastRunAt == start.addingTimeInterval(minutes(182)))
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(195)))

		// Nothing more is due at the same time: there is no backlog.
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
	}

	@Test("Several overdue schedules run one after another, the longest overdue first")
	func overdueSchedulesRunLongestOverdueFirst() async throws {
		let app = TestApp()
		let first = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 60)
		app.script("a1", target: "a.example", [.ping(20)])
		await app.runDue()

		// Added later than `first` was, but due before `first` is due again.
		app.clock.advance(minutes: 30)
		let second = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 60)

		app.clock.advance(minutes: 150)
		app.script("b1", target: "b.example", [.ping(20)])
		app.script("a2", target: "a.example", [.ping(20)])
		await app.runDue()

		#expect(app.api.createdRequests.map(\.target) == ["a.example", "b.example", "a.example"])
		#expect(first.lastRunAt == app.clock.now)
		#expect(second.lastRunAt == app.clock.now)
		#expect(app.runs(of: first).count == 2)
		#expect(app.runs(of: second).count == 1)
	}

	@Test("Run Now runs the schedule and starts its interval over from that run")
	func runNowStartsTheIntervalOver() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.script("m2", [.ping(20)])
		app.clock.advance(minutes: 20)
		app.runner.runNow(schedule)
		await waitUntil { app.api.createdRequests.count == 2 }
		await app.runnerIdle()

		#expect(schedule.lastRunAt == start.addingTimeInterval(minutes(20)))
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(80)))
		#expect(app.runs(of: schedule).count == 2)
	}

	@Test("Run Now during another schedule's run runs as soon as that run has ended")
	func runNowWaitsForTheRunInProgress() async throws {
		let app = TestApp()
		let waiting = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 60)
		app.script("b1", target: "b.example", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 1)
		let running = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 60)
		app.script("a1", target: "a.example", [.ping(20)], inProgressPolls: 20)
		app.script("b2", target: "b.example", [.ping(20)])
		await app.startRunAndWaitForPolling(of: running, measurementID: "a1")

		app.runner.runNow(waiting)
		await app.runnerIdle()
		await waitUntil { waiting.lastRunAt == app.clock.now }
		await app.runnerIdle()

		#expect(app.api.createdRequests.map(\.target) == ["b.example", "a.example", "b.example"])
		#expect(waiting.nextDueAt == app.clock.now.addingTimeInterval(minutes(60)))

		// The second run of `waiting` was created only after the last poll of the run in progress.
		let requests = app.api.log.requests
		let lastPollOfRunning = try #require(requests.lastIndex { $0.url?.path == "/v1/measurements/a1" })
		let creates = requests.indices.filter { requests[$0].httpMethod == "POST" }
		#expect(creates.count == 3)
		#expect(creates[2] > lastPollOfRunning)
	}

	@Test("A paused schedule has no due time and never runs")
	func pausedScheduleNeverRuns() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.runner.setEnabled(false, for: schedule)
		#expect(!schedule.isEnabled)
		#expect(schedule.nextDueAt == nil)
		#expect(schedule.pausedReason == nil)

		app.clock.advance(minutes: 120)
		await app.runDue()
		#expect(app.api.createdRequests.count == 1)
	}

	@Test("Resuming a schedule whose run is due runs it right away")
	func resumingWhenDueRunsRightAway() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 5)
		app.runner.setEnabled(false, for: schedule)
		app.clock.advance(minutes: 35)
		app.script("m2", [.ping(20)])
		app.runner.setEnabled(true, for: schedule)
		await app.runDue()

		#expect(schedule.isEnabled)
		#expect(app.api.createdRequests.count == 2)
		#expect(schedule.lastRunAt == start.addingTimeInterval(minutes(40)))
	}

	@Test("Resuming a schedule within an interval of its last run waits until one interval after it")
	func resumingEarlyWaitsForTheInterval() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 5)
		app.runner.setEnabled(false, for: schedule)
		app.clock.advance(minutes: 5)
		app.runner.setEnabled(true, for: schedule)
		await app.runDue()

		#expect(app.api.createdRequests.count == 1)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(60)))

		app.script("m2", [.ping(20)])
		app.clock.advance(minutes: 50)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
	}

	@Test("A due time far ahead after the clock was set back is brought to one interval from now")
	func clockSetBackIsClamped() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.now = start.addingTimeInterval(-minutes(120))
		await app.runDue()
		#expect(app.api.createdRequests.count == 1)
		#expect(schedule.nextDueAt == app.clock.now.addingTimeInterval(minutes(15)))

		app.script("m2", [.ping(20)])
		app.clock.advance(minutes: 15)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
	}
}

@Suite("Schedule runner: holds")
@MainActor
struct ScheduleRunnerHoldTests {
	@Test("Nothing runs while the Mac is offline, and the schedules run once it is back")
	func nothingRunsOffline() async throws {
		let app = TestApp(isOnline: false)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)

		await app.runDue()
		#expect(app.runner.hold == .network)
		#expect(app.api.createdRequests.isEmpty)
		#expect(schedule.lastRunAt == nil)

		app.service.isOnline = true
		app.script("m1", [.ping(20)])
		await app.runDue()
		#expect(app.runner.hold == nil)
		#expect(app.api.createdRequests.count == 1)
	}

	@Test("Nothing holds the schedules while the network state is not known yet")
	func unknownNetworkDoesNotHold() {
		let app = TestApp(isOnline: nil)

		#expect(app.runner.hold == nil)
	}

	@Test("A credential the API rejects holds every schedule, with one sign-in notification")
	func rejectedCredentialHoldsSchedules() async throws {
		let app = TestApp(credential: .apiToken("token"))
		let rules = ScheduleAlertRules(runFailed: true)
		let first = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15, rules: rules)
		let second = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 15, rules: rules)
		app.api.enqueueCreate(.unauthorized)

		await app.runDue()

		#expect(app.runner.hold == .signIn)
		#expect(app.api.createdRequests.count == 1)
		#expect(app.notes.count == 1)

		app.clock.advance(minutes: 20)
		await app.runDue()
		app.runner.update()
		await app.runnerIdle()

		#expect(app.api.createdRequests.count == 1)
		#expect(app.notes.count == 1)

		for schedule in [first, second] {
			#expect(schedule.isEnabled)
			#expect(schedule.pausedReason == nil)
			#expect(schedule.alerting.isEmpty)
		}
	}

	@Test("Signing out after the credential was rejected lets the schedules run again, without an account")
	func signingOutLiftsTheHold() async throws {
		let app = TestApp(credential: .apiToken("token"))
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		app.api.enqueueCreate(.unauthorized)
		await app.runDue()
		#expect(app.runner.hold == .signIn)

		try await app.account.signOut()
		app.script("m1", [.ping(20)])
		await app.runDue()

		#expect(app.runner.hold == nil)
		#expect(app.api.createdRequests.count == 2)
		#expect(app.lastRun(of: schedule)?.status == .finished)
		#expect(app.notes.count == 1)
	}

	@Test("A saved sign-in the keychain would not give holds every schedule, with one sign-in notification")
	func unreadableCredentialHoldsSchedules() async throws {
		let app = TestApp(storage: UnreadableCredentialStorage())
		app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15)
		app.addSchedule(ScheduleDrafts.ping("b.example"), every: 15)

		await app.runDue()
		app.clock.advance(minutes: 20)
		await app.runDue()

		#expect(app.runner.hold == .signIn)
		#expect(app.api.createdRequests.isEmpty)
		#expect(app.notes.count == 1)
	}

	@Test("After a wake, runs wait for the network to settle, then every overdue schedule runs once")
	func wakeWaitsThenRunsOverdueOnce() async throws {
		let app = TestApp()
		let first = app.addSchedule(ScheduleDrafts.ping("a.example"), every: 15)
		let second = app.addSchedule(ScheduleDrafts.ping("b.example"), every: 60)
		app.script("a1", target: "a.example", [.ping(20)])
		app.script("b1", target: "b.example", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 180)
		app.runner.didWake(now: app.clock.now)
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)

		app.clock.advance(by: 10)
		app.script("a2", target: "a.example", [.ping(20)])
		app.script("b2", target: "b.example", [.ping(20)])
		await app.runDue()

		#expect(app.api.createdRequests.count == 4)
		#expect(first.lastRunAt == app.clock.now)
		#expect(second.lastRunAt == app.clock.now)
		#expect(first.nextDueAt == start.addingTimeInterval(minutes(195)))
		#expect(second.nextDueAt == start.addingTimeInterval(minutes(240)))
	}
}
