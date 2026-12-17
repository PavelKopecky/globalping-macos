import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule cost")
struct ScheduleCostTests {
	@Test("A run uses one test per probe and target")
	func testsPerRunFromTheDraft() {
		let single = ScheduleCost(draft: MeasurementDraft(type: .ping, target: "example.com", limit: 10), interval: ScheduleInterval(minutes: 15))
		let comparison = ScheduleCost(draft: MeasurementDraft(type: .ping, target: "a.example, b.example", limit: 10), interval: ScheduleInterval(minutes: 15))

		#expect(single.testsPerRun == 10)
		#expect(comparison.testsPerRun == 20)
	}

	/// An interval in minutes, with the runs and the tests an hour and a day of 10 tests a run.
	private static let intervals: [(minutes: Int, runsPerHour: Double, perHour: Double, perDay: Double)] = [
		(minutes: 15, runsPerHour: 4, perHour: 40, perDay: 960),
		(minutes: 60, runsPerHour: 1, perHour: 10, perDay: 240),
		(minutes: 5, runsPerHour: 12, perHour: 120, perDay: 2880),
		(minutes: 1440, runsPerHour: 1.0 / 24, perHour: 10.0 / 24, perDay: 10),
		(minutes: 90, runsPerHour: 2.0 / 3, perHour: 20.0 / 3, perDay: 160),
	]

	@Test("Tests an hour and a day follow the interval", arguments: intervals.indices)
	func perHourAndDay(_ index: Int) {
		let expected = Self.intervals[index]
		let cost = ScheduleCost(testsPerRun: 10, interval: ScheduleInterval(minutes: expected.minutes))

		#expect(abs(cost.runsPerHour - expected.runsPerHour) < 1e-9)
		#expect(abs(cost.testsPerHour - expected.perHour) < 1e-9)
		#expect(abs(cost.testsPerDay - expected.perDay) < 1e-9)
	}

	@Test("Schedules within the hourly allowance are not over the limit")
	func withinTheAllowance() {
		let budget = ScheduleCost.Budget(testsPerHour: 400, testsPerRun: 10, hourlyLimit: 500)

		#expect(!budget.isOverLimit)
		#expect(budget.overflowPerHour == 0)
		#expect(budget.overflowPerDay == 0)
		#expect(budget.overflowPerRun == 0)
		#expect(abs(budget.shareOfLimit - 0.8) < 1e-9)
	}

	@Test("Schedules using more tests an hour than the allowance are over the limit by the difference")
	func overTheAllowanceAnHour() {
		let budget = ScheduleCost.Budget(testsPerHour: 600, testsPerRun: 10, hourlyLimit: 500)

		#expect(budget.isOverLimit)
		#expect(budget.overflowPerHour == 100)
		#expect(budget.overflowPerDay == 2400)
		#expect(budget.overflowPerRun == 0)
		#expect(abs(budget.shareOfLimit - 1.2) < 1e-9)
	}

	@Test("Exactly the hourly allowance is not over it")
	func exactlyTheAllowance() {
		let budget = ScheduleCost.Budget(testsPerHour: 500, testsPerRun: 500, hourlyLimit: 500)

		#expect(!budget.isOverLimit)
		#expect(budget.overflowPerRun == 0)
	}

	@Test("One run that needs more tests than the hourly allowance is over the limit, however rarely it runs")
	func oneRunOverTheAllowance() {
		// A daily run on 500 probes and two targets.
		let draft = MeasurementDraft(type: .ping, target: "a.example, b.example", limit: 500)
		let cost = ScheduleCost(draft: draft, interval: ScheduleInterval(minutes: 1440))
		let budget = cost.budget(withOthers: 0, hourlyLimit: 500)

		#expect(cost.testsPerRun == 1000)
		#expect(budget.testsPerHour < 500)
		#expect(budget.isOverLimit)
		#expect(budget.overflowPerRun == 500)
	}

	@Test("The budget adds the other schedules' tests an hour to this one's")
	func budgetWithOthers() {
		let cost = ScheduleCost(testsPerRun: 10, interval: ScheduleInterval(minutes: 15))
		let budget = cost.budget(withOthers: 220, hourlyLimit: 250)

		#expect(budget.testsPerHour == 260)
		#expect(budget.testsPerRun == 10)
		#expect(budget.hourlyLimit == 250)
		#expect(budget.isOverLimit)
		#expect(budget.overflowPerHour == 10)
	}

	/// A value, and how the readout shows it with `.` for the decimal separator, which follows the locale.
	private static let counts: [(value: Double, text: String)] = [
		(value: 0.4, text: "0.4"),
		(value: 2.5, text: "2.5"),
		(value: 40, text: "40"),
		(value: 41.7, text: "42"),
		(value: 960, text: "960"),
	]

	@Test("Counts are whole numbers, with one decimal below ten", arguments: counts.indices)
	@MainActor
	func readoutCount(_ index: Int) {
		let expected = Self.counts[index]
		let separator = Locale.current.decimalSeparator ?? "."

		#expect(ScheduleCostReadout.count(expected.value) == expected.text.replacingOccurrences(of: ".", with: separator))
	}
}
