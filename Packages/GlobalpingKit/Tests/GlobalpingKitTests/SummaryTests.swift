import Foundation
import Testing
@testable import GlobalpingKit

/// Expected values come from running the website's `_.js` functions on the same fixtures.
@Suite("Result summary")
struct ResultSummaryTests {
	struct Expectation: CustomTestStringConvertible, Sendable {
		let fixture: String
		let index: Int
		let latency: Double?
		let fullText: String

		var testDescription: String {
			"\(fixture)[\(index)]"
		}
	}

	@Test("Headline matches calcGpTestResTiming", arguments: [
		Expectation(fixture: "spec/measurement-ping", index: 0, latency: 24.183, fullText: "24 ms"),
		Expectation(fixture: "spec/measurement-traceroute", index: 0, latency: 0.779, fullText: "1 ms (average)"),
		Expectation(fixture: "spec/measurement-dns", index: 0, latency: 99, fullText: "99 ms (total)"),
		Expectation(fixture: "spec/measurement-dns-trace", index: 0, latency: 0, fullText: "0 ms (total)"),
		Expectation(fixture: "spec/measurement-mtr", index: 0, latency: 178.3, fullText: "178 ms (average)"),
		Expectation(fixture: "spec/measurement-http", index: 0, latency: 325, fullText: "325 ms (total)"),
		Expectation(fixture: "live/ping", index: 0, latency: 5.915, fullText: "6 ms"),
		Expectation(fixture: "live/ping", index: 1, latency: 1.343, fullText: "1 ms"),
		Expectation(fixture: "live/ping", index: 2, latency: 3.522, fullText: "4 ms"),
		Expectation(fixture: "live/traceroute", index: 0, latency: 5.688, fullText: "6 ms (average)"),
		Expectation(fixture: "live/dns", index: 0, latency: 4, fullText: "4 ms (total)"),
		Expectation(fixture: "live/dns", index: 1, latency: 10, fullText: "10 ms (total)"),
		Expectation(fixture: "live/dns-trace", index: 0, latency: 2, fullText: "2 ms (total)"),
		Expectation(fixture: "live/mtr", index: 0, latency: 12.2, fullText: "12 ms (average)"),
		Expectation(fixture: "live/http", index: 0, latency: 87, fullText: "87 ms (total)"),
		Expectation(fixture: "live/http", index: 1, latency: 26, fullText: "26 ms (total)"),
		Expectation(fixture: "live/http-failed", index: 0, latency: nil, fullText: "failed"),
	])
	func headline(expectation: Expectation) throws {
		let measurement = try Fixtures.measurement(expectation.fixture)
		let summary = ResultSummary(result: measurement.results[expectation.index].result)

		#expect(summary.latency == expectation.latency)
		#expect(summary.fullText == expectation.fullText)
	}

	@Test func pingExtras() throws {
		let summary = ResultSummary(result: try Fixtures.measurement("live/ping").results[0].result)

		#expect(summary.lastPacketRtt == 5.75)
		#expect(summary.packetLoss == 0)
		#expect(summary.errorStatus == nil)
	}

	@Test func pingWithoutReplies() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(results: [finishedPingJSON(avg: nil, total: 3, drop: 3)]))
		let summary = ResultSummary(result: measurement.results[0].result)

		#expect(summary.headline == .noTiming)
		#expect(summary.fullText == "time out")
		#expect(summary.packetLoss == 100)
		#expect(summary.lastPacketRtt == nil)
	}

	@Test func packetLossIsRoundedToOneDecimal() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(results: [finishedPingJSON(avg: 10, total: 3, drop: 1)]))

		#expect(ResultSummary(result: measurement.results[0].result).packetLoss == 33.3)
	}

	@Test func hopCounts() throws {
		#expect(ResultSummary(result: try Fixtures.measurement("live/traceroute").results[0].result).hopCount == 8)
		#expect(ResultSummary(result: try Fixtures.measurement("live/mtr").results[0].result).hopCount == 10)
	}

	@Test func dnsExtras() throws {
		let simple = ResultSummary(result: try Fixtures.measurement("spec/measurement-dns").results[0].result)
		let specTrace = ResultSummary(result: try Fixtures.measurement("spec/measurement-dns-trace").results[0].result)
		let liveTrace = ResultSummary(result: try Fixtures.measurement("live/dns-trace").results[0].result)

		#expect(simple.answerCount == 5)
		#expect(simple.dnsStatus == .name("NOERROR"))
		#expect(simple.errorStatus == nil)
		#expect(specTrace.answerCount == 1)
		#expect(specTrace.dnsStatus == nil)
		#expect(specTrace.errorStatus == nil)
		#expect(liveTrace.dnsStatus == .name("NOERROR"))
	}

	@Test func dnsErrorStatus() throws {
		let json = """
		{"id":"x","type":"dns","status":"finished","createdAt":"2026-12-04T10:00:00Z","updatedAt":"2026-12-04T10:00:00Z",\
		"target":"missing.example","probesCount":1,"results":[{"probe":\(probeJSON()),"result":{"status":"finished",\
		"rawOutput":"","statusCode":3,"statusCodeName":"NXDOMAIN","resolver":"8.8.8.8","answers":[],"timings":{"total":12}}}]}
		"""
		let summary = ResultSummary(result: try Fixtures.measurement(json: json).results[0].result)

		#expect(summary.dnsStatus == .name("NXDOMAIN"))
		#expect(summary.answerCount == 0)
		#expect(summary.errorStatus == .dns)
		#expect(LatencyScale.tone(for: summary, type: .dns) == .error)
	}

	@Test func httpExtras() throws {
		let summary = ResultSummary(result: try Fixtures.measurement("live/http").results[0].result)

		#expect(summary.httpStatusCode == 200)
		#expect(summary.httpTimings == HttpResult.Timings(total: 87, dns: 18, tcp: 13, tls: 28, firstByte: 25, download: 3))
		#expect(summary.errorStatus == nil)
	}

	@Test func failedAndOfflineAndInProgress() throws {
		let failed = ResultSummary(result: try Fixtures.measurement("live/http-failed").results[0].result)
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(status: "in-progress", results: [
			#"{"status":"in-progress","rawOutput":""}"#,
			#"{"status":"offline","rawOutput":""}"#,
		]))

		#expect(failed.headline == .failed(.target))
		#expect(ResultSummary(result: measurement.results[0].result).headline == .inProgress)
		#expect(ResultSummary(result: measurement.results[1].result).fullText == "offline")
	}
}

@Suite("Latency scale")
struct LatencyScaleTests {
	@Test("Matches getGpProbeStatusColor with a 200 ms maximum", arguments: [
		(0.0, "#17d4a7"), (5, "#17d4a7"), (5.9, "#17d4a7"), (6, "#24d29c"), (50, "#8bc653"), (99.9, "#fcb801"),
		(100, "#ffb800"), (150, "#f2831e"), (199, "#e64f3c"), (200, "#e64e3d"), (250, "#e64e3d"),
	])
	func defaultScale(latency: Double, hex: String) {
		#expect(LatencyScale.color(forLatency: latency).description == hex)
	}

	@Test("Matches getGpProbeStatusColor with the 1000 ms HTTP maximum", arguments: [
		(325.0, "#adc13a"), (87, "#3fcf89"), (999, "#e64e3c"), (500, "#ffb800"),
	])
	func httpScale(latency: Double, hex: String) {
		#expect(LatencyScale.color(forLatency: latency, maximum: LatencyScale.maximumLatency(for: .http)).description == hex)
	}

	@Test func tones() throws {
		let ping = ResultSummary(result: try Fixtures.measurement("spec/measurement-ping").results[0].result)
		let failed = ResultSummary(result: try Fixtures.measurement("live/http-failed").results[0].result)
		let http = ResultSummary(result: try Fixtures.measurement("spec/measurement-http").results[0].result)

		#expect(LatencyScale.tone(for: ping, type: .ping) == .latency(SRGBColor(hex: "#4ecd7e")))
		#expect(LatencyScale.tone(for: http, type: .http) == .latency(SRGBColor(hex: "#adc13a")))
		#expect(LatencyScale.tone(for: failed, type: .http) == .unavailable)
		#expect(LatencyScale.Tone.unavailable.websiteColor.description == "#17233a")
	}
}

@Suite("Ping raw output")
struct PingRawOutputTests {
	@Test func liveOutput() throws {
		let measurement = try Fixtures.measurement("live/ping")
		let parsed = PingRawOutput(parsing: measurement.results[0].result.rawOutput)

		#expect(parsed.packets == [.reply(rtt: 6.15), .reply(rtt: 5.88), .reply(rtt: 5.88), .reply(rtt: 5.75)])
		#expect(parsed.totalCount == 4)
	}

	@Test("Matches parseGpRawOutputForTimings for lost, missing and duplicate sequence numbers")
	func lostPackets() {
		let raw = """
		PING x (1.1.1.1) 56(84) bytes of data.
		64 bytes from 1.1.1.1: icmp_seq=1 ttl=59 time=24.2 ms
		no answer yet for icmp_seq=2
		64 bytes from 1.1.1.1: icmp_seq=4 ttl=59 time=30 ms
		no answer yet for icmp_seq=4

		--- x ping statistics ---
		icmp_seq=9 time=1
		"""
		let parsed = PingRawOutput(parsing: raw)

		#expect(parsed.packets == [.reply(rtt: 24.2), .noReply, nil, .reply(rtt: 30)])
		#expect(parsed.totalCount == 4)
	}

	@Test func tcpPing() {
		let raw = """
		Connecting to example.com (192.0.2.1:80)
		tcp_conn=1 time=12.5 ms
		No reply from 192.0.2.1:80 tcp_conn=2
		"""

		#expect(PingRawOutput(parsing: raw).packets == [.reply(rtt: 12.5), .noReply])
	}
}

/// Expected orders come from running the website's `sortGpMeasurementResults` on equivalent rows.
@Suite("Result sorting")
struct ResultSortingTests {
	private func cities(_ results: [ProbeResult]) -> [String] {
		results.map(\.probe.location.city)
	}

	private func mixedPingMeasurement() throws -> MeasurementResponse {
		try Fixtures.measurement(json: pingMeasurementJSON(status: "in-progress", results: [
			finishedPingJSON(avg: 24.5, rtts: [24.5]),
			#"{"status":"failed","rawOutput":"ping: unknown host"}"#,
			#"{"status":"in-progress","rawOutput":""}"#,
			finishedPingJSON(avg: 5, rtts: [5]),
			#"{"status":"offline","rawOutput":""}"#,
			finishedPingJSON(avg: nil, total: 4, drop: 4),
		]))
	}

	@Test func averageAscending() throws {
		let measurement = try mixedPingMeasurement()
		let sorted = ResultSorting.sorted(measurement.results, type: .ping, by: .avgRtt, order: .ascending)

		#expect(cities(sorted) == ["City3", "City0", "City1", "City4", "City5", "City2"])
	}

	@Test func averageDescending() throws {
		let measurement = try mixedPingMeasurement()
		let sorted = ResultSorting.sorted(measurement.results, type: .ping, by: .avgRtt, order: .descending)

		#expect(cities(sorted) == ["City5", "City4", "City1", "City0", "City3", "City2"])
	}

	@Test func quality() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(results: [
			finishedPingJSON(avg: 10, total: 4, drop: 1),
			finishedPingJSON(avg: 10, total: 4, drop: 0),
			finishedPingJSON(avg: nil, total: 4, drop: 4),
		]))

		#expect(cities(ResultSorting.sorted(measurement.results, type: .ping, by: .quality, order: .ascending)) == ["City2", "City0", "City1"])
		#expect(cities(ResultSorting.sorted(measurement.results, type: .ping, by: .quality, order: .descending)) == ["City1", "City0", "City2"])
	}

	@Test func qualitySortsResultsWithoutPacketCountsLast() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(results: [
			#"{"status":"failed","rawOutput":"ping: unknown host"}"#,
			finishedPingJSON(avg: 10, total: 4, drop: 0),
			#"{"status":"offline","rawOutput":""}"#,
			finishedPingJSON(avg: 10, total: 4, drop: 2),
			finishedPingJSON(avg: 10, total: 4, drop: 1),
		]))

		#expect(cities(ResultSorting.sorted(measurement.results, type: .ping, by: .quality, order: .ascending)) == ["City3", "City4", "City1", "City0", "City2"])
		#expect(cities(ResultSorting.sorted(measurement.results, type: .ping, by: .quality, order: .descending)) == ["City1", "City4", "City3", "City0", "City2"])
	}

	@Test func liveFixtureByAverage() throws {
		let measurement = try Fixtures.measurement("live/ping")
		let sorted = ResultSorting.sorted(measurement.results, type: .ping, by: .avgRtt, order: .ascending)

		#expect(sorted.map { ResultSummary(result: $0.result).latency } == [1.343, 3.522, 5.915])
	}

	@Test func location() throws {
		let measurement = try Fixtures.measurement("live/ping")
		let sorted = ResultSorting.sorted(measurement.results, type: .ping, by: .location, order: .ascending)
		let names = cities(sorted)

		#expect(names == names.sorted { $0.localizedCompare($1) == .orderedAscending })
	}

	@Test("Status codes compare numerically, names by collation, missing last", arguments: [
		(ResultSorting.Order.ascending, ["a", "c", "b", "d"]),
		(.descending, ["b", "c", "a", "d"]),
	])
	func mixedStatusValues(order: ResultSorting.Order, expected: [String]) {
		let values: [(String, ResultSorting.Value)] = [("a", .number(0)), ("b", .text("SERVFAIL")), ("c", .number(3)), ("d", .missing)]
		let coefficient = order == .descending ? -1.0 : 1.0
		let sorted = values.enumerated().sorted { lhs, rhs in
			let comparison = ResultSorting.compare(lhs.element.1, rhs.element.1, coefficient: coefficient)

			return comparison == 0 ? lhs.offset < rhs.offset : comparison < 0
		}

		#expect(sorted.map(\.element.0) == expected)
	}

	@Test("Sizes sort in the mode of all the results, results without a size last", arguments: [
		// Content length: a differing repeated header and invalid values have no size.
		("breakdown/http-explicit", ResultSorting.Order.ascending, [0, 1, 11, 2, 3, 6, 4, 9, 5, 7, 8, 10]),
		("breakdown/http-explicit", .descending, [9, 4, 3, 6, 2, 0, 1, 11, 5, 7, 8, 10]),
		// Bytes: a failed result.
		("breakdown/http-inferred", .ascending, [0, 2, 3, 4, 1, 9, 8, 6, 7, 11, 10, 5]),
		("breakdown/http-inferred", .descending, [10, 7, 11, 6, 8, 9, 1, 0, 2, 3, 4, 5]),
		// Bytes: in progress, failed, offline and without a body.
		("http-size/statuses", .ascending, [4, 1, 6, 0, 2, 3, 5]),
		("http-size/statuses", .descending, [1, 6, 4, 0, 2, 3, 5]),
	])
	func httpSize(fixture: String, order: ResultSorting.Order, expected: [Int]) throws {
		let measurement = try Fixtures.measurement(fixture)

		#expect(ResultSorting.sortedIndices(of: measurement.results, type: .http, by: .httpSize, order: order) == expected)
	}

	@Test func keysOutsideTheTypeKeepTheOrder() throws {
		let measurement = try Fixtures.measurement("live/ping")

		#expect(cities(ResultSorting.sorted(measurement.results, type: .ping, by: .hops, order: .ascending)) == cities(measurement.results))
	}
}
