import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule runner: comparisons")
@MainActor
struct ScheduleRunnerComparisonTests {
	private let comparison = ScheduleDrafts.ping("a.example, b.example")

	/// Runs the schedule's next comparison run: the first target answers `first`; the second answers `second`, or
	/// its creation is answered `secondRefusal`.
	private func runComparison(
		_ app: TestApp,
		_ schedule: Schedule,
		_ ids: (String, String),
		first: [MeasurementJSON.Result],
		second: [MeasurementJSON.Result] = [],
		secondRefusal: FakeAPI.Reply? = nil
	) async {
		if let due = schedule.nextDueAt, due > app.clock.now {
			app.clock.now = due
		}

		app.script(ids.0, target: "a.example", first)

		if let secondRefusal {
			app.api.enqueueCreate(secondRefusal)
		} else {
			app.script(ids.1, target: "b.example", second)
		}

		await app.runDue()
	}

	@Test("The second target is measured on the first target's probes, and the run records both measurements")
	func secondTargetRunsOnTheFirstsProbes() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(comparison, every: 15)

		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(20)], second: [.ping(30)])

		let requests = app.api.createdRequests
		#expect(requests.map(\.target) == ["a.example", "b.example"])
		#expect(requests.first?.locations?.reusedMeasurementID == nil)
		#expect(requests.last?.locations == .previousMeasurement(id: "m1"))
		#expect(Set(app.api.polledIDs) == ["m1", "m2"])

		let record = try #require(app.lastRun(of: schedule))
		#expect(record.measurementIDs == ["m1", "m2"])
		#expect(record.status == .finished)
	}

	@Test("A comparison that reuses probes runs its first target on the anchor and its second on the first's probes")
	func reusedProbesComparison() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(comparison, every: 15, reusesProbes: true)
		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(20)], second: [.ping(30)])
		#expect(schedule.anchorMeasurementID == "m1")

		await runComparison(app, schedule, ("m3", "m4"), first: [.ping(20)], second: [.ping(30)])

		#expect(app.createdLocations[2] == .previousMeasurement(id: "m1"))
		#expect(app.createdLocations[3] == .previousMeasurement(id: "m3"))
		#expect(app.lastRun(of: schedule)?.measurementIDs == ["m3", "m4"])
	}

	@Test("A comparison alerts when either target breaches a rule, and clears when neither does")
	func eitherTargetBreaches() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(comparison, every: 15, rules: ScheduleAlertRules(latencyAbove: 100))

		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(20), .ping(20)], second: [.ping(300), .ping(300)])
		#expect(schedule.alerting == [.latency])

		await runComparison(app, schedule, ("m3", "m4"), first: [.ping(20), .ping(20)], second: [.ping(30), .ping(30)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.count == 2)
	}

	@Test("A comparison whose second target could not be created keeps an alert the first target alone can't clear")
	func missingSecondTargetKeepsTheAlert() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(comparison, every: 15, rules: ScheduleAlertRules(latencyAbove: 100))
		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(300)], second: [.ping(300)])
		#expect(app.takeNotes().count == 1)

		await runComparison(
			app, schedule, ("m3", "m4"),
			first: [.ping(20)],
			secondRefusal: .error(status: 403, type: "forbidden", message: "Forbidden.")
		)

		#expect(schedule.alerting == [.latency])
		#expect(app.takeNotes().isEmpty)

		await runComparison(app, schedule, ("m5", "m6"), first: [.ping(20)], second: [.ping(20)])
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().count == 1)
	}

	@Test("A comparison whose second target could not be created still alerts when the first target breaches a rule")
	func missingSecondTargetStillAlertsOnTheFirst() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(comparison, every: 15, rules: ScheduleAlertRules(lossAbove: 10))
		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(20)], second: [.ping(20)])

		await runComparison(
			app, schedule, ("m3", "m4"),
			first: [.ping(20, drop: 2)],
			secondRefusal: .error(status: 403, type: "forbidden", message: "Forbidden.")
		)

		#expect(schedule.alerting == [.loss])
		#expect(app.notes.count == 1)
	}

	@Test(
		"An outage on the compared second target does not alert",
		arguments: [FakeAPI.Reply.failure(.notConnectedToInternet), FakeAPI.Reply.serverError(503)]
	)
	func outageOnSecondTargetDoesNotAlert(_ outage: FakeAPI.Reply) async throws {
		let app = TestApp()
		let rules = ScheduleAlertRules(lossAbove: 10, latencyAbove: 100, runFailed: true)
		let schedule = app.addSchedule(comparison, every: 15, rules: rules)

		await runComparison(app, schedule, ("m1", "m2"), first: [.ping(20)], secondRefusal: outage)

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
		#expect(schedule.isEnabled)
	}
}
