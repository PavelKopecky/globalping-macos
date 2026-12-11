import Foundation
import Testing
@testable import GlobalpingKit

/// The expected outputs in `Fixtures/http-size/expected` come from running the website's `http-size.js` and
/// `splitIPv6` in Node on the same fixtures and addresses (`Scripts/generate-http-size-expectations.cjs`).
@Suite("HTTP size")
struct HttpSizeTests {
	struct Case: CustomTestStringConvertible, Sendable {
		let expected: String
		let measurements: [String]

		var testDescription: String {
			expected
		}
	}

	struct Expected: Decodable {
		struct Size: Decodable, Equatable {
			let value: Int
			let text: String
		}

		let mode: String
		let title: String
		let sizes: [[Size?]]
	}

	static let cases = [
		// A gzipped body: the header gives the encoded size.
		Case(expected: "content-length", measurements: ["live/http"]),
		// Six results of measurement 2hRVAM6DrasC6gNKC00321WNQ; two probes got no Content-Length.
		Case(expected: "content-length-partial", measurements: ["http-size/content-length-partial"]),
		// Header names in other cases; a result with a body but no header gets no size.
		Case(expected: "content-length-mixed-case", measurements: ["http-size/mixed-case"]),
		// Arrays of equal and differing values, padded, listed and hexadecimal values.
		Case(expected: "content-length-arrays", measurements: ["breakdown/http-explicit"]),
		// Differing, empty and invalid values only, so the bodies are counted.
		Case(expected: "differing-array", measurements: ["http-size/differing-array"]),
		// No header, bodies; one cut off.
		Case(expected: "body", measurements: ["breakdown/http-inferred"]),
		// Multi-byte characters, a CRLF blank line, a blank line inside the body, an empty body.
		Case(expected: "non-ascii", measurements: ["http-size/non-ascii"]),
		// A cut-off body of 10,000 UTF-16 code units with multi-byte characters; a short body of a cut-off response.
		Case(expected: "truncated", measurements: ["http-size/truncated"]),
		Case(expected: "truncated-spec", measurements: ["spec/measurement-http"]),
		// Five results of measurement 2IUgDhR1ha7cYW8NG00321TkH: HEAD, no Content-Length.
		Case(expected: "no-body", measurements: ["http-size/head-no-body"]),
		Case(expected: "failed", measurements: ["live/http-failed"]),
		// The second target's Content-Length decides the mode for both.
		Case(expected: "two-targets", measurements: ["http-size/non-ascii", "http-size/mixed-case"]),
	]

	private static func http(_ result: TestResult) -> HttpResult? {
		if case .finished(.http(let http)) = result { http } else { nil }
	}

	@Test("Sizes responses like the website", arguments: cases)
	func sizes(_ testCase: Case) throws {
		let measurements = try testCase.measurements.map { try Fixtures.measurement($0) }
		let expected = try JSONDecoder().decode(Expected.self, from: Fixtures.data("http-size/expected/\(testCase.expected)"))
		let mode = HttpSizeMode(results: measurements.flatMap(\.results).map(\.result))

		let modeName = switch mode {
			case .contentLength: "content-length"
			case .bytes: "bytes"
			case .none: "none"
		}

		#expect(modeName == expected.mode)
		#expect(mode.title == expected.title)

		let sizes = measurements.map { measurement in
			measurement.results.map { result in
				Self.http(result.result)?.size(in: mode).map { Expected.Size(value: $0.bytes, text: $0.text) }
			}
		}

		#expect(sizes == expected.sizes)
	}

	@Test("Marks only cut-off bodies as truncated")
	func truncation() throws {
		let results = try Fixtures.measurement("http-size/truncated").results.compactMap { Self.http($0.result) }

		#expect(results.map(\.truncated) == [true, true])
		#expect(results.map { $0.size(in: .bytes)?.isTruncated } == [true, false])
		#expect(results.map { $0.size(in: .none) } == [nil, nil])
	}

	@Test("Splits HTTP raw output like extractHttpRawOutput", arguments: [
		("a\r\n\r\nb", "a", "b"), ("a\n\r\nb\n\nc", "a", "b\n\nc"), ("a\r\r\n\nb", "a\r", "b"), ("H: 1\n\n", "H: 1", ""),
		("abc", "abc", ""), ("\n\nbody", "", "body"),
	])
	func httpRawOutput(_ rawOutput: String, headers: String, body: String) {
		let split = HttpRawOutput(rawOutput)

		#expect(split.headers == headers)
		#expect(split.body == body)
	}
}

@Suite("Address lines")
struct AddressLinesTests {
	@Test("Splits addresses like splitIPv6", arguments: [
		// The website's example.
		"2a00:1450:4001:82b::200e",
		"2001:db8:85a3:0:0:8a2e:370:7334",
		// An empty fourth group: split after the third.
		"2001:db8:1::2:3",
		// The empty group comes earlier, so the fourth group is not empty.
		"2001:db8::1:2:3",
		"1:2:3:4:5::",
		// Four groups or fewer stay on one line.
		"2606:4700::6810:84e5",
		"2001:db8::1",
		"::ffff:192.0.2.1",
		"::",
		"fe80::1%en0",
		"192.0.2.1",
		"",
	])
	func split(_ address: String) throws {
		let expected = try JSONDecoder().decode([String: [String]].self, from: Fixtures.data("http-size/expected/ipv6"))

		#expect(AddressLines.split(address) == expected[address])
	}
}
