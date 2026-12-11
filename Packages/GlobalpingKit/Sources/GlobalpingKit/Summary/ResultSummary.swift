import Foundation

/// The headline figures for one probe's test, ported from `calcGpTestResTiming` in the globalping.io website.
public struct ResultSummary: Sendable, Hashable {
	public enum Headline: Sendable, Hashable {
		case inProgress
		/// The headline latency in milliseconds, labelled by how it was computed.
		case latency(Double, LatencyKind)
		/// The test finished without a usable timing ("time out" on the website).
		case noTiming
		case failed(FailureSource?)
		case offline
	}

	public enum LatencyKind: Sendable, Hashable {
		/// Ping: the average round-trip time.
		case pingAverage
		/// Traceroute and MTR: the average round-trip time of the last hop.
		case lastHopAverage
		/// DNS and HTTP: the total query or request time.
		case total
	}

	/// A result that finished but should be shown as an error.
	public enum ErrorStatus: Sendable, Hashable {
		/// The DNS status is not `NOERROR`, or there are no answers.
		case dns
		/// The HTTP status code is 400 or higher.
		case http
	}

	/// The DNS response code, by name when the API provides one.
	public enum DnsStatus: Sendable, Hashable {
		case name(String)
		case code(Int)

		/// The response's status by name, else by code; `nil` when it has neither.
		public init?(response: DnsResponse) {
			if let name = response.statusCodeName {
				self = .name(name)
			} else if let code = response.statusCode {
				self = .code(code)
			} else {
				return nil
			}
		}
	}

	public let headline: Headline
	/// Ping: the round-trip time of the last packet, `nil` when no packet came back.
	public private(set) var lastPacketRtt: Double?
	/// Ping: packet loss in percent, rounded to one decimal place.
	public private(set) var packetLoss: Double?
	/// Traceroute and MTR: the number of hops.
	public private(set) var hopCount: Int?
	/// DNS: the number of answers in the final response.
	public private(set) var answerCount: Int?
	public private(set) var dnsStatus: DnsStatus?
	public private(set) var httpStatusCode: Int?
	public private(set) var httpTimings: HttpResult.Timings?
	public private(set) var errorStatus: ErrorStatus?

	init(headline: Headline) {
		self.headline = headline
	}

	/// The headline latency, if there is one.
	public var latency: Double? {
		if case .latency(let value, _) = headline {
			return value
		}

		return nil
	}

	/// The website's one-line text, such as `24 ms`, `178 ms (average)`, `time out` or `failed`.
	public var fullText: String {
		switch headline {
			case .inProgress: "in progress"
			case .noTiming: "time out"
			case .failed: "failed"
			case .offline: "offline"
			case .latency(let value, let kind):
				switch kind {
					case .pingAverage: "\(Self.roundHalfUp(value)) ms"
					case .lastHopAverage: "\(Self.roundHalfUp(value)) ms (average)"
					case .total: "\(Self.roundHalfUp(value)) ms (total)"
				}
		}
	}

	/// JavaScript `Math.round`, which rounds halves towards positive infinity.
	static func roundHalfUp(_ value: Double) -> Int {
		Int((value + 0.5).rounded(.down))
	}
}

extension ResultSummary {
	public init(result: TestResult) {
		switch result {
			case .inProgress:
				self.init(headline: .inProgress)
			case .failed(_, let failureSource):
				self.init(headline: .failed(failureSource))
			case .offline:
				self.init(headline: .offline)
			case .finished(.ping(let ping)):
				self.init(ping: ping)
			case .finished(.traceroute(let traceroute)):
				self.init(traceroute: traceroute)
			case .finished(.dns(let dns)):
				self.init(dns: dns)
			case .finished(.mtr(let mtr)):
				self.init(mtr: mtr)
			case .finished(.http(let http)):
				self.init(http: http)
		}
	}

	private init(ping: PingResult) {
		self.init(headline: ping.stats.avg.map { .latency($0, .pingAverage) } ?? .noTiming)
		lastPacketRtt = ping.timings.last?.rtt
		packetLoss = (ping.stats.loss * 10).rounded(.toNearestOrAwayFromZero) / 10
	}

	private init(traceroute: TracerouteResult) {
		let rtts = traceroute.hops.last?.timings.map(\.rtt) ?? []
		let average = rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)

		// The website rounds the average with `toFixed(3)`, which rounds the exact binary value like `%.3f`.
		self.init(headline: average.map { .latency(Double(String(format: "%.3f", $0))!, .lastHopAverage) } ?? .noTiming)
		hopCount = traceroute.hops.count
	}

	private init(dns: DnsResult) {
		let response = dns.finalResponse
		self.init(headline: response.map { .latency($0.timings.total, .total) } ?? .noTiming)

		let answerCount = response?.answers.count ?? 0
		let dnsStatus = response.flatMap(DnsStatus.init(response:))

		self.answerCount = answerCount
		self.dnsStatus = dnsStatus

		if (dnsStatus != nil && dnsStatus != .name("NOERROR")) || answerCount == 0 {
			errorStatus = .dns
		}
	}

	private init(mtr: MtrResult) {
		self.init(headline: mtr.hops.last?.stats.avg.map { .latency($0, .lastHopAverage) } ?? .noTiming)
		hopCount = mtr.hops.count
	}

	private init(http: HttpResult) {
		self.init(headline: http.timings.total.map { .latency(Double($0), .total) } ?? .noTiming)
		httpStatusCode = http.statusCode
		httpTimings = http.timings

		if http.statusCode >= 400 {
			errorStatus = .http
		}
	}
}
