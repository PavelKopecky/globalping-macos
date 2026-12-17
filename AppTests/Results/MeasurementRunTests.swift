import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// What the app derives from a run: its saved JSON, the requests that run it again, and the schedule made from it.
@Suite("Measurement run")
@MainActor
struct MeasurementRunTests {
	private func requests(_ target: String, type: MeasurementType = .ping, location: String = "Europe", limit: Int = 5) throws -> [MeasurementRequest] {
		try MeasurementDraft(type: type, target: target, location: location, limit: limit).requests(maximumLimit: 50)
	}

	/// A run as the service creates it: the comparison target, if any, on the first target's probes.
	private func run(_ requests: [MeasurementRequest], ids: [String?] = ["m1", "m2"]) -> MeasurementRun {
		let sent = requests.enumerated().map { index, request in
			index == 0 ? request : request.onProbes(of: ids[0] ?? "m1")
		}
		var run = MeasurementRun(startedAt: TestClock.start, requests: sent)

		for index in run.targets.indices {
			run.targets[index].id = ids[index]
		}

		return run
	}

	private func snapshot(_ id: String, target: String = "example.com", locations: String? = nil, limit: Int? = nil) throws -> MeasurementSnapshot {
		try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(
			id: id,
			target: target,
			results: [.ping(avg: 10), .ping(avg: 20)],
			locations: locations,
			limit: limit
		))
	}

	// MARK: - Results JSON

	@Test("A run has no results JSON while no target has a measurement")
	func noResultsJSONWithoutSnapshots() throws {
		#expect(run(try requests("example.com")).resultsJSON == nil)
		#expect(run(try requests("example.com, example.org")).resultsJSON == nil)
	}

	@Test("The results JSON holds the measurement's body byte for byte")
	func resultsJSONKeepsTheBody() throws {
		// The fixture as the API sends it, laid out over several lines, without the newline the file ends with.
		let body = try TestFixtures.data("live/ping")
		let trimmed = Data(String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).utf8)
		var run = run(try requests("cdn.jsdelivr.net"))
		let snapshot = try MeasurementSnapshot(rawJSON: trimmed)
		run.targets[0].snapshot = snapshot

		let json = try #require(run.resultsJSON)
		let elements = try JSONValue.elements(ofArray: json)

		#expect(elements == [snapshot.rawJSON])
	}

	@Test("A comparison's results JSON has each target's body in order")
	func resultsJSONOfComparison() throws {
		var run = run(try requests("example.com, example.org"))
		let first = try snapshot("m1", target: "example.com")
		let second = try snapshot("m2", target: "example.org")
		run.targets[0].snapshot = first
		run.targets[1].snapshot = second

		let elements = try JSONValue.elements(ofArray: try #require(run.resultsJSON))

		#expect(elements == [first.rawJSON, second.rawJSON])
	}

	@Test("A comparison target without results is null in its place")
	func resultsJSONWithMissingSecondTarget() throws {
		var run = run(try requests("example.com, example.org"), ids: ["m1", nil])
		let first = try snapshot("m1")
		run.targets[0].snapshot = first

		let elements = try JSONValue.elements(ofArray: try #require(run.resultsJSON))

		#expect(elements == [first.rawJSON, Data("null".utf8)])
	}

	@Test("A first target without results yet is null in its place")
	func resultsJSONWithMissingFirstTarget() throws {
		var run = run(try requests("example.com, example.org"))
		let second = try snapshot("m2", target: "example.org")
		run.targets[1].snapshot = second

		let elements = try JSONValue.elements(ofArray: try #require(run.resultsJSON))

		#expect(elements == [Data("null".utf8), second.rawJSON])
	}

	@Test("A comparison's results JSON is always an array, even with the second target missing")
	func resultsJSONIsAnArray() throws {
		var run = run(try requests("example.com, example.org"), ids: ["m1", nil])
		run.targets[0].snapshot = try snapshot("m1")

		let value = try JSONValue(parsing: try #require(run.resultsJSON))

		#expect(value.arrayValue?.count == 2)
		#expect(value.arrayValue?.last == .null)
	}

	// MARK: - Running again

	@Test("Running again on the same probes uses the first measurement's probes")
	func rerunOnSameProbes() throws {
		let original = try requests("example.com")
		let rerun = try #require(run(original).rerunRequests(onSameProbes: true))

		#expect(rerun.count == 1)
		#expect(rerun[0].target == "example.com")
		#expect(rerun[0].options == original[0].options)
		#expect(rerun[0].locations == .previousMeasurement(id: "m1"))
	}

	@Test("Running a comparison again on the same probes puts both targets on the first measurement's probes")
	func rerunComparisonOnSameProbes() throws {
		let rerun = try #require(run(try requests("example.com, example.org")).rerunRequests(onSameProbes: true))

		#expect(rerun.map(\.target) == ["example.com", "example.org"])
		#expect(rerun.map(\.locations) == [.previousMeasurement(id: "m1"), .previousMeasurement(id: "m1")])
	}

	@Test("Running again from the same locations uses the original locations and probe count")
	func rerunFromSameLocations() throws {
		let original = try requests("example.com", location: "Europe, Japan", limit: 7)
		let rerun = try #require(run(original).rerunRequests(onSameProbes: false))

		#expect(rerun.count == 1)
		#expect(rerun[0].target == "example.com")
		#expect(rerun[0].options == original[0].options)
		#expect(rerun[0].locations == .list([.magic("Europe"), .magic("Japan")]))
		#expect(rerun[0].limit == 7)
	}

	@Test("A run without a measurement ID can't be run again on the same probes")
	func noRerunOnSameProbesWithoutMeasurement() throws {
		let run = run(try requests("example.com"), ids: [nil])

		#expect(run.rerunRequests(onSameProbes: true) == nil)
	}

	@Test("A run on earlier probes needs its measurement to run again from the same locations")
	func rerunOfReusedProbesNeedsTheMeasurement() throws {
		let reused = try requests("example.com")[0].onProbes(of: "old")
		var run = MeasurementRun(startedAt: TestClock.start, requests: [reused])
		run.targets[0].id = "m1"

		#expect(run.rerunRequests(onSameProbes: false) == nil)
		#expect(run.rerunRequests(onSameProbes: true)?.first?.locations == .previousMeasurement(id: "m1"))
	}

	@Test("A run on earlier probes runs again from the locations its measurement reports")
	func rerunOfReusedProbesFromTheMeasurement() throws {
		let reused = try requests("example.com")[0].onProbes(of: "old")
		var run = MeasurementRun(startedAt: TestClock.start, requests: [reused])
		run.targets[0].id = "m1"
		run.targets[0].snapshot = try snapshot("m1", locations: #"[{"magic":"Europe"}]"#, limit: 2)

		let rerun = try #require(run.rerunRequests(onSameProbes: false))

		#expect(rerun[0].locations == .list([.magic("Europe")]))
		#expect(rerun[0].limit == 2)
	}

	// MARK: - Scheduling

	@Test("A run whose locations were sent can be scheduled once the API accepted it")
	func runCanBeScheduled() throws {
		#expect(run(try requests("example.com")).canBeScheduled)
	}

	@Test("A run on earlier probes can be scheduled only once its measurement says where they are")
	func reusedProbesNeedTheMeasurementToSchedule() throws {
		let reused = try requests("example.com")[0].onProbes(of: "old")
		var run = MeasurementRun(startedAt: TestClock.start, requests: [reused])
		run.targets[0].id = "m1"

		#expect(!run.canBeScheduled)

		run.targets[0].snapshot = try snapshot("m1", locations: #"[{"magic":"Europe"}]"#, limit: 2)

		#expect(run.canBeScheduled)
	}

	@Test("A schedule that repeats a run starts from the run's draft and keeps its probes")
	func scheduleEditorRepeatsTheRun() throws {
		let run = run(try requests("example.com, example.org"))

		let request = ScheduleEditorRequest.repeating(run)

		#expect(request.draft == MeasurementDraft(repeating: run))
		#expect(request.anchorMeasurementID == "m1")
		#expect(request.scheduleID == nil)
	}

	@Test("The draft that repeats a run has its type, targets, locations and probe count")
	func draftRepeatsTheRun() throws {
		let run = run(try requests("example.com, example.org", location: "Europe", limit: 4))

		let draft = MeasurementDraft(repeating: run)

		#expect(draft.type == .ping)
		#expect(draft.targets == ["example.com", "example.org"])
		#expect(draft.location == "Europe")
		#expect(draft.limit == 4)
	}

	@Test("A schedule made from an HTTP comparison keeps each target's own URL")
	func httpComparisonKeepsEachURL() throws {
		let original = try requests("https://a.example/one?x=1, http://b.example:8080/two", type: .http)
		let run = run(original)

		let repeated = try ScheduleEditorRequest.repeating(run).draft.requests(maximumLimit: 50)

		#expect(repeated.map(\.target) == original.map(\.target))
		#expect(repeated.map(\.options) == original.map(\.options))
	}

	@Test("An HTTP comparison on one host keeps each target's own path")
	func httpComparisonOnOneHostKeepsEachPath() throws {
		let original = try requests("https://example.com/a?v=1, https://example.com/b", type: .http)
		let run = run(original)

		let repeated = try MeasurementDraft(repeating: run).requests(maximumLimit: 50)

		#expect(repeated.map(\.options) == original.map(\.options))
		#expect(repeated[0].options != repeated[1].options)
	}

	@Test("An HTTP comparison repeated keeps the run's locations and probe count")
	func httpComparisonKeepsLocations() throws {
		let original = try requests("https://a.example/one, http://b.example/two", type: .http, location: "Germany", limit: 6)

		let repeated = try MeasurementDraft(repeating: run(original)).requests(maximumLimit: 50)

		#expect(repeated[0].locations == .list([.magic("Germany")]))
		#expect(repeated[0].limit == 6)
	}
}
