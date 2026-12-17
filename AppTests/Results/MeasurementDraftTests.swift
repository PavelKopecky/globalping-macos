import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// What the app relies on from the composer's draft: no IP version for an HTTP target given as an IP address URL,
/// and a test count that survives a huge typed probe count.
@Suite("Measurement draft in the app")
@MainActor
struct MeasurementDraftTests {
	private func httpOptions(_ draft: MeasurementDraft) throws -> [HttpOptions] {
		try draft.requests(maximumLimit: 50).map { request in
			guard case .http(let options) = request.options else {
				Issue.record("Expected HTTP options, got \(request.options)")
				return HttpOptions()
			}

			return options
		}
	}

	// MARK: - IP version of HTTP targets

	@Test("An HTTP target given as a URL with an IPv4 address sends no IP version", arguments: [
		"http://192.0.2.1/status", "https://192.0.2.1", "http://192.0.2.1:8080/a?b=c",
	])
	func ipv4URLSendsNoIPVersion(target: String) throws {
		var draft = MeasurementDraft(type: .http, target: target)
		draft.ipVersion = .v4

		#expect(!draft.usesIPVersion)
		#expect(try httpOptions(draft).map(\.ipVersion) == [nil])
	}

	@Test("An HTTP target given as a URL with an IPv6 address sends no IP version")
	func ipv6URLSendsNoIPVersion() throws {
		var draft = MeasurementDraft(type: .http, target: "http://[2001:db8::1]/status")
		draft.ipVersion = .v6

		#expect(!draft.usesIPVersion)
		#expect(try httpOptions(draft).map(\.ipVersion) == [nil])
	}

	@Test("An HTTP target given as a URL with a hostname sends the IP version")
	func hostnameURLSendsIPVersion() throws {
		var draft = MeasurementDraft(type: .http, target: "https://example.com/status")
		draft.ipVersion = .v6

		#expect(draft.usesIPVersion)
		#expect(try httpOptions(draft).map(\.ipVersion) == [.v6])
	}

	@Test("An HTTP comparison with an IP address URL sends no IP version for either target")
	func comparisonWithIPURLSendsNoIPVersion() throws {
		var draft = MeasurementDraft(type: .http, target: "https://example.com/, http://192.0.2.1/")
		draft.ipVersion = .v6

		#expect(!draft.usesIPVersion)
		#expect(try httpOptions(draft).map(\.ipVersion) == [nil, nil])
	}

	// MARK: - Test count

	@Test("The most tests are one per probe and target")
	func maximumTestCount() {
		#expect(MeasurementDraft(target: "example.com", limit: 10).maximumTestCount == 10)
		#expect(MeasurementDraft(target: "example.com, example.org", limit: 10).maximumTestCount == 20)
	}

	@Test("A huge typed probe count saturates the test count instead of crashing", arguments: [Int.max, Int.max / 2 + 1, 1 << 62])
	func hugeProbeCountSaturates(limit: Int) {
		let draft = MeasurementDraft(target: "example.com, example.org", limit: limit)

		#expect(draft.maximumTestCount == .max)
	}

	@Test("A huge probe count of one target is its own test count")
	func hugeProbeCountOfOneTarget() {
		#expect(MeasurementDraft(target: "example.com", limit: .max).maximumTestCount == .max)
	}

	@Test("A huge typed probe count is refused when the requests are made, rather than sent")
	func hugeProbeCountIsRefused() {
		let draft = MeasurementDraft(target: "example.com, example.org", limit: .max)

		#expect(throws: MeasurementDraft.Issue.self) {
			_ = try draft.requests(maximumLimit: 50)
		}
	}

	@Test("A huge typed probe count costs a schedule the most tests without crashing")
	func hugeProbeCountInScheduleCost() {
		let draft = MeasurementDraft(target: "example.com, example.org", limit: .max)
		let cost = ScheduleCost(draft: draft, interval: ScheduleInterval(minutes: 60))

		#expect(cost.testsPerRun == .max)
		#expect(cost.testsPerHour > 0)
	}
}
