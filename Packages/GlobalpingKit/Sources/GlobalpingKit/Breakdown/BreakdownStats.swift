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
	var httpSize: HttpSize?
	var hasUnauthorizedCertificate = false

	init(result: TestResult, httpSizeMode: HttpSizeMode) {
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

	private mutating func read(_ finished: FinishedTestResult, httpSizeMode: HttpSizeMode) {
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
				httpSize = http.size(in: httpSizeMode)
				hasUnauthorizedCertificate = http.tls?.authorized == false
		}
	}
}
