import Foundation
import Testing
@testable import GlobalpingKit

@Suite("Measurement draft")
struct MeasurementDraftTests {
	private func json(_ request: MeasurementRequest) throws -> [String: Any] {
		let data = try JSONEncoder().encode(request)

		return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
	}

	@Test func pingUsesWebsiteDefaults() throws {
		let draft = MeasurementDraft(type: .ping, target: "cdn.jsdelivr.net", location: "Europe, Japan")
		let request = try #require(try draft.requests(maximumLimit: 50).first)
		let body = try json(request)

		#expect(body["type"] as? String == "ping")
		#expect(body["limit"] as? Int == 10)
		#expect(body["inProgressUpdates"] as? Bool == true)
		#expect(body["measurementOptions"] as? [String: AnyHashable] == ["packets": 3, "protocol": "ICMP"])
		#expect(request.locations == .list([.magic("Europe"), .magic("Japan")]))
	}

	@Test func emptyLocationIsWorld() throws {
		let request = try #require(try MeasurementDraft(target: "example.com").requests(maximumLimit: 50).first)

		#expect(request.locations == .list([.magic("World")]))
	}

	@Test func portIsSentOnlyWhereItApplies() throws {
		var draft = MeasurementDraft(type: .ping, target: "example.com")
		draft.ping.port = 443
		#expect(try draft.requests(maximumLimit: 50)[0].options == .ping(PingOptions(packets: 3, protocol: .icmp)))

		draft.ping.protocol = .tcp
		#expect(try draft.requests(maximumLimit: 50)[0].options == .ping(PingOptions(packets: 3, protocol: .tcp, port: 443)))

		draft.type = .mtr
		draft.mtr.protocol = .udp
		#expect(try draft.requests(maximumLimit: 50)[0].options == .mtr(MtrOptions(packets: 3, protocol: .udp, port: 80)))

		draft.type = .traceroute
		draft.traceroute.protocol = .udp
		#expect(try draft.requests(maximumLimit: 50)[0].options == .traceroute(TracerouteOptions(protocol: .udp)))
	}

	@Test func ipVersionOnlyWhenEveryTargetIsAHostname() throws {
		var draft = MeasurementDraft(type: .ping, target: "192.0.2.1, example.com")
		draft.ipVersion = .v6

		let mixed = try draft.requests(maximumLimit: 50)

		#expect(mixed.map(\.target) == ["192.0.2.1", "example.com"])
		#expect(mixed.allSatisfy { $0.options == .ping(PingOptions(packets: 3, protocol: .icmp)) })

		draft.target = "example.com, example.org"

		#expect(try draft.requests(maximumLimit: 50).allSatisfy { $0.options == .ping(PingOptions(packets: 3, protocol: .icmp, ipVersion: .v6)) })
	}

	@Test func dnsIPVersionFollowsTheResolver() throws {
		var draft = MeasurementDraft(type: .dns, target: "example.com")
		draft.ipVersion = .v6
		draft.dns.resolver = " 1.1.1.1 "
		#expect(try draft.requests(maximumLimit: 50)[0].options == .dns(DnsOptions(query: .init(type: .a), resolver: "1.1.1.1", protocol: .udp, port: 53, trace: false)))

		draft.dns.resolver = "dns.google"
		#expect(try draft.requests(maximumLimit: 50)[0].options == .dns(DnsOptions(query: .init(type: .a), resolver: "dns.google", protocol: .udp, port: 53, ipVersion: .v6, trace: false)))
	}

	@Test func httpHeadersAndPastedURL() throws {
		var draft = MeasurementDraft(type: .http, target: "http://example.com:8080/a/b?x=1&y=2")
		draft.httpHeaders = "Accept: text/html\n\n  X-Test :  1 "

		let request = try #require(try draft.requests(maximumLimit: 50).first)
		let expected = HttpOptions(
			request: .init(path: "/a/b", query: "x=1&y=2", method: .get, headers: ["Accept": "text/html", "X-Test": "1"]),
			protocol: .http,
			port: 8080
		)

		#expect(request.target == "example.com")
		#expect(request.options == .http(expected))
	}

	@Test func issues() {
		func issue(_ draft: MeasurementDraft) -> MeasurementDraft.Field? {
			do {
				_ = try draft.requests(maximumLimit: 50)
				return nil
			} catch {
				return error.field
			}
		}

		#expect(issue(MeasurementDraft(target: " , ")) == .target)
		#expect(issue(MeasurementDraft(target: "a.com, b.com, c.com")) == .target)
		#expect(issue(MeasurementDraft(target: "a.com", limit: 51)) == .limit)
		#expect(issue(MeasurementDraft(target: "a.com", location: "a+b+c+d+e")) == .location)

		var draft = MeasurementDraft(type: .http, target: "a.com")
		draft.httpHeaders = "no colon"
		#expect(issue(draft) == .headers)

		draft = MeasurementDraft(type: .mtr, target: "a.com")
		draft.mtr.packets = 17
		#expect(issue(draft) == .packets)
	}

	@Test func validationParametersMapToFields() {
		let (byField, other) = MeasurementDraft.Field.issues(fromValidationParameters: [
			"target": #""target" does not match any of the allowed types"#,
			"locations.1.magic": #""locations[1].magic" length must be less than or equal to 128 characters long"#,
			"measurementOptions.request.headers.x": #""measurementOptions.request.headers.x" must be a string"#,
			"measurementOptions.query.type": #""measurementOptions.query.type" must be one of [A, AAAA]"#,
			"measurement": #"\"measurement\" does not match any of the allowed types"#,
		])

		#expect(byField[.target] == "Target does not match any of the allowed types.")
		#expect(byField[.location] == "Magic length must be less than or equal to 128 characters long.")
		#expect(byField[.headers] == "X must be a string.")
		#expect(byField[.queryType] == "Type must be one of [A, AAAA].")
		#expect(other == ["Measurement does not match any of the allowed types."])
	}
}
