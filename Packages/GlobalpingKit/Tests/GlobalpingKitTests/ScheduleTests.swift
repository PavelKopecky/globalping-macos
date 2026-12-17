import Foundation
import Testing
@testable import GlobalpingKit

/// A fixed point in time; every test passes time explicitly.
private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func minutes(_ value: Double) -> TimeInterval {
	value * 60
}

@Suite("Schedule timing")
struct ScheduleTimingTests {
	private let fiveMinutes = ScheduleInterval(minutes: 5)
	private let hour = ScheduleInterval(minutes: 60)

	@Test func intervalHasAMinimumOfFiveMinutes() {
		#expect(ScheduleInterval(minutes: 1).minutes == 5)
		#expect(ScheduleInterval(minutes: 7).minutes == 7)
		#expect(ScheduleInterval.presets.map(\.minutes) == [5, 15, 30, 60, 360, 720, 1440])
		#expect(ScheduleInterval(minutes: 15).isPreset)
		#expect(!ScheduleInterval(minutes: 7).isPreset)
	}

	@Test func dueListsOverdueSchedulesOldestFirst() {
		let a = UUID()
		let b = UUID()
		let paused = UUID()
		let later = UUID()
		let slots = [
			ScheduleTiming.Slot(id: a, nextDueAt: start.addingTimeInterval(-minutes(1)), interval: fiveMinutes),
			ScheduleTiming.Slot(id: b, nextDueAt: start.addingTimeInterval(-minutes(3)), interval: fiveMinutes),
			ScheduleTiming.Slot(id: paused, nextDueAt: nil, interval: fiveMinutes),
			ScheduleTiming.Slot(id: later, nextDueAt: start.addingTimeInterval(minutes(2)), interval: fiveMinutes),
		]

		#expect(ScheduleTiming.due(slots, now: start) == [b, a])
		#expect(ScheduleTiming.nextWake(slots, now: start) == start.addingTimeInterval(minutes(2)))
	}

	@Test func aScheduleDueExactlyNowIsDue() {
		let id = UUID()
		let slots = [ScheduleTiming.Slot(id: id, nextDueAt: start, interval: hour)]

		#expect(ScheduleTiming.due(slots, now: start) == [id])
		#expect(ScheduleTiming.nextWake(slots, now: start) == nil)
	}

	@Test func aRunOnTimeKeepsTheGrid() {
		// Timers fire a little late; the next run stays on the grid rather than drifting.
		let next = ScheduleTiming.nextDue(after: start, interval: fiveMinutes, now: start.addingTimeInterval(2))

		#expect(next == start.addingTimeInterval(minutes(5)))
	}

	@Test func aLateRunCountsOnceAndNeverBackfills() {
		// The Mac slept for three hours through 36 due times of a five-minute schedule.
		let wake = start.addingTimeInterval(minutes(180) + 40)
		let id = UUID()
		let slots = [ScheduleTiming.Slot(id: id, nextDueAt: start, interval: fiveMinutes)]

		#expect(ScheduleTiming.due(slots, now: wake) == [id])

		let next = ScheduleTiming.nextDue(after: start, interval: fiveMinutes, now: wake)
		#expect(next == start.addingTimeInterval(minutes(185)))
		#expect(next > wake)

		// After the run, nothing more is due until the next grid time.
		let afterRun = [ScheduleTiming.Slot(id: id, nextDueAt: next, interval: fiveMinutes)]
		#expect(ScheduleTiming.due(afterRun, now: wake.addingTimeInterval(30)).isEmpty)
		#expect(ScheduleTiming.nextWake(afterRun, now: wake.addingTimeInterval(30)) == next)
	}

	@Test func aRunExactlyOneIntervalLateSkipsToTheFollowingTime() {
		let next = ScheduleTiming.nextDue(after: start, interval: hour, now: start.addingTimeInterval(minutes(60)))

		#expect(next == start.addingTimeInterval(minutes(120)))
	}

	@Test func aRunBeforeItsDueTimeGoesOneIntervalOn() {
		let next = ScheduleTiming.nextDue(after: start, interval: hour, now: start.addingTimeInterval(-10))

		#expect(next == start.addingTimeInterval(minutes(60)))
	}

	@Test func aNewScheduleRunsRightAway() {
		#expect(ScheduleTiming.dueWhenStarted(lastRunAt: nil, interval: hour, now: start) == start)
	}

	@Test func resumingOrEditingCountsFromTheLastRun() {
		let lastRun = start.addingTimeInterval(-minutes(20))

		#expect(ScheduleTiming.dueWhenStarted(lastRunAt: lastRun, interval: hour, now: start) == start.addingTimeInterval(minutes(40)))
		// Shortened below the time since the last run: due now, once.
		#expect(ScheduleTiming.dueWhenStarted(lastRunAt: lastRun, interval: fiveMinutes, now: start) == start)
	}

	@Test func aManualRunStartsTheIntervalOver() {
		#expect(ScheduleTiming.dueAfterManualRun(interval: hour, now: start) == start.addingTimeInterval(minutes(60)))
	}

	@Test func aDueTimeFarAheadAfterTheClockWasSetBackIsBroughtForward() {
		let id = UUID()
		// The schedule was due an hour from a clock that has since been set back a day.
		let clamped = ScheduleTiming.clampedDue(start.addingTimeInterval(minutes(60 * 25)), interval: hour, now: start)
		let slots = [ScheduleTiming.Slot(id: id, nextDueAt: clamped, interval: hour)]

		#expect(clamped == start.addingTimeInterval(minutes(60)))
		#expect(ScheduleTiming.nextWake(slots, now: start) == clamped)
		#expect(ScheduleTiming.due(slots, now: start.addingTimeInterval(minutes(60))) == [id])
		// A due time within one interval stays.
		#expect(ScheduleTiming.clampedDue(start.addingTimeInterval(minutes(30)), interval: hour, now: start) == start.addingTimeInterval(minutes(30)))
	}
}

@Suite("Schedule cost")
struct ScheduleCostTests {
	@Test func testsPerHourAndDay() {
		// Two targets on 3 probes every 5 minutes: 6 tests a run, 12 runs an hour.
		var draft = MeasurementDraft(target: "a.example, b.example", limit: 3)
		draft.type = .ping
		let cost = ScheduleCost(draft: draft, interval: ScheduleInterval(minutes: 5))

		#expect(cost.testsPerRun == 6)
		#expect(cost.runsPerHour == 12)
		#expect(cost.testsPerHour == 72)
		#expect(cost.testsPerDay == 1728)
	}

	@Test func slowSchedulesUseFractionsOfATestAnHour() {
		let cost = ScheduleCost(testsPerRun: 10, interval: ScheduleInterval(minutes: 1440))

		#expect(abs(cost.testsPerHour - 10.0 / 24) < 0.0001)
		#expect(cost.testsPerDay == 10)
	}

	@Test func budgetAgainstTheHourlyAllowance() {
		let cost = ScheduleCost(testsPerRun: 50, interval: ScheduleInterval(minutes: 5))
		let within = cost.budget(withOthers: 0, hourlyLimit: 1000)
		let over = cost.budget(withOthers: 20, hourlyLimit: 500)

		#expect(within.testsPerHour == 600)
		#expect(within.overflowPerHour == 0)
		#expect(within.shareOfLimit == 0.6)
		#expect(over.testsPerHour == 620)
		#expect(over.overflowPerHour == 120)
		#expect(over.overflowPerDay == 2880)
	}
}

@Suite("Schedule alerts")
struct ScheduleAlertTests {
	private func run(_ json: String, type: MeasurementType = .ping) throws -> MeasurementRun {
		var run = MeasurementRun(startedAt: start, requests: [MeasurementRequest(target: "example.com", options: .empty(for: type))])
		run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: Data(json.utf8))

		return run
	}

	private func fixtureRun(_ name: String, type: MeasurementType) throws -> MeasurementRun {
		var run = MeasurementRun(startedAt: start, requests: [MeasurementRequest(target: "example.com", options: .empty(for: type))])
		run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: Fixtures.data(name))

		return run
	}

	@Test func noRulesNeverAlert() throws {
		let run = try run(pingMeasurementJSON(results: [finishedPingJSON(avg: 900, drop: 4)]))

		#expect(ScheduleAlertRules().conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
	}

	@Test func lossAboveTheThreshold() throws {
		let rules = ScheduleAlertRules(lossAbove: 10)
		// One probe lost 1 of 4 packets, the other none: 12.5 % on average.
		let lossy = try run(pingMeasurementJSON(results: [finishedPingJSON(avg: 20, drop: 1), finishedPingJSON(avg: 20, drop: 0)]))
		let clean = try run(pingMeasurementJSON(results: [finishedPingJSON(avg: 20), finishedPingJSON(avg: 20)]))

		#expect(rules.conditions(for: lossy, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.loss])
		#expect(rules.conditions(for: clean, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
	}

	@Test func lossDoesNotApplyToHTTP() throws {
		let rules = ScheduleAlertRules(lossAbove: 0)

		#expect(rules.conditions(applyingTo: .http).isEmpty)
		#expect(rules.conditions(for: try fixtureRun("live/http", type: .http), targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
	}

	@Test func latencyByMedianOrAnyProbe() throws {
		let run = try run(pingMeasurementJSON(results: [10, 20, 300].map { finishedPingJSON(avg: $0) }))

		#expect(ScheduleAlertRules(latencyAbove: 100, latencyScope: .median).conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
		#expect(ScheduleAlertRules(latencyAbove: 100, latencyScope: .anyProbe).conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.latency])
		#expect(ScheduleAlertRules(latencyAbove: 15, latencyScope: .median).conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.latency])
	}

	@Test func httpStatusOutside2xx() throws {
		let rules = ScheduleAlertRules(httpStatusNotOK: true)
		let ok = try fixtureRun("live/http", type: .http)
		var json = String(decoding: try Fixtures.data("live/http"), as: UTF8.self)
		json = json.replacingOccurrences(of: "\"statusCode\": 200", with: "\"statusCode\": 503")
		let failing = try run(json, type: .http)

		#expect(rules.conditions(for: ok, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
		#expect(rules.conditions(for: failing, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.httpStatus])
	}

	@Test func dnsAnswersComparedAsASet() throws {
		let rules = ScheduleAlertRules(dnsAnswersChanged: true)
		let run = try fixtureRun("live/dns", type: .dns)
		let answers = ScheduleAlertRules.dnsAnswers(of: run, targetCount: 1)

		// The two probes got the same two addresses in different orders.
		#expect(answers == ["A 104.21.8.91", "A 172.67.130.104"])
		#expect(rules.conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
		#expect(rules.conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: answers).isEmpty)
		#expect(rules.conditions(for: run, targetCount: 1, previousConditions: [], previousDnsAnswers: ["A 104.21.8.91"]) == [.dnsAnswers])
	}

	@Test func failedOrOfflineProbesAndUnfinishedRuns() throws {
		let rules = ScheduleAlertRules(runFailed: true)
		let offline = try run(pingMeasurementJSON(results: [finishedPingJSON(avg: 20), #"{"status":"offline","rawOutput":""}"#]))
		let failed = try run(pingMeasurementJSON(results: [#"{"status":"failed","rawOutput":""}"#]))
		let unfinished = try run(pingMeasurementJSON(status: "in-progress", results: [finishedPingJSON(avg: 20)]))
		let fine = try run(pingMeasurementJSON(results: [finishedPingJSON(avg: 20)]))

		#expect(rules.conditions(for: offline, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.runFailed])
		#expect(rules.conditions(for: failed, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.runFailed])
		#expect(rules.conditions(for: unfinished, targetCount: 1, previousConditions: [], previousDnsAnswers: nil) == [.runFailed])
		#expect(rules.conditions(for: fine, targetCount: 1, previousConditions: [], previousDnsAnswers: nil).isEmpty)
		#expect(rules.conditionsForFailedRun(of: .ping) == [.runFailed])
		#expect(ScheduleAlertRules(latencyAbove: 10).conditionsForFailedRun(of: .ping).isEmpty)
	}

	@Test func onlyChangesBetweenFineAndAlertingAreTransitions() {
		#expect(ScheduleAlertTransition(from: [], to: [.loss]) == .started([.loss]))
		#expect(ScheduleAlertTransition(from: [.loss], to: []) == .cleared)
		#expect(ScheduleAlertTransition(from: [.loss], to: [.loss, .latency]) == nil)
		#expect(ScheduleAlertTransition(from: [], to: []) == nil)
	}

	@Test func rulesRoundTripThroughJSON() throws {
		let rules = ScheduleAlertRules(lossAbove: 5, latencyAbove: 120, latencyScope: .anyProbe, runFailed: true)
		let decoded = try JSONDecoder().decode(ScheduleAlertRules.self, from: JSONEncoder().encode(rules))

		#expect(decoded == rules)
	}
}

@Suite("Draft from a run")
struct DraftFromRunTests {
	/// The requests of a draft, as a run of them would be recorded, turned back into a draft and its requests.
	private func roundTrip(_ draft: MeasurementDraft, maximumLimit: Int = 50) throws -> (MeasurementDraft, [MeasurementRequest], [MeasurementRequest]) {
		let requests = try draft.requests(maximumLimit: maximumLimit)
		let sent = [requests[0]] + requests.dropFirst().map { $0.onProbes(of: "first") }
		let repeated = MeasurementDraft(repeating: MeasurementRun(startedAt: start, requests: sent))

		return (repeated, requests, try repeated.requests(maximumLimit: maximumLimit))
	}

	@Test func pingWithLocationsAndProbes() throws {
		var draft = MeasurementDraft(type: .ping, target: "cdn.jsdelivr.net", location: "Germany, Tokyo+JP", limit: 4)
		draft.ping.packets = 5
		draft.ipVersion = .v6

		let (repeated, requests, again) = try roundTrip(draft)

		#expect(repeated.location == "Germany, Tokyo+JP")
		#expect(repeated.limit == 4)
		#expect(repeated.ipVersion == .v6)
		#expect(again == requests)
	}

	@Test func worldLeavesTheLocationEmpty() throws {
		let (repeated, requests, again) = try roundTrip(MeasurementDraft(type: .traceroute, target: "1.1.1.1"))

		#expect(repeated.location == "")
		#expect(again == requests)
	}

	@Test func comparisonKeepsBothTargets() throws {
		let (repeated, requests, again) = try roundTrip(MeasurementDraft(type: .mtr, target: "a.example, b.example", limit: 2))

		#expect(repeated.target == "a.example, b.example")
		#expect(again == requests)
	}

	@Test func httpURLWithHeaders() throws {
		var draft = MeasurementDraft(type: .http, target: "https://example.com:8443/status?full=1", limit: 3)
		draft.httpHeaders = "X-Trace: 1\nAccept: text/plain"

		let (repeated, requests, again) = try roundTrip(draft)

		#expect(repeated.target == "example.com")
		#expect(repeated.httpHeaders == "Accept: text/plain\nX-Trace: 1")
		#expect(again == requests)
	}

	@Test func dnsWithResolver() throws {
		var draft = MeasurementDraft(type: .dns, target: "jsdelivr.com")
		draft.dns.query = .init(type: .aaaa)
		draft.dns.resolver = "dns.google"
		draft.ipVersion = .v4

		let (_, requests, again) = try roundTrip(draft)

		#expect(again == requests)
	}

	@Test func aRunOnEarlierProbesTakesTheReportedLocations() throws {
		var run = MeasurementRun(startedAt: start, requests: [MeasurementRequest(target: "example.com", options: .empty(for: .ping)).onProbes(of: "earlier")])
		run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: Fixtures.data("live/ping"))

		let draft = MeasurementDraft(repeating: run)

		#expect(draft.location == "Europe")
		#expect(draft.limit == 3)
	}

	@Test func draftRoundTripsThroughJSON() throws {
		var draft = MeasurementDraft(type: .http, target: "example.com", location: "US", limit: 7)
		draft.httpHeaders = "A: b"

		#expect(try JSONDecoder().decode(MeasurementDraft.self, from: JSONEncoder().encode(draft)) == draft)
	}
}
