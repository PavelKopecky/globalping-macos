import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

@Suite("Schedule runner: reusing probes")
@MainActor
struct ScheduleRunnerProbesTests {
	/// The locations the schedule's template selects probes from, as a run on new probes sends them.
	private func templateLocations(_ draft: MeasurementDraft) throws -> MeasurementLocations? {
		try draft.requests(maximumLimit: GlobalpingService.anonymousProbeLimit).first?.locations
	}

	@Test("The first run selects probes from the locations and its measurement becomes the anchor")
	func firstRunBecomesTheAnchor() async throws {
		let app = TestApp()
		let draft = ScheduleDrafts.ping()
		let schedule = app.addSchedule(draft, every: 15, reusesProbes: true)
		app.script("m1", [.ping(20), .ping(30)])

		await app.runDue()

		let locations = try #require(app.createdLocations.first)
		#expect(locations?.reusedMeasurementID == nil)
		#expect(locations == (try templateLocations(draft)))
		#expect(schedule.anchorMeasurementID == "m1")
		#expect(app.lastRun(of: schedule)?.probeRenewal == nil)
	}

	@Test("Later runs measure on the anchor's probes")
	func laterRunsReuseTheAnchor() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, reusesProbes: true)
		app.script("m1", [.ping(20)])
		await app.runDue()

		for id in ["m2", "m3"] {
			app.clock.advance(minutes: 15)
			app.script(id, [.ping(20)])
			await app.runDue()
		}

		#expect(app.createdLocations.count == 3)
		#expect(app.createdLocations[1] == .previousMeasurement(id: "m1"))
		#expect(app.createdLocations[2] == .previousMeasurement(id: "m1"))
		#expect(schedule.anchorMeasurementID == "m1")
		#expect(app.lastRun(of: schedule)?.probeRenewal == nil)
	}

	@Test("A schedule made from a result runs on that result's probes from its first run")
	func givenAnchorIsUsedFromTheFirstRun() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, reusesProbes: true, anchor: "m0")
		app.script("m1", [.ping(20)])

		await app.runDue()

		#expect(app.createdLocations == [.previousMeasurement(id: "m0")])
		#expect(schedule.anchorMeasurementID == "m0")
	}

	@Test(
		"When the API no longer has the anchor, the run selects new probes, which become the anchor, without failing",
		arguments: [FakeAPI.Reply.notFound, FakeAPI.Reply.noProbes]
	)
	func expiredAnchorFallsBackToNewProbes(_ refusal: FakeAPI.Reply) async throws {
		let app = TestApp()
		let draft = ScheduleDrafts.ping()
		let rules = ScheduleAlertRules(runFailed: true)
		let schedule = app.addSchedule(draft, every: 15, reusesProbes: true, anchor: "m0", rules: rules)
		app.api.enqueueCreate(refusal)
		app.script("m1", [.ping(20)])

		await app.runDue()

		#expect(app.createdLocations.count == 2)
		#expect(app.createdLocations[0] == .previousMeasurement(id: "m0"))
		#expect(app.createdLocations[1] == (try templateLocations(draft)))
		#expect(schedule.anchorMeasurementID == "m1")

		let record = try #require(app.lastRun(of: schedule))
		#expect(record.probeRenewal == .anchorExpired)
		#expect(record.status == .finished)
		#expect(record.measurementIDs == ["m1"])
		#expect(schedule.alerting.isEmpty)
		#expect(schedule.lastFailure == nil)
		#expect(schedule.isEnabled)
		#expect(app.notes.isEmpty)
	}

	@Test("After the anchor expired, the next run reuses the new anchor's probes")
	func newAnchorIsReusedAfterExpiry() async throws {
		let app = TestApp()
		let schedule = app.addSchedule(ScheduleDrafts.ping(), every: 15, reusesProbes: true, anchor: "m0")
		app.api.enqueueCreate(.notFound)
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 15)
		app.script("m2", [.ping(20)])
		await app.runDue()

		#expect(app.createdLocations.last == .previousMeasurement(id: "m1"))
		#expect(app.lastRun(of: schedule)?.probeRenewal == nil)
	}

	@Test("A run in which probes were offline drops the anchor, so the next run selects new probes")
	func offlineProbesDropTheAnchor() async throws {
		let app = TestApp()
		let draft = ScheduleDrafts.ping()
		let schedule = app.addSchedule(draft, every: 15, reusesProbes: true)
		app.script("m1", [.ping(20), .ping(30)])
		await app.runDue()

		app.clock.advance(minutes: 15)
		app.script("m2", [.ping(20), .offline])
		await app.runDue()

		#expect(app.createdLocations[1] == .previousMeasurement(id: "m1"))
		#expect(schedule.anchorMeasurementID == nil)
		#expect(app.lastRun(of: schedule)?.probeRenewal == .probesOffline)

		app.clock.advance(minutes: 15)
		app.script("m3", [.ping(20), .ping(30)])
		await app.runDue()

		#expect(app.createdLocations[2] == (try templateLocations(draft)))
		#expect(schedule.anchorMeasurementID == "m3")
	}

	@Test("A schedule that does not reuse probes always selects them from its locations")
	func withoutReuseAlwaysSendsLocations() async throws {
		let app = TestApp()
		let draft = ScheduleDrafts.ping()
		let schedule = app.addSchedule(draft, every: 15, reusesProbes: false, anchor: "m0")
		app.script("m1", [.ping(20)])
		await app.runDue()

		app.clock.advance(minutes: 15)
		app.script("m2", [.ping(20)])
		await app.runDue()

		let expected = try templateLocations(draft)
		#expect(app.createdLocations == [expected, expected])
		#expect(schedule.anchorMeasurementID == nil)
	}
}
