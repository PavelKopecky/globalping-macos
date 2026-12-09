import Foundation

/// Figures across all probes of one measurement, for the header of a result view: the spread of the headline
/// latencies (see `ResultSummary`), packet loss, hop counts and how many probes failed.
public struct ResultStatistics: Sendable, Hashable {
	public let probeCount: Int
	/// Probes whose test finished, failed or went offline.
	public let completedCount: Int
	/// Headline latencies in milliseconds.
	public let fastest: Double?
	public let median: Double?
	public let slowest: Double?
	/// Ping and MTR: the mean packet loss in percent over probes with a result; MTR counts the last hop.
	public let averageLoss: Double?
	/// Traceroute and MTR: the median number of hops.
	public let medianHopCount: Double?
	/// Probes that failed, timed out or got a DNS or HTTP error status.
	public let problemCount: Int

	public init(results: [ProbeResult]) {
		let summaries = results.map { ResultSummary(result: $0.result) }
		let latencies = summaries.compactMap(\.latency).sorted()

		probeCount = results.count
		completedCount = results.count { $0.result.status != .inProgress }
		fastest = latencies.first
		median = Self.median(ofSorted: latencies)
		slowest = latencies.last

		let losses: [Double] = results.compactMap { probeResult in
			switch probeResult.result {
				case .finished(.ping(let ping)): ping.stats.loss
				case .finished(.mtr(let mtr)): mtr.hops.last?.stats.loss
				default: nil
			}
		}

		averageLoss = losses.isEmpty ? nil : losses.reduce(0, +) / Double(losses.count)
		medianHopCount = Self.median(ofSorted: summaries.compactMap(\.hopCount).map(Double.init).sorted())
		problemCount = summaries.count { summary in
			switch summary.headline {
				case .failed, .noTiming: true
				case .inProgress, .offline, .latency: summary.errorStatus != nil
			}
		}
	}

	/// The middle value, or the mean of the two middle values.
	public static func median(ofSorted values: [Double]) -> Double? {
		guard !values.isEmpty else {
			return nil
		}

		let middle = values.count / 2

		return values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
	}
}
