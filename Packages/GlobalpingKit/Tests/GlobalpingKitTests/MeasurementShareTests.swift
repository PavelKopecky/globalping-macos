import Foundation
import Testing
@testable import GlobalpingKit

/// The expected outputs in `Fixtures/share/expected` come from running the website's results-share component in Node
/// on the same measurements, as it behaves for a shared link (`Scripts/generate-share-expectations.cjs`, which also
/// lists the three website bugs the port fixes).
@Suite("Measurement share")
struct MeasurementShareTests {
	struct Case: CustomTestStringConvertible, Sendable {
		let expected: String
		let measurements: [String]

		var testDescription: String {
			expected
		}
	}

	static let cases = [
		Case(expected: "ping", measurements: ["live/ping"]),
		Case(expected: "ping-twelve", measurements: ["live/breakdown-ping"]),
		// Two targets on the same probes.
		Case(expected: "ping-comparison", measurements: ["live/breakdown-ping", "live/breakdown-ping-compare"]),
		// No locations; offline probes and results without output.
		Case(expected: "ping-offline", measurements: ["breakdown/ping-offline"]),
		Case(expected: "ping-tcp", measurements: ["share/ping-tcp"]),
		Case(expected: "ping-ipv6", measurements: ["share/ping-ipv6"]),
		Case(expected: "traceroute", measurements: ["live/traceroute"]),
		// An IP target, two locations.
		Case(expected: "traceroute-ip", measurements: ["share/traceroute-ip"]),
		Case(expected: "mtr", measurements: ["live/mtr"]),
		Case(expected: "mtr-udp", measurements: ["share/mtr-udp"]),
		// No locations.
		Case(expected: "dns", measurements: ["live/dns"]),
		// A location with its own limit, a query type, resolver and protocol.
		Case(expected: "dns-options", measurements: ["share/dns-options"]),
		Case(expected: "dns-timeout", measurements: ["share/dns-timeout"]),
		Case(expected: "dns-trace", measurements: ["live/dns-trace"]),
		// A trace with an IP version, failed.
		Case(expected: "dns-trace-failed", measurements: ["share/dns-trace-aaaa"]),
		Case(expected: "http", measurements: ["live/http"]),
		// Headers to quote, host, query with a comma, port and resolver.
		Case(expected: "http-options", measurements: ["share/http-options"]),
		Case(expected: "http-404", measurements: ["share/http-404"]),
		Case(expected: "http-failed", measurements: ["live/http-failed"]),
	]

	private func share(_ measurements: [String]) throws -> MeasurementShare {
		try MeasurementShare(measurements: measurements.map { try Fixtures.data($0) })
	}

	private func expected(_ name: String, extension fileExtension: String) throws -> String {
		String(decoding: try Fixtures.data("share/expected/\(name)", extension: fileExtension), as: UTF8.self)
	}

	@Test("CLI command matches the website", arguments: cases)
	func cliCommand(_ testCase: Case) throws {
		#expect(try share(testCase.measurements).cliCommand == expected(testCase.expected, extension: "cli.txt"))
	}

	@Test("Markdown matches the website", arguments: cases)
	func markdown(_ testCase: Case) throws {
		let markdown = try #require(try share(testCase.measurements).markdown)
		let expected = try expected(testCase.expected, extension: "md")

		// Compared line by line, so a difference points at its line.
		#expect(markdown.split(separator: "\n", omittingEmptySubsequences: false) == expected.split(separator: "\n", omittingEmptySubsequences: false))
	}

	@Test("Links to the measurements, comparisons by both IDs")
	func link() throws {
		#expect(MeasurementShare.link(measurementIDs: ["abc"])?.absoluteString == "https://globalping.io/?measurement=abc")
		#expect(MeasurementShare.link(measurementIDs: ["abc", "def"])?.absoluteString == "https://globalping.io/?measurement=abc,def")
		#expect(MeasurementShare.link(measurementIDs: []) == nil)
		#expect(try share(["live/breakdown-ping", "live/breakdown-ping-compare"]).link?.absoluteString
			== "https://globalping.io/?measurement=244rwk5gLLYg7EKg300021chj,2A2sGvjM6gfN2Dnk100021chj")
	}

	@Test("No Markdown until every measurement has finished")
	func markdownWaitsForTheEnd() throws {
		let inProgress = pingMeasurementJSON(status: "in-progress", results: [#"{"status":"in-progress","rawOutput":"PING"}"#])
		let share = try MeasurementShare(measurements: [Data(inProgress.utf8)])

		#expect(share.markdown == nil)
		#expect(share.cliCommand == "globalping ping example.com --limit 1")
	}

	@Test("Quotes shell arguments like the website")
	func quoting() {
		#expect(MeasurementShare.quotedShellArgument("Europe", always: false) == "Europe")
		#expect(MeasurementShare.quotedShellArgument("North America", always: false) == "\"North America\"")
		#expect(MeasurementShare.quotedShellArgument("a!b $x `y` \"z\" \\") == #""a"\!"b \$x \`y\` \"z\" \\""#)
	}
}

@Suite("JSON value")
struct JSONValueTests {
	@Test("Keeps the order of object keys")
	func keyOrder() throws {
		let value = try JSONValue(parsing: Data(#"{"b":1,"a":{"z":true,"y":null},"c":[1.5,"xé\n"]}"#.utf8))

		#expect(value.members.map(\.key) == ["b", "a", "c"])
		#expect(value["a"]?.members.map(\.key) == ["z", "y"])
		#expect(value["c"] == .array([.number(1.5), .string("xé\n")]))
		#expect(value["b"]?.javaScriptString == "1")
	}

	@Test("Splits and joins arrays of bodies byte for byte")
	func arrayElements() throws {
		let bodies = [Data(#"{"id":"a", "x": [1, 2]}"#.utf8), Data(#"{"id":"b"}"#.utf8)]
		let joined = JSONValue.array(joining: bodies)

		#expect(try JSONValue.elements(ofArray: joined) == bodies)
		#expect(try JSONValue.elements(ofArray: Data(" [ ] ".utf8)) == [])
	}

	@Test("Rejects invalid JSON")
	func invalid() {
		#expect(throws: JSONValue.ParseError.self) { try JSONValue(parsing: Data(#"{"a":1,}"#.utf8)) }
		#expect(throws: JSONValue.ParseError.self) { try JSONValue(parsing: Data(#"[1] 2"#.utf8)) }
	}
}
