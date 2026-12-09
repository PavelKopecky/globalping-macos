import Foundation

/// Why a probe has no usable timing: the website's `getFailure` in `measurement-breakdown.js`.
enum BreakdownFailure: Sendable, Hashable {
	case failed(FailureSource?)
	/// The test finished without a timing ("time out" on the website).
	case timeout

	/// `getGpFailureStatusText` for failed tests.
	var text: String {
		switch self {
			case .failed(.target): "Target error"
			case .failed(.resolver): "Resolver error"
			case .failed(.internal): "Internal error"
			case .failed(nil): "Error"
			case .timeout: "Timeout"
		}
	}
}

/// One probe's figures for one target: the fields of the website's prepared `statsPerTarget` entries that the
/// breakdown reads, as `parseTargetStats`, `getResponseStats` and `getLastHopTimingStats` in `_index.html` build them.
struct BreakdownTargetStats: Sendable, Hashable {
	/// Round-trip or total times in milliseconds.
	struct Timing: Sendable, Hashable {
		let min: Double
		let avg: Double
		let max: Double

		/// DNS and HTTP have one total time per probe.
		init(total: Double) {
			self.init(min: total, avg: total, max: total)
		}

		init(min: Double, avg: Double, max: Double) {
			self.min = min
			self.avg = avg
			self.max = max
		}
	}

	var isOffline = false
	var failure: BreakdownFailure?
	/// Ping: the packet statistics; traceroute: the last hop's replies; MTR: the last hop's statistics;
	/// DNS and HTTP: the total time. `nil` when there is no timing.
	var timing: Timing?
	/// Ping and MTR (last hop): packet loss in percent.
	var packetLoss: Double?
	/// Simple DNS queries: the status name.
	var dnsStatus: String?
	/// DNS: the number of answers when the response has a status name (traced queries: a resolver).
	var dnsAnswerCount: Int?
	var httpStatus: Int?
	var httpSize: HttpBodySize?
	var hasUnauthorizedCertificate = false

	init(result: TestResult, httpSizeMode: HttpBodySize.Mode) {
		switch result {
			case .inProgress:
				break
			case .offline:
				isOffline = true
			case .failed(_, let failureSource):
				failure = .failed(failureSource)
			case .finished(let finished):
				read(finished, httpSizeMode: httpSizeMode)

				if timing == nil {
					failure = .timeout
				}
		}
	}

	private mutating func read(_ finished: FinishedTestResult, httpSizeMode: HttpBodySize.Mode) {
		switch finished {
			case .ping(let ping):
				if let min = ping.stats.min, let avg = ping.stats.avg, let max = ping.stats.max {
					timing = Timing(min: min, avg: avg, max: max)
				}

				packetLoss = ping.stats.loss
			case .traceroute(let traceroute):
				let rtts = traceroute.hops.last?.timings.map(\.rtt) ?? []

				if let min = rtts.min(), let max = rtts.max() {
					timing = Timing(min: min, avg: rtts.reduce(0, +) / Double(rtts.count), max: max)
				}
			case .mtr(let mtr):
				let stats = mtr.hops.last?.stats

				if let min = stats?.min, let avg = stats?.avg, let max = stats?.max {
					timing = Timing(min: min, avg: avg, max: max)
				}

				packetLoss = stats?.loss
			case .dns(.simple(let response, _)):
				timing = Timing(total: response.timings.total)
				dnsStatus = response.statusCodeName

				if let name = response.statusCodeName, !name.isEmpty {
					dnsAnswerCount = response.answers.count
				}
			case .dns(.trace(let hops, _)):
				if let lastHop = hops.last {
					timing = Timing(total: lastHop.timings.total)

					if !lastHop.resolver.isEmpty {
						dnsAnswerCount = lastHop.answers.count
					}
				}
			case .http(let http):
				timing = http.timings.total.map { Timing(total: Double($0)) }
				httpStatus = http.statusCode
				httpSize = HttpBodySize(http, mode: httpSizeMode)
				hasUnauthorizedCertificate = http.tls?.authorized == false
		}
	}
}

/// The size of an HTTP response, ported from the website's `http-size.js`.
struct HttpBodySize: Sendable, Hashable {
	/// One mode for all targets, like the CLI: `Content-Length` is the encoded size, so it never mixes with decoded
	/// body sizes. The website's `getHttpSizeMode`.
	enum Mode: Sendable, Hashable {
		case contentLength
		/// The UTF-8 size of the body in `rawOutput`.
		case bytes
		case none

		init(results: [TestResult]) {
			let finished = results.compactMap { result -> HttpResult? in
				if case .finished(.http(let http)) = result { http } else { nil }
			}

			if finished.contains(where: { HttpBodySize.contentLength(of: $0.headers) != nil }) {
				self = .contentLength
			} else if finished.contains(where: { !HttpBodySize.body(of: $0).isEmpty }) {
				self = .bytes
			} else {
				self = .none
			}
		}

		/// The website's `getHttpSizeLabel`.
		var label: String {
			self == .bytes ? "Bytes" : "Content length"
		}
	}

	/// The probe cuts response bodies to this many UTF-16 code units.
	static let bodyLengthLimit = 10_000

	let value: Int
	/// Such as `1172 B`, or `10000+ B` for a body the probe cut off.
	let text: String

	/// The website's `getHttpSize` for a finished result; `nil` when the mode gives it no size.
	init?(_ http: HttpResult, mode: Mode) {
		switch mode {
			case .contentLength:
				guard let value = Self.contentLength(of: http.headers) else {
					return nil
				}

				self.value = value
				text = "\(value) B"
			case .bytes:
				let body = Self.body(of: http)

				guard !body.isEmpty else {
					return nil
				}

				let isCut = http.truncated && body.utf16.count >= Self.bodyLengthLimit
				value = body.utf8.count
				text = "\(value)\(isCut ? "+" : "") B"
			case .none:
				return nil
		}
	}

	/// The `Content-Length` header as a whole number; repeated headers must agree.
	static func contentLength(of headers: [String: HttpHeaderValue]) -> Int? {
		let lengths = headers["content-length"]?.values.map(parseContentLength) ?? []

		guard let first = lengths.first, lengths.allSatisfy({ $0 != nil && $0 == first }) else {
			return nil
		}

		return first
	}

	private static func parseContentLength(_ value: String) -> Int? {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

		guard !trimmed.isEmpty, trimmed.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else {
			return nil
		}

		return Int(trimmed)
	}

	/// The body part of `rawOutput`: the website reads the body from there, not from `rawBody`.
	static func body(of http: HttpResult) -> String {
		HttpRawOutput(http.rawOutput).body
	}
}

/// HTTP `rawOutput` split at the first blank line, ported from `extractHttpRawOutput`.
struct HttpRawOutput: Sendable, Hashable {
	let headers: String
	let body: String

	init(_ rawOutput: String) {
		let scalars = Array(rawOutput.unicodeScalars)

		// The first match of /(?:\r?\n){2}/.
		func lineBreak(at index: Int) -> Int? {
			if index < scalars.count, scalars[index] == "\n" {
				return index + 1
			}

			if index + 1 < scalars.count, scalars[index] == "\r", scalars[index + 1] == "\n" {
				return index + 2
			}

			return nil
		}

		for start in scalars.indices {
			if let end = lineBreak(at: start).flatMap(lineBreak(at:)) {
				headers = String(String.UnicodeScalarView(scalars[..<start]))
				body = String(String.UnicodeScalarView(scalars[end...]))

				return
			}
		}

		headers = rawOutput
		body = ""
	}
}
