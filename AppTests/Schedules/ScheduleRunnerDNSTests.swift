import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule runner: DNS answers alerts")
@MainActor
struct ScheduleRunnerDNSTests {
	private let rules = ScheduleAlertRules(dnsAnswersChanged: true)
	private let x: MeasurementJSON.Result = .dnsA("192.0.2.1")
	private let y: MeasurementJSON.Result = .dnsA("192.0.2.2")

	private func dnsSchedule(_ app: TestApp, target: String = "example.com") -> Schedule {
		app.addSchedule(ScheduleDrafts.dns(target), every: 15, reusesProbes: true, rules: rules)
	}

	@Test("The first run starts a baseline without alerting")
	func firstRunStartsABaseline() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)

		await app.runNext(schedule, "m1", type: .dns, [x, x])

		#expect(schedule.lastDnsAnswers?.isEmpty == false)
		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}

	@Test("Answers that differ only in their TTL have not changed")
	func ttlIsIgnored() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)

		await app.runNext(schedule, "m1", type: .dns, [.dnsA("192.0.2.1", ttl: 300), .dnsA("192.0.2.1", ttl: 300)])
		await app.runNext(schedule, "m2", type: .dns, [.dnsA("192.0.2.1", ttl: 120), .dnsA("192.0.2.1", ttl: 12)])

		#expect(app.createdLocations[1] == .previousMeasurement(id: "m1"))
		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}

	@Test("Changed answers on the same probes alert, and the same answers as the run before clear")
	func changedAnswersAlertAndClear() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)
		await app.runNext(schedule, "m1", type: .dns, [x, x])

		await app.runNext(schedule, "m2", type: .dns, [y, y])
		#expect(schedule.alerting == [.dnsAnswers])
		#expect(app.takeNotes().count == 1)

		await app.runNext(schedule, "m3", type: .dns, [y, y])
		#expect(schedule.alerting.isEmpty)
		#expect(app.takeNotes().count == 1)
	}

	@Test("A run on new probes after the anchor expired starts a new baseline without alerting")
	func expiredAnchorStartsANewBaseline() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)
		await app.runNext(schedule, "m1", type: .dns, [x, x])
		let baseline = schedule.lastDnsAnswers

		app.api.enqueueCreate(.notFound)
		await app.runNext(schedule, "m2", type: .dns, [y, y])

		#expect(app.lastRun(of: schedule)?.probeRenewal == .anchorExpired)
		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastDnsAnswers != baseline)
		#expect(app.notes.isEmpty)

		// The new baseline is the new probes' answers.
		await app.runNext(schedule, "m3", type: .dns, [y, y])
		#expect(schedule.alerting.isEmpty)

		await app.runNext(schedule, "m4", type: .dns, [x, x])
		#expect(schedule.alerting == [.dnsAnswers])
	}

	@Test("A run in which probes were offline keeps the baseline, and the next run on new probes starts a new one")
	func offlineProbesDoNotAlert() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)
		await app.runNext(schedule, "m1", type: .dns, [x, x])
		let baseline = schedule.lastDnsAnswers

		await app.runNext(schedule, "m2", type: .dns, [y, .offline])
		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastDnsAnswers == baseline)

		await app.runNext(schedule, "m3", type: .dns, [y, y])
		#expect(app.createdLocations[2]?.reusedMeasurementID == nil)
		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)

		await app.runNext(schedule, "m4", type: .dns, [x, x])
		#expect(schedule.alerting == [.dnsAnswers])
	}

	@Test("A run on the same probes in which a probe failed keeps the alert and the baseline")
	func failedProbeKeepsAlertAndBaseline() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)
		await app.runNext(schedule, "m1", type: .dns, [x, x])
		await app.runNext(schedule, "m2", type: .dns, [y, y])
		#expect(schedule.alerting == [.dnsAnswers])
		let baseline = schedule.lastDnsAnswers
		_ = app.takeNotes()

		await app.runNext(schedule, "m3", type: .dns, [x, .failed("connection timed out; no servers could be reached")])
		#expect(schedule.alerting == [.dnsAnswers])
		#expect(schedule.lastDnsAnswers == baseline)
		#expect(app.takeNotes().isEmpty)

		await app.runNext(schedule, "m4", type: .dns, [y, y])
		#expect(schedule.alerting.isEmpty)
	}

	@Test("A run on the same probes in which a probe failed does not alert, and later runs compare with the earlier baseline")
	func failedProbeDoesNotStartAlerting() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app)
		await app.runNext(schedule, "m1", type: .dns, [x, x])
		let baseline = schedule.lastDnsAnswers

		await app.runNext(schedule, "m2", type: .dns, [.failed("connection timed out; no servers could be reached"), y])
		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastDnsAnswers == baseline)

		await app.runNext(schedule, "m3", type: .dns, [y, y])
		#expect(schedule.alerting == [.dnsAnswers])
	}

	@Test("A comparison run whose second target could not be created keeps the alert verdict and the baseline")
	func missingComparisonTargetKeepsTheBaseline() async throws {
		let app = TestApp()
		let schedule = dnsSchedule(app, target: "a.example, b.example")
		app.script("m1", type: .dns, target: "a.example", [x, x])
		app.script("c1", type: .dns, target: "b.example", [x, x])
		await app.runDue()
		#expect(app.api.createdRequests.count == 2)
		let baseline = schedule.lastDnsAnswers
		#expect(baseline != nil)

		app.clock.now = try #require(schedule.nextDueAt)
		app.script("m2", type: .dns, target: "a.example", [y, y])
		app.api.enqueueCreate(.error(status: 403, type: "forbidden", message: "Forbidden."))
		await app.runDue()

		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastDnsAnswers == baseline)

		app.clock.now = try #require(schedule.nextDueAt)
		app.script("m3", type: .dns, target: "a.example", [x, x])
		app.script("c3", type: .dns, target: "b.example", [x, x])
		await app.runDue()

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}

	@Test("The DNS answers rule is dropped from a schedule that does not reuse probes, which never alerts on answers")
	func ruleNeedsReusedProbes() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.dns(), every: 15, reusesProbes: false, rules: rules)

		#expect(!schedule.alertRules.dnsAnswersChanged)

		await app.runNext(schedule, "m1", type: .dns, [x, x])
		await app.runNext(schedule, "m2", type: .dns, [y, y])

		#expect(schedule.alerting.isEmpty)
		#expect(app.notes.isEmpty)
	}
}

