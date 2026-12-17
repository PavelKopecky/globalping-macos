import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

private let start = TestClock.start

private func minutes(_ value: Double) -> TimeInterval {
	value * 60
}

@Suite("Schedule settings")
@MainActor
struct ScheduleModelTests {
	@Test("Pausing by the user disables the schedule without a reason or a due time")
	func pauseByTheUser() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())

		schedule.pause()

		#expect(!schedule.isEnabled)
		#expect(schedule.nextDueAt == nil)
		#expect(schedule.pausedReason == nil)
		#expect(schedule.slot.nextDueAt == nil)
	}

	@Test("Pausing by the app keeps the reason")
	func pauseByTheApp() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())

		schedule.pause(reason: "This hour's tests are used up.")

		#expect(!schedule.isEnabled)
		#expect(schedule.nextDueAt == nil)
		#expect(schedule.pausedReason == "This hour's tests are used up.")
	}

	@Test("Resuming a schedule that never ran makes it due right away")
	func resumeNeverRun() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		schedule.pause(reason: "Paused.")

		schedule.resume(now: start.addingTimeInterval(minutes(10)))

		#expect(schedule.isEnabled)
		#expect(schedule.pausedReason == nil)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(10)))
	}

	@Test("Resuming within an interval of the last run waits one interval after it")
	func resumeWithinTheInterval() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		schedule.lastRunAt = start
		schedule.pause()

		schedule.resume(now: start.addingTimeInterval(minutes(10)))

		#expect(schedule.isEnabled)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(60)))
	}

	@Test("Resuming more than an interval after the last run makes it due right away")
	func resumeAfterTheInterval() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		schedule.lastRunAt = start
		schedule.pause()

		schedule.resume(now: start.addingTimeInterval(minutes(90)))

		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(90)))
	}

	@Test("Editing applies the name, measurement, interval, probes and rules")
	func applyEditSetsTheSettings() throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())
		let draft = ScheduleDrafts.http("example.org", limit: 7)
		let rules = ScheduleAlertRules(latencyAbove: 250, latencyScope: .anyProbe, httpStatusNotOK: true, runFailed: true)

		schedule.applyEdit(
			name: "Website",
			template: draft,
			interval: ScheduleInterval(minutes: 30),
			reusesProbes: true,
			anchorMeasurementID: "m0",
			alertRules: rules,
			now: start
		)

		#expect(schedule.name == "Website")
		#expect(schedule.template == draft)
		#expect(schedule.type == .http)
		#expect(schedule.interval == ScheduleInterval(minutes: 30))
		#expect(schedule.intervalMinutes == 30)
		#expect(schedule.reusesProbes)
		#expect(schedule.anchorMeasurementID == "m0")
		#expect(schedule.alertRules == rules)
	}

	@Test("The anchor and the DNS answers rule are kept only while the schedule reuses probes")
	func anchorAndDNSRuleNeedReusedProbes() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.dns())
		let rules = ScheduleAlertRules(dnsAnswersChanged: true, runFailed: true)

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.dns(),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: true,
			anchorMeasurementID: "m0",
			alertRules: rules,
			now: start
		)
		#expect(schedule.anchorMeasurementID == "m0")
		#expect(schedule.alertRules.dnsAnswersChanged)

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.dns(),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: false,
			anchorMeasurementID: "m0",
			alertRules: rules,
			now: start
		)
		#expect(schedule.anchorMeasurementID == nil)
		#expect(!schedule.alertRules.dnsAnswersChanged)
		#expect(schedule.alertRules.runFailed)
	}

	@Test("A new interval is counted from the last run")
	func newIntervalCountsFromTheLastRun() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 60)
		schedule.lastRunAt = start
		schedule.nextDueAt = start.addingTimeInterval(minutes(60))

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping(),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: ScheduleAlertRules(),
			now: start.addingTimeInterval(minutes(5))
		)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(15)))

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping(),
			interval: ScheduleInterval(minutes: 5),
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: ScheduleAlertRules(),
			now: start.addingTimeInterval(minutes(20))
		)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(20)))
	}

	@Test("Editing a schedule the app paused resumes it")
	func editingResumesAScheduleTheAppPaused() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15)
		schedule.pause(reason: "Over the probe limit.")

		schedule.applyEdit(
			name: "",
			template: ScheduleDrafts.ping(limit: 2),
			interval: ScheduleInterval(minutes: 15),
			reusesProbes: false,
			anchorMeasurementID: nil,
			alertRules: ScheduleAlertRules(),
			now: start.addingTimeInterval(minutes(1))
		)

		#expect(schedule.isEnabled)
		#expect(schedule.pausedReason == nil)
		#expect(schedule.nextDueAt == start.addingTimeInterval(minutes(1)))
	}

	@Test("The display name is the name, or the target without one")
	func displayName() {
		let app = TestApp()

		#expect(app.addSchedule(ScheduleDrafts.ping("example.com"), name: "Office").displayName == "Office")
		#expect(app.addSchedule(ScheduleDrafts.ping("example.com")).displayName.contains("example.com"))
	}

	@Test("A schedule whose measurement can't be read has no template and no cost")
	func unreadableTemplate() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())
		schedule.templateJSON = Data("not a draft".utf8)

		#expect(schedule.template == nil)
		#expect(schedule.cost == nil)
	}

	@Test("A schedule's cost is the tests of its measurement at its interval")
	func cost() throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping("a.example, b.example", limit: 4), every: 30)

		let cost = try #require(schedule.cost)
		#expect(cost.testsPerRun == 8)
		#expect(cost.interval == ScheduleInterval(minutes: 30))
		#expect(cost.testsPerHour == 16)
	}

	@Test(
		"Intervals read as a phrase",
		arguments: [(15, "Every 15 min"), (60, "Every hour"), (360, "Every 6 hours"), (90, "Every 90 min")]
	)
	func intervalTitle(_ minutes: Int, _ title: String) {
		#expect(ScheduleInterval(minutes: minutes).title == title)
	}

	@Test("The summary names the type, location, probes and interval")
	func summary() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(location: "Europe", limit: 3), every: 15)

		#expect(schedule.summary == "Ping · Europe · 3 probes · Every 15 min")
	}
}
