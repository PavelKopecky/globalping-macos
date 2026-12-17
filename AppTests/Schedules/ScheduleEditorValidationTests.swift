import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule editor validation")
@MainActor
struct ScheduleEditorValidationTests {
	private func issues(interval: Int? = nil, loss: Int? = nil, latency: Int? = nil) -> [ScheduleEditor.Setting: String] {
		ScheduleEditor.settingIssues(customInterval: interval, lossThreshold: loss, latencyThreshold: latency)
	}

	@Test("Settings not in use are never refused")
	func settingsNotInUse() {
		#expect(issues().isEmpty)
	}

	@Test("A loss threshold from 0 to 99 % is accepted", arguments: [0, 1, 50, 99])
	func lossInRange(_ loss: Int) {
		#expect(issues(loss: loss).isEmpty)
	}

	@Test("A loss threshold above 99 % is refused with a message", arguments: [100, 150, Int.max])
	func lossAboveRange(_ loss: Int) {
		let found = issues(loss: loss)

		#expect(Set(found.keys) == [.lossThreshold])
		#expect(found[.lossThreshold]?.isEmpty == false)
	}

	@Test("A negative loss threshold is refused")
	func lossBelowRange() {
		#expect(issues(loss: -1)[.lossThreshold]?.isEmpty == false)
	}

	@Test("A latency threshold from 1 to 60,000 ms is accepted", arguments: [1, 200, 60_000])
	func latencyInRange(_ latency: Int) {
		#expect(issues(latency: latency).isEmpty)
	}

	@Test("A latency threshold below 1 ms or above 60,000 ms is refused with a message", arguments: [0, -5, 60_001])
	func latencyOutOfRange(_ latency: Int) {
		let found = issues(latency: latency)

		#expect(found.count == 1)
		#expect(found[.latencyThreshold]?.isEmpty == false)
	}

	@Test("A custom interval from 5 minutes to 24 hours is accepted", arguments: [5, 7, 90, 1440])
	func intervalInRange(_ minutes: Int) {
		#expect(issues(interval: minutes).isEmpty)
	}

	@Test("A custom interval outside 5 minutes to 24 hours is refused with a message", arguments: [0, 4, 1441, 100_000])
	func intervalOutOfRange(_ minutes: Int) {
		let found = issues(interval: minutes)

		#expect(found.count == 1)
		#expect(found[.interval]?.isEmpty == false)
	}

	@Test("Every setting out of range has its own message")
	func everySettingIsReported() {
		let found = issues(interval: 2, loss: 100, latency: 0)

		#expect(Set(found.keys) == Set(ScheduleEditor.Setting.allCases))
		#expect(found.values.allSatisfy { !$0.isEmpty })
	}

	@Test("The editor's settings are in the order it shows them")
	func settingOrder() {
		#expect(ScheduleEditor.Setting.allCases == [.interval, .lossThreshold, .latencyThreshold])
	}
}
