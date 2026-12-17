import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule runner: packet loss alerts")
@MainActor
struct ScheduleLossAlertTests {
	@Test("A run whose mean loss is above the threshold starts alerting and notifies about that run")
	func lossAboveThresholdAlerts() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(lossAbove: 10))

		await app.runNext(schedule, "m1", [.ping(20, drop: 2)])

		#expect(schedule.alerting == [.loss])
		let note = try #require(app.takeNotes().first)
		#expect(note.target == .run(try #require(schedule.lastRunID)))
		#expect(app.notes.isEmpty)
	}

	@Test("Loss equal to the threshold is not above it")
	func lossAtThresholdDoesNotAlert() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(lossAbove: 25))

		await app.runNext(schedule, "m1", [.ping(20, drop: 1)])

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}

	@Test("Loss is the mean over the probes")
	func lossIsTheMeanOverProbes() async throws {
		let app = TestApp()
		let alerting = app.addSchedule(ScheduleDrafts.ping("a.example"), rules: ScheduleAlertRules(lossAbove: 10))
		// A second later, so it runs second, on the second scripted measurement.
		app.clock.advance(by: 1)
		let fine = app.addSchedule(ScheduleDrafts.ping("b.example"), rules: ScheduleAlertRules(lossAbove: 15))

		// 0 % and 25 %: a mean of 12.5 %.
		app.script("a1", target: "a.example", [.ping(20), .ping(20, drop: 1)])
		app.script("b1", target: "b.example", [.ping(20), .ping(20, drop: 1)])
		await app.runDue()

		#expect(alerting.alerting == [.loss])
		#expect(fine.alerting.isEmpty)
	}

	@Test("A schedule that stays above the threshold notifies only once, and once more when it clears")
	func lossNotifiesOnlyOnTransitions() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(lossAbove: 10))

		await app.runNext(schedule, "m1", [.ping(20, drop: 2)])
		#expect(app.takeNotes().count == 1)

		await app.runNext(schedule, "m2", [.ping(20, drop: 3)])
		#expect(schedule.alerting == [.loss])
		#expect(app.takeNotes().isEmpty)

		await app.runNext(schedule, "m3", [.ping(20)])
		#expect(schedule.alerting.isEmpty)
		let cleared = app.takeNotes()
		#expect(cleared.count == 1)
		#expect(cleared.first?.target == .run(try #require(schedule.lastRunID)))
	}

	@Test("MTR runs alert on the loss at the target")
	func mtrLossAlerts() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.mtr(), rules: ScheduleAlertRules(lossAbove: 10))

		await app.runNext(schedule, "m1", type: .mtr, [.mtr(avg: 20, loss: 50, total: 4)])
		#expect(schedule.alerting == [.loss])

		await app.runNext(schedule, "m2", type: .mtr, [.mtr(avg: 20, loss: 0, total: 4)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.count == 2)
	}

	@Test("The loss rule does not apply to HTTP")
	func lossDoesNotApplyToHTTP() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.http(), rules: ScheduleAlertRules(lossAbove: 0))

		await app.runNext(schedule, "m1", type: .http, [.http(statusCode: 200)])

		#expect(schedule.alerting.isEmpty)
	}
}

@Suite("Schedule runner: latency alerts")
@MainActor
struct ScheduleLatencyAlertTests {
	@Test("The median scope alerts only when the median latency is above the threshold")
	func medianScope() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(latencyAbove: 100, latencyScope: .median)
		let fine = app.addSchedule(ScheduleDrafts.ping("a.example"), rules: rules)
		// A second later, so it runs second, on the second scripted measurement.
		app.clock.advance(by: 1)
		let alerting = app.addSchedule(ScheduleDrafts.ping("b.example"), rules: rules)

		app.script("a1", target: "a.example", [.ping(10), .ping(20), .ping(300)])
		app.script("b1", target: "b.example", [.ping(150), .ping(200), .ping(20)])
		await app.runDue()

		#expect(fine.alerting.isEmpty)
		#expect(alerting.alerting == [.latency])
	}

	@Test("The any-probe scope alerts when one probe's latency is above the threshold")
	func anyProbeScope() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100, latencyScope: .anyProbe))

		await app.runNext(schedule, "m1", [.ping(10), .ping(20), .ping(300)])
		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().count == 1)

		await app.runNext(schedule, "m2", [.ping(10), .ping(20), .ping(30)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().count == 1)
	}

	@Test("Latency equal to the threshold is not above it")
	func latencyAtThresholdDoesNotAlert() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100, latencyScope: .anyProbe))

		await app.runNext(schedule, "m1", [.ping(100), .ping(50)])

		#expect(schedule.alerting.isEmpty)
	}

	@Test("A ping that lost every packet has no latency, so the latency alert stays as it was")
	func pingWithoutLatencyKeepsTheVerdict() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100))

		await app.runNext(schedule, "m1", [.ping(300)])
		#expect(schedule.alerting == [.latency])
		_ = app.takeNotes()

		await app.runNext(schedule, "m2", [.ping(0, drop: 4)])
		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().isEmpty)
	}

	@Test("A run in which every probe failed keeps the latency verdict of the run before")
	func everyProbeFailedKeepsTheVerdict() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100))

		await app.runNext(schedule, "m1", [.ping(300), .ping(250)])
		_ = app.takeNotes()

		await app.runNext(schedule, "m2", [.failed(), .failed()])
		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().isEmpty)

		await app.runNext(schedule, "m3", [.ping(20), .ping(30)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().count == 1)
	}

	@Test("A run without latency after a fine run does not start alerting")
	func runWithoutSamplesAfterFineStaysFine() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100))

		await app.runNext(schedule, "m1", [.ping(20)])
		await app.runNext(schedule, "m2", [.failed()])

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}
}

@Suite("Schedule runner: HTTP status alerts")
@MainActor
struct ScheduleHTTPStatusAlertTests {
	@Test("A status outside 200–299 on any probe alerts", arguments: [301, 404, 500])
	func statusOutsideTheRangeAlerts(_ status: Int) async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.http(), rules: ScheduleAlertRules(httpStatusNotOK: true))

		await app.runNext(schedule, "m1", type: .http, [.http(statusCode: 200), .http(statusCode: status)])

		#expect(schedule.alerting == [.httpStatus])
		#expect(app.notes.count == 1)
	}

	@Test("Statuses within 200–299 on every probe clear the alert")
	func successStatusesClear() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.http(), rules: ScheduleAlertRules(httpStatusNotOK: true))

		await app.runNext(schedule, "m1", type: .http, [.http(statusCode: 503)])
		await app.runNext(schedule, "m2", type: .http, [.http(statusCode: 200), .http(statusCode: 204), .http(statusCode: 299)])

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.count == 2)
	}

	@Test("An HTTP run in which every probe failed keeps the status verdict")
	func failedProbesKeepTheVerdict() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.http(), rules: ScheduleAlertRules(httpStatusNotOK: true))

		await app.runNext(schedule, "m1", type: .http, [.http(statusCode: 500)])
		await app.runNext(schedule, "m2", type: .http, [.failed("connect ECONNREFUSED")])

		#expect(schedule.alerting == [.httpStatus])
		#expect(app.notes.count == 1)
	}
}

@Suite("Schedule runner: failed runs")
@MainActor
struct ScheduleFailedRunAlertTests {
	@Test("A run the API refuses for a reason retrying can't help is a failed run, recorded on the schedule")
	func refusedCreationFails() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.error(status: 403, type: "forbidden", message: "Forbidden."))

		await app.runDue()

		#expect(schedule.alerting == [.runFailed])
		#expect(schedule.lastFailure?.isEmpty == false)
		#expect(schedule.isEnabled)
		#expect(app.notes.count == 1)
	}

	@Test("A run whose measurement could not be followed to its end is a failed run")
	func pollFailureFails() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.created(id: "m1"))
		app.api.enqueuePolls("m1", .notFound)

		await app.runDue()

		#expect(schedule.alerting == [.runFailed])
		#expect(schedule.lastFailure?.isEmpty == false)
		#expect(app.notes.count == 1)
	}

	@Test("A run in which a probe failed is a failed run, though it was followed to its end")
	func failedProbeFails() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(runFailed: true))

		await app.runNext(schedule, "m1", [.ping(20), .failed()])

		#expect(schedule.alerting == [.runFailed])
		#expect(schedule.lastFailure == nil)
		#expect(app.notes.count == 1)
	}

	@Test("A run in which a probe was offline is a failed run")
	func offlineProbeFails() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(runFailed: true))

		await app.runNext(schedule, "m1", [.ping(20), .offline])

		#expect(schedule.alerting == [.runFailed])
	}

	@Test("A run that succeeds after a failed one clears the failure and the alert")
	func successClearsTheFailure() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(runFailed: true))
		app.api.enqueueCreate(.error(status: 403, type: "forbidden", message: "Forbidden."))
		await app.runDue()
		_ = app.takeNotes()

		await app.runNext(schedule, "m1", [.ping(20)])

		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastFailure == nil)
		#expect(app.takeNotes().count == 1)
	}

	@Test("A failed run is recorded on the schedule even without the failed-run rule, and does not alert")
	func failureWithoutTheRuleDoesNotAlert() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())
		app.api.enqueueCreate(.error(status: 403, type: "forbidden", message: "Forbidden."))

		await app.runDue()

		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastFailure?.isEmpty == false)
		#expect(app.notes.isEmpty)
	}

	@Test("A run that measured nothing keeps the other alerts as the last measuring run left them")
	func failedRunKeepsTheOtherAlerts() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(lossAbove: 10, runFailed: true)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: rules)
		await app.runNext(schedule, "m1", [.ping(20, drop: 2)])
		#expect(app.takeNotes().count == 1)

		app.clock.advance(minutes: 15)
		app.api.enqueueCreate(.error(status: 403, type: "forbidden", message: "Forbidden."))
		await app.runDue()

		#expect(schedule.alerting == [.loss, .runFailed])
		#expect(app.takeNotes().isEmpty)

		await app.runNext(schedule, "m2", [.ping(20)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().count == 1)
	}

	@Test("A run that measured nothing never reads as back to normal, without the failed-run rule either")
	func failedRunNeverClears() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100))
		await app.runNext(schedule, "m1", [.ping(300)])
		_ = app.takeNotes()

		app.clock.advance(minutes: 15)
		app.api.enqueueCreate(.created(id: "m2"))
		app.api.enqueuePolls("m2", .notFound)
		await app.runDue()

		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().isEmpty)
	}
}

@Suite("Schedule runner: notifications")
@MainActor
struct ScheduleAlertNotificationTests {
	@Test("A schedule that keeps alerting on other conditions is not notified again")
	func changingConditionsWhileAlertingDoesNotNotify() async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(lossAbove: 10, latencyAbove: 100)
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: rules)

		await app.runNext(schedule, "m1", [.ping(20, drop: 2)])
		#expect(schedule.alerting == [.loss])
		#expect(app.takeNotes().count == 1)

		await app.runNext(schedule, "m2", [.ping(300)])
		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().isEmpty)

		await app.runNext(schedule, "m3", [.ping(300, drop: 2)])
		#expect(schedule.alerting == [.loss, .latency])
		#expect(app.takeNotes().isEmpty)
	}

	@Test("A schedule that stays fine is never notified")
	func fineRunsDoNotNotify() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(lossAbove: 10, latencyAbove: 100, runFailed: true))

		await app.runNext(schedule, "m1", [.ping(20)])
		await app.runNext(schedule, "m2", [.ping(30)])

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}

	@Test("Each notification opens the run it is about")
	func notificationsOpenTheirRun() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), rules: ScheduleAlertRules(latencyAbove: 100))

		await app.runNext(schedule, "m1", [.ping(300)])
		let started = try #require(schedule.lastRunID)
		await app.runNext(schedule, "m2", [.ping(20)])
		let cleared = try #require(schedule.lastRunID)

		#expect(started != cleared)
		#expect(app.notes.map(\.target) == [.run(started), .run(cleared)])
	}
}
