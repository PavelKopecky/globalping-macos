import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

private let start = TestClock.start

@Suite("Schedule health")
@MainActor
struct ScheduleHealthTests {
	/// A schedule that has run once, fine.
	private func ranSchedule(_ app: TestApp, name: String = "") -> Schedule {
		let schedule = app.addSchedule(ScheduleDrafts.ping(), name: name, every: 15)
		schedule.lastRunAt = start
		schedule.lastRunID = UUID()
		schedule.nextDueAt = start.addingTimeInterval(15 * 60)

		return schedule
	}

	@Test("A schedule whose run is in progress is running")
	func running() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.alertingConditions = [ScheduleAlertCondition.latency.rawValue]

		#expect(ScheduleHealth(schedule, isRunning: true, hold: nil) == .running)
	}

	@Test("A schedule enabled that never ran is starting")
	func starting() {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping())

		#expect(ScheduleHealth(schedule, isRunning: false, hold: nil) == .starting)
	}

	@Test("A schedule whose latest run met no rule is normal and needs no attention")
	func normal() {
		let app = TestApp()
		let health = ScheduleHealth(ranSchedule(app), isRunning: false, hold: nil)

		#expect(health == .normal)
		#expect(!health.needsAttention)
	}

	@Test("A schedule whose latest run met rules is alerting on them and needs attention")
	func alerting() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.alertingConditions = [ScheduleAlertCondition.loss.rawValue, ScheduleAlertCondition.latency.rawValue]

		let health = ScheduleHealth(schedule, isRunning: false, hold: nil)
		#expect(health == .alerting([.loss, .latency]))
		#expect(health.needsAttention)
	}

	@Test("A schedule whose latest run failed shows the failure and needs attention")
	func failed() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.lastFailure = "The measurement could not be created."

		let health = ScheduleHealth(schedule, isRunning: false, hold: nil)
		#expect(health == .failed("The measurement could not be created."))
		#expect(health.needsAttention)
	}

	@Test("A schedule the user paused is paused without a reason and needs no attention")
	func pausedByTheUser() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.pause()

		let health = ScheduleHealth(schedule, isRunning: false, hold: nil)
		#expect(health == .paused(reason: nil))
		#expect(!health.needsAttention)
	}

	@Test("A schedule the app paused shows why and needs attention")
	func pausedByTheApp() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.pause(reason: "This hour's tests are used up.")

		let health = ScheduleHealth(schedule, isRunning: false, hold: nil)
		#expect(health == .paused(reason: "This hour's tests are used up."))
		#expect(health.needsAttention)
	}

	@Test("Enabled schedules wait for a sign-in or the network while the runner is held")
	func held() {
		let app = TestApp()
		let schedule = ranSchedule(app)

		#expect(ScheduleHealth(schedule, isRunning: false, hold: .signIn) == .waitingForSignIn)
		#expect(ScheduleHealth(schedule, isRunning: false, hold: .network) == .waitingForNetwork)
	}

	@Test("A paused schedule stays paused while the runner is held")
	func pausedWhileHeld() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.pause()

		#expect(ScheduleHealth(schedule, isRunning: false, hold: .network) == .paused(reason: nil))
	}

	/// The time until the next run is worded by the system in the user's locale (`in 4 min`, `in 4m`), so the tests
	/// check that it says four minutes from the time given, whatever the clock says.
	@Test("The next run reads as a time from now, or as due")
	func nextRunText() throws {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.nextDueAt = start.addingTimeInterval(4 * 60)
		let text = try #require(schedule.nextRunText(now: start))

		schedule.nextDueAt = start.addingTimeInterval(400 * 24 * 3600 + 4 * 60)
		let textAYearLater = schedule.nextRunText(now: start.addingTimeInterval(400 * 24 * 3600))

		schedule.nextDueAt = start.addingTimeInterval(3 * 3600)
		let textHoursAhead = schedule.nextRunText(now: start)

		#expect(text.contains("4"))
		#expect(text != "Due now")
		#expect(text == textAYearLater)
		#expect(text != textHoursAhead)

		schedule.nextDueAt = start.addingTimeInterval(4 * 60)
		#expect(schedule.nextRunText(now: start.addingTimeInterval(4 * 60)) == "Due now")
		#expect(schedule.nextRunText(now: start.addingTimeInterval(5 * 60)) == "Due now")
	}

	@Test("A paused schedule has no next run")
	func nextRunTextWhilePaused() {
		let app = TestApp()
		let schedule = ranSchedule(app)
		schedule.pause()

		#expect(schedule.nextRunText(now: start) == nil)
	}
}

@Suite("Schedules at a glance")
@MainActor
struct SchedulesGlanceTests {
	@Test("The overview counts the running schedules and says when the next is due")
	func overviewWhileRunning() {
		let glance = SchedulesGlance(count: 3, enabledCount: 3, nextRun: start.addingTimeInterval(4 * 60))
		let later = start.addingTimeInterval(400 * 24 * 3600)
		let glanceAYearLater = SchedulesGlance(count: 3, enabledCount: 3, nextRun: later.addingTimeInterval(4 * 60))
		let overview = glance.overview(now: start)

		// The time until the next run is the system's wording in the user's locale (`in 4 min`, `in 4m`).
		#expect(overview.hasPrefix("3 running · next "))
		#expect(overview.dropFirst("3 running · next ".count).contains("4"))
		#expect(overview == glanceAYearLater.overview(now: later))
	}

	@Test("The overview says when every schedule is paused")
	func overviewAllPaused() {
		let glance = SchedulesGlance(count: 2, enabledCount: 0)

		#expect(glance.overview(now: start) == "All 2 paused")
	}

	@Test("One schedule that needs attention is named with its state and can be opened directly")
	func oneNeedsAttention() {
		let id = UUID()
		let glance = SchedulesGlance(count: 2, enabledCount: 2, needingAttention: [.init(id: id, text: "Name: High latency")])

		#expect(glance.attention == "Name: High latency")
		#expect(glance.attentionID == id)
	}

	@Test("Several schedules that need attention are counted and none is opened directly")
	func severalNeedAttention() throws {
		let glance = SchedulesGlance(count: 3, enabledCount: 3, needingAttention: [
			.init(id: UUID(), text: "Name: High latency"),
			.init(id: UUID(), text: "Other: Run failed"),
		])

		let attention = try #require(glance.attention)
		#expect(attention.contains("2"))
		#expect(glance.attentionID == nil)
	}

	@Test("No schedule needing attention leaves the attention empty")
	func noneNeedsAttention() {
		let glance = SchedulesGlance(count: 1, enabledCount: 1)

		#expect(glance.attention == nil)
		#expect(glance.attentionID == nil)
	}

	@Test("The glance of the schedules counts them, takes the next due time and names the one alerting")
	func glanceOfSchedules() throws {
		let app = TestApp()
		let alerting = app.addSchedule(ScheduleDrafts.ping(), name: "Name", every: 15)
		alerting.lastRunAt = start
		alerting.lastRunID = UUID()
		alerting.nextDueAt = start.addingTimeInterval(10 * 60)
		alerting.alertingConditions = [ScheduleAlertCondition.latency.rawValue]

		let fine = app.addSchedule(ScheduleDrafts.ping(), name: "Fine", every: 15)
		fine.lastRunAt = start
		fine.lastRunID = UUID()
		fine.nextDueAt = start.addingTimeInterval(4 * 60)

		let paused = app.addSchedule(ScheduleDrafts.ping(), name: "Paused", every: 15)
		paused.pause()

		let glance = SchedulesGlance(app.schedules, runner: app.runner)

		#expect(glance.count == 3)
		#expect(glance.enabledCount == 2)
		#expect(glance.nextRun == start.addingTimeInterval(4 * 60))
		#expect(glance.needingAttention.map(\.id) == [alerting.id])
		#expect(glance.attention == "Name: High latency")
		#expect(glance.attentionID == alerting.id)
		#expect(!glance.isOffline)
	}

	@Test("A schedule the app paused needs attention, one the user paused does not")
	func pausedSchedulesInTheGlance() {
		let app = TestApp()
		let byApp = app.addSchedule(ScheduleDrafts.ping(), name: "By app")
		byApp.pause(reason: "This hour's tests are used up.")
		let byUser = app.addSchedule(ScheduleDrafts.ping(), name: "By user")
		byUser.pause()

		let glance = SchedulesGlance(app.schedules, runner: app.runner)

		#expect(glance.needingAttention.map(\.id) == [byApp.id])
		#expect(glance.enabledCount == 0)
	}

	@Test("The glance says when the schedules wait for the network")
	func offline() {
		let app = TestApp(isOnline: false)
		app.addSchedule(ScheduleDrafts.ping())

		#expect(SchedulesGlance(app.schedules, runner: app.runner).isOffline)
	}
}
