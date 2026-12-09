import Foundation
import Testing
@testable import GlobalpingKit

@Suite("Result statistics")
struct ResultStatisticsTests {
	@Test func pingSpreadAndLoss() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(status: "in-progress", results: [
			finishedPingJSON(avg: 30, total: 4, drop: 1),
			finishedPingJSON(avg: 10),
			finishedPingJSON(avg: 20),
			finishedPingJSON(avg: 40),
			finishedPingJSON(avg: nil, total: 4, drop: 4),
			#"{"status":"in-progress","rawOutput":""}"#,
			#"{"status":"failed","rawOutput":"ping: unknown host"}"#,
		]))
		let statistics = ResultStatistics(results: measurement.results)

		#expect(statistics.probeCount == 7)
		#expect(statistics.completedCount == 6)
		#expect(statistics.fastest == 10)
		#expect(statistics.median == 25)
		#expect(statistics.slowest == 40)
		#expect(statistics.averageLoss == 25)
		#expect(statistics.problemCount == 2)
	}

	@Test func hopsAndHttpErrors() throws {
		#expect(ResultStatistics(results: try Fixtures.measurement("live/mtr").results).medianHopCount == 10)

		let http = ResultStatistics(results: try Fixtures.measurement("live/http-failed").results)
		#expect(http.problemCount == 1)
		#expect(http.fastest == nil)
	}
}

@Suite("Route hops")
struct RouteHopTests {
	@Test func tracerouteHops() throws {
		guard case .finished(.traceroute(let traceroute)) = try Fixtures.measurement("live/traceroute").results[0].result else {
			Issue.record("Expected a finished traceroute")
			return
		}

		let hops = traceroute.routeHops

		#expect(hops.count == 8)
		#expect(hops[0].number == 1)
		#expect(hops[0].hostname == "_gateway")
		#expect(hops[0].sent == 2)
		#expect(hops[0].received == 2)
		#expect(hops[0].loss == 0)
		#expect(hops[0].average == (0.456 + 0.487) / 2)
		#expect(hops[0].asns.isEmpty)
		#expect(hops.contains { $0.isSilent } == traceroute.hops.contains { $0.timings.isEmpty })
	}

	@Test func mtrHops() throws {
		guard case .finished(.mtr(let mtr)) = try Fixtures.measurement("live/mtr").results[0].result else {
			Issue.record("Expected a finished MTR")
			return
		}

		let hop = mtr.routeHops[0]

		#expect(hop.address == "10.8.12.177")
		#expect(hop.average == 1.1)
		#expect(hop.standardDeviation == 0.4)
		#expect(hop.jitter == 0.8)
		#expect(hop.loss == 0)
		#expect(hop.rtts == [1.641, 0.881, 0.873])
	}
}

@Suite("Measurement run")
struct MeasurementRunTests {
	private func snapshot(_ json: String) throws -> MeasurementSnapshot {
		try MeasurementSnapshot(rawJSON: Data(json.utf8))
	}

	@Test func comparisonRowsAlignByIndex() throws {
		let requests = try MeasurementDraft(type: .ping, target: "a.example, b.example").requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: Date(timeIntervalSince1970: 0), requests: requests)

		#expect(run.isComparison)
		#expect(run.probeRows.isEmpty)

		run.targets[0].id = "first"
		run.targets[0].snapshot = try snapshot(pingMeasurementJSON(results: [finishedPingJSON(avg: 10), finishedPingJSON(avg: 20)]))
		run.targets[1].snapshot = try snapshot(pingMeasurementJSON(status: "in-progress", results: [finishedPingJSON(avg: 30)]))

		let rows = run.probeRows

		#expect(rows.count == 2)
		#expect(rows.map { $0.results.count } == [2, 2])
		#expect(ResultSummary(result: try #require(rows[0].results[1])).latency == 30)
		#expect(rows[1].results[1] == nil)
		#expect(!run.isFinished)
	}

	@Test func rerunReusesTheFirstMeasurementsProbes() throws {
		let requests = try MeasurementDraft(type: .dns, target: "a.example, b.example", location: "Europe").requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: Date(timeIntervalSince1970: 0), requests: requests)

		#expect(run.rerunRequests(onSameProbes: true) == nil)

		run.targets[0].id = "first"
		run.targets[1].id = "second"

		let rerun = try #require(run.rerunRequests(onSameProbes: true))

		#expect(rerun.map(\.target) == ["a.example", "b.example"])
		#expect(rerun.allSatisfy { $0.locations == .previousMeasurement(id: "first") && $0.limit == nil })
		#expect(rerun[0].options == requests[0].options)
	}
}
