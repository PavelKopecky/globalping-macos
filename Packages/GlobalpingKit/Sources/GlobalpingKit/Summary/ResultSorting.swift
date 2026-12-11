import Foundation

/// Result table sorting, ported from `sortGpMeasurementResults` and the sort values built in the
/// website's `prepareRegularResults` and `createTableDataForTarget`.
public enum ResultSorting {
	public enum Key: Sendable, Hashable, CaseIterable {
		/// City, country, continent and network.
		case location
		/// Ping: the share of received packets.
		case quality
		case lastRtt
		case minRtt
		case avgRtt
		case maxRtt
		case hops
		/// DNS and HTTP: the total time.
		case total
		case answers
		case dnsStatus
		case httpStatus
		/// HTTP: the response size, in the mode of all the results being sorted (`HttpSizeMode`).
		case httpSize
	}

	public enum Order: Sendable, Hashable {
		case ascending
		case descending
	}

	/// The keys the website offers for a measurement type, besides `location`.
	public static func keys(for type: MeasurementType) -> Set<Key> {
		switch type {
			case .ping: [.lastRtt, .minRtt, .avgRtt, .maxRtt]
			case .traceroute, .mtr: [.lastRtt, .minRtt, .avgRtt, .maxRtt, .hops]
			case .dns: [.dnsStatus, .answers, .total]
			case .http: [.httpStatus, .httpSize, .total]
		}
	}

	/// Returns the results in a stable order. Results without any value for the key (tests in progress, a ping
	/// without packet counts, a response without a size) sort last in both orders. A failed, offline or timed-out
	/// test has a text value for the latency keys, as on the website, so it sorts after the numbers ascending and
	/// before them descending.
	public static func sorted(_ results: [ProbeResult], type: MeasurementType, by key: Key, order: Order) -> [ProbeResult] {
		sortedIndices(of: results, type: type, by: key, order: order).map { results[$0] }
	}

	/// The order of `sorted(_:type:by:order:)` as indices into `results`, for callers that keep other data per
	/// result, such as the results of a comparison target.
	public static func sortedIndices(of results: [ProbeResult], type: MeasurementType, by key: Key, order: Order) -> [Int] {
		let coefficient = order == .descending ? -1.0 : 1.0

		switch key {
			case .location:
				let names = results.map(locationString)

				return names.indices.sorted { lhs, rhs in
					let comparison = coefficient * Double(names[lhs].compare(names[rhs], locale: .current).rawValue)

					return comparison == 0 ? lhs < rhs : comparison < 0
				}
			case .quality:
				// The share of lost packets, negated so that ascending quality starts with the most loss, as on the website.
				let values = results.map { result -> Value? in
					guard let (drop, total) = pingPacketCounts(result), total != 0 else {
						return nil
					}

					return .number(-Double(drop) / Double(total))
				}

				return sortedIndices(by: values, coefficient: coefficient)
			default:
				let httpSizeMode = key == .httpSize
					? HttpSizeMode(results: results.map(\.result))
					: .none

				let values = results.map { sortValue(of: $0, type: type, key: key, httpSizeMode: httpSizeMode) }

				guard values.contains(where: { $0 != nil }) else {
					return Array(results.indices)
				}

				return sortedIndices(by: values, coefficient: coefficient)
		}
	}

	/// A sort value as the website stores it: a number, or text such as `time out` and `NOERROR`.
	enum Value: Equatable {
		case number(Double)
		case text(String)
		/// The key exists for this result but has no value; it sorts last.
		case missing
	}

	/// The result's value for a key, or `nil` when the result has no such key (in-progress results, other types).
	/// `httpSizeMode` is the mode of all the results being sorted, for `httpSize`.
	static func sortValue(of probeResult: ProbeResult, type: MeasurementType, key: Key, httpSizeMode: HttpSizeMode) -> Value? {
		let result = probeResult.result

		guard result.status != .inProgress, keys(for: type).contains(key) else {
			return nil
		}

		let summary = ResultSummary(result: result)
		let noTiming = Value.text("time out")

		func number(_ value: Double?, orElse fallback: Value) -> Value {
			value.map { .number($0) } ?? fallback
		}

		func headlineValue() -> Value {
			switch summary.headline {
				case .latency(let value, _): .number(value)
				case .noTiming, .inProgress: noTiming
				case .failed: .text("failed")
				case .offline: .text("offline")
			}
		}

		switch type {
			case .ping:
				let ping: PingResult? = if case .finished(.ping(let ping)) = result { ping } else { nil }

				return switch key {
					case .lastRtt:
						if ping != nil { number(summary.lastPacketRtt, orElse: noTiming) } else { .missing }
					case .minRtt: number(ping?.stats.min, orElse: noTiming)
					case .avgRtt: headlineValue()
					case .maxRtt: number(ping?.stats.max, orElse: noTiming)
					default: nil
				}
			case .traceroute:
				let hops: [TracerouteResult.Hop] = if case .finished(.traceroute(let traceroute)) = result {
					traceroute.hops
				} else {
					[]
				}

				let rtts = hops.last?.timings.map(\.rtt) ?? []
				// A last hop without replies counts as timed out when other hops sent packets.
				let lastHopTimedOut = rtts.isEmpty && hops.contains { !$0.timings.isEmpty }

				return switch key {
					case .lastRtt: number(rtts.last, orElse: lastHopTimedOut ? noTiming : .missing)
					case .minRtt: number(rtts.min(), orElse: noTiming)
					case .avgRtt: number(rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count), orElse: noTiming)
					case .maxRtt: number(rtts.max(), orElse: noTiming)
					case .hops: .number(Double(summary.hopCount ?? 0))
					default: nil
				}
			case .mtr:
				let lastHop: MtrResult.Hop? = if case .finished(.mtr(let mtr)) = result { mtr.hops.last } else { nil }

				return switch key {
					case .lastRtt:
						if let lastHop, let rtt = lastHop.timings.last?.rtt {
							.number(rtt)
						} else if let lastHop, lastHop.timings.isEmpty, lastHop.stats.total > 0 {
							noTiming
						} else {
							.missing
						}
					case .minRtt: number(lastHop?.stats.min, orElse: noTiming)
					case .avgRtt: headlineValue()
					case .maxRtt: number(lastHop?.stats.max, orElse: noTiming)
					case .hops: .number(Double(summary.hopCount ?? 0))
					default: nil
				}
			case .dns:
				let response: DnsResponse? = if case .finished(.dns(let dns)) = result { dns.finalResponse } else { nil }

				return switch key {
					case .dnsStatus:
						if let code = response?.statusCode {
							.number(Double(code))
						} else if let name = response?.statusCodeName {
							.text(name)
						} else {
							.missing
						}
					case .answers: .number(Double(response?.answers.count ?? 0))
					case .total: number(response?.timings.total, orElse: .missing)
					default: nil
				}
			case .http:
				let http: HttpResult? = if case .finished(.http(let http)) = result { http } else { nil }

				return switch key {
					case .httpStatus: number(http.map { Double($0.statusCode) }, orElse: .missing)
					case .httpSize: number(http?.size(in: httpSizeMode).map { Double($0.bytes) }, orElse: .missing)
					case .total: number(http?.timings.total.map(Double.init), orElse: .missing)
					default: nil
				}
		}
	}

	/// The website's `compareValues`: numbers numerically, anything involving text with a numeric collation,
	/// and missing values last regardless of the order.
	static func compare(_ lhs: Value?, _ rhs: Value?, coefficient: Double) -> Double {
		let lhs = lhs ?? .missing
		let rhs = rhs ?? .missing

		switch (lhs, rhs) {
			case (.missing, .missing): return 0
			case (.missing, _): return 1
			case (_, .missing): return -1
			case (.number(let l), .number(let r)): return coefficient * (l - r)
			default:
				let comparison = text(lhs).localizedStandardCompare(text(rhs))

				return coefficient * Double(comparison.rawValue)
		}
	}

	private static func text(_ value: Value) -> String {
		switch value {
			case .number(let number): javaScriptString(number)
			case .text(let string): string.lowercased()
			case .missing: ""
		}
	}

	/// Formats a number like JavaScript's `String(number)` for the values that occur here.
	static func javaScriptString(_ number: Double) -> String {
		if number.rounded() == number, abs(number) < 1e15 {
			return String(Int(number))
		}

		return String(number)
	}

	private static func locationString(_ result: ProbeResult) -> String {
		let location = result.probe.location

		return "\(location.city)\(location.country)\(location.continent.rawValue)\(location.network)"
	}

	private static func pingPacketCounts(_ result: ProbeResult) -> (drop: Int, total: Int)? {
		if case .finished(.ping(let ping)) = result.result {
			return (ping.stats.drop, ping.stats.total)
		}

		return nil
	}

	/// The indices of `values` in their order, equal values in their original order.
	private static func sortedIndices(by values: [Value?], coefficient: Double) -> [Int] {
		values.indices.sorted { lhs, rhs in
			let comparison = compare(values[lhs], values[rhs], coefficient: coefficient)

			return comparison == 0 ? lhs < rhs : comparison < 0
		}
	}
}
