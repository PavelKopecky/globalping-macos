import Foundation

/// The metrics with min–avg–max summaries: `LATENCY`, `PACKET_LOSS`, `QUERY_TIME` and `RESPONSE_TIME` in
/// `measurement-breakdown.js`.
enum NumericMetric: Sendable, Hashable {
	case latency
	case packetLoss
	case queryTime
	case responseTime

	var unit: BreakdownUnit {
		self == .packetLoss ? .percent : .milliseconds
	}

	func value(_ stats: BreakdownTargetStats) -> Double? {
		self == .packetLoss ? stats.packetLoss : stats.timing?.avg
	}

	/// Latency summarizes each probe's own minimum and maximum; the others its value.
	func bounds(_ stats: BreakdownTargetStats) -> (min: Double, max: Double)? {
		switch self {
			case .latency: stats.timing.map { ($0.min, $0.max) }
			case .packetLoss, .queryTime, .responseTime: value(stats).map { ($0, $0) }
		}
	}

	/// Timings are clustered on a log scale.
	func transformed(_ value: Double) -> Double {
		self == .packetLoss ? value : log1p(value)
	}

	/// Whether two cluster medians, in ascending order, are too close to tell apart.
	func isNegligibleDifference(_ previous: Double, _ current: Double) -> Bool {
		switch self {
			case .packetLoss:
				current - previous < 10
			case .latency, .queryTime, .responseTime:
				current - previous < 10 || current - previous < previous * 0.5
		}
	}

	/// DNS and HTTP totals are whole milliseconds, which the results table shows unformatted.
	func format(_ value: Double) -> String {
		switch self {
			case .latency: BreakdownFormat.timing(value)
			case .packetLoss: BreakdownFormat.tenths(value)
			case .queryTime, .responseTime: BreakdownFormat.wholeNumber(value)
		}
	}
}

/// A value that groups probes: a category label, with a number to sort by when the website sorts numerically.
struct CategoryValue: Sendable, Hashable {
	let label: String
	let number: Double?

	init(_ label: String, number: Double? = nil) {
		self.label = label
		self.number = number
	}

	init(_ number: Int) {
		self.init(String(number), number: Double(number))
	}
}

/// The metrics the inference splits on: `SPLIT_METRICS_BY_TYPE`, which take single per-probe values.
enum SplitMetric: Sendable, Hashable {
	case numeric(NumericMetric)
	/// `FAILURE_SPLIT`: the failure, or `None`.
	case failure
	case dnsStatus
	/// `ZERO_ANSWERS_SPLIT`: whether a response has no answers.
	case zeroAnswers
	case httpStatus
	/// `HTTP_SIZE_SPLIT`: the size in bytes.
	case httpSize

	static func metrics(for type: MeasurementType) -> [SplitMetric] {
		switch type {
			case .ping, .mtr: [.failure, .numeric(.packetLoss), .numeric(.latency)]
			case .traceroute: [.failure, .numeric(.latency)]
			case .dns: [.failure, .dnsStatus, .zeroAnswers, .numeric(.queryTime)]
			case .http: [.failure, .httpStatus, .httpSize, .numeric(.responseTime)]
		}
	}

	func category(_ stats: BreakdownTargetStats) -> CategoryValue? {
		switch self {
			case .numeric: nil
			case .failure: CategoryValue(stats.failure?.text ?? "None")
			case .dnsStatus: stats.dnsStatus.map { CategoryValue($0) }
			case .zeroAnswers: stats.dnsAnswerCount.map { CategoryValue($0 == 0 ? "true" : "false") }
			case .httpStatus: stats.httpStatus.map { CategoryValue($0) }
			case .httpSize: stats.httpSize.map { CategoryValue($0.value) }
		}
	}
}

extension BreakdownMetric {
	enum Kind {
		case numeric(NumericMetric)
		case categorical
		/// Counts the probes with a problem; shown only when some column has one.
		case count
		/// Categorical, with `None` instead of an empty cell; shown only when some column has a failure.
		case failures
	}

	/// `METRICS_BY_TYPE`.
	static func metrics(for type: MeasurementType) -> [BreakdownMetric] {
		switch type {
			case .ping, .mtr: [.latency, .packetLoss, .failures]
			case .traceroute: [.latency, .failures]
			case .dns: [.dnsStatus, .responsesWithoutAnswers, .queryTime, .failures]
			case .http: [.httpStatus, .httpSize, .tlsErrors, .responseTime, .failures]
		}
	}

	var kind: Kind {
		switch self {
			case .latency: .numeric(.latency)
			case .packetLoss: .numeric(.packetLoss)
			case .queryTime: .numeric(.queryTime)
			case .responseTime: .numeric(.responseTime)
			case .dnsStatus, .httpStatus, .httpSize: .categorical
			case .responsesWithoutAnswers, .tlsErrors: .count
			case .failures: .failures
		}
	}

	func label(httpSizeMode: HttpBodySize.Mode) -> String {
		switch self {
			case .latency: "Latency"
			case .packetLoss: "Packet loss"
			case .failures: "Failures"
			case .dnsStatus: "DNS status"
			case .responsesWithoutAnswers: "Responses without answers"
			case .queryTime: "Query time"
			case .httpStatus: "HTTP status"
			case .httpSize: httpSizeMode.label
			case .tlsErrors: "TLS errors"
			case .responseTime: "Response time"
		}
	}

	/// The value of a categorical or failures metric; HTTP sizes show their text and sort by bytes.
	func category(_ stats: BreakdownTargetStats) -> CategoryValue? {
		switch self {
			case .dnsStatus: stats.dnsStatus.map { CategoryValue($0) }
			case .httpStatus: stats.httpStatus.map { CategoryValue($0) }
			case .httpSize: stats.httpSize.map { CategoryValue($0.text, number: Double($0.value)) }
			case .failures: stats.failure.map { CategoryValue($0.text) }
			default: nil
		}
	}

	func isProblem(_ value: CategoryValue) -> Bool {
		switch self {
			case .dnsStatus: value.label != "NOERROR"
			case .httpStatus: (value.number ?? 0) >= 400
			case .failures: true
			default: false
		}
	}

	/// Whether a count metric counts the probe.
	func matches(_ stats: BreakdownTargetStats) -> Bool {
		switch self {
			case .responsesWithoutAnswers: stats.dnsAnswerCount == 0
			case .tlsErrors: stats.hasUnauthorizedCertificate
			default: false
		}
	}

	/// Categories beyond this many are merged into one `+N other …` item.
	var maximumItems: (count: Int, itemName: String)? {
		self == .httpSize ? (3, "size") : nil
	}
}

/// Summarizes each metric per group and target: `buildTargets`, `summarizeMetric` and the summarizers of
/// `measurement-breakdown.js`.
struct BreakdownSummarizer {
	/// The bars span the row's largest value rounded up to one of these steps per order of magnitude.
	private static let scaleSteps: [Double] = [1, 2, 2.5, 5, 10]

	let groups: [BreakdownGroup]
	let type: MeasurementType
	let httpSizeMode: HttpBodySize.Mode

	private struct NumericValues {
		let metric: NumericMetric
		let min: Double
		let avg: Double
		let max: Double
	}

	/// A cell before the row's range scale is known; `nil` stands for an empty cell.
	private enum Summary {
		case numeric(NumericValues)
		case categories([BreakdownCategoryItem])
		case count(Int, isProblem: Bool)
		case noFailures

		/// The website's `hasOccurrences`.
		var hasOccurrences: Bool {
			switch self {
				case .categories: true
				case .count(let count, _): count > 0
				case .numeric, .noFailures: false
			}
		}
	}

	private struct Scale {
		let maximum: Double
		let colorScale: Double
		let label: String
	}

	/// One target per name, in the order of the probes' `stats`.
	func targets(names: [String]) -> [BreakdownTarget] {
		let summarized: [(metric: BreakdownMetric, summariesByTarget: [[Summary?]], scale: Scale?)] = BreakdownMetric
			.metrics(for: type)
			.compactMap { metric in
				let summariesByTarget = names.indices.map { target in
					groups.map { summarize(metric, stats: $0.probes.map { $0.stats[target] }) }
				}

				let summaries = summariesByTarget.flatMap { $0 }.compactMap { $0 }
				let isOptional = switch metric.kind {
					case .count, .failures: true
					case .numeric, .categorical: false
				}

				guard !isOptional || summaries.contains(where: \.hasOccurrences) else {
					return nil
				}

				return (metric, summariesByTarget, scale(for: metric, summaries: summaries))
			}

		return names.enumerated().map { target, name in
			BreakdownTarget(
				name: name,
				rows: summarized
					.filter { $0.summariesByTarget[target].contains { $0 != nil } }
					.map { row(for: $0.metric, summaries: $0.summariesByTarget[target], scale: $0.scale) }
			)
		}
	}

	private func summarize(_ metric: BreakdownMetric, stats: [BreakdownTargetStats]) -> Summary? {
		switch metric.kind {
			case .numeric(let numeric):
				return summarizeNumbers(numeric, stats: stats).map { .numeric($0) }
			case .categorical:
				return summarizeCategories(metric, stats: stats).map { .categories($0) }
			case .count:
				let count = stats.count(where: metric.matches)

				return .count(count, isProblem: count > 0)
			case .failures:
				return summarizeCategories(metric, stats: stats).map { .categories($0) } ?? .noFailures
		}
	}

	private func summarizeNumbers(_ metric: NumericMetric, stats: [BreakdownTargetStats]) -> NumericValues? {
		let measured = stats.filter { metric.value($0) != nil }

		guard !measured.isEmpty else {
			return nil
		}

		return NumericValues(
			metric: metric,
			min: measured.map { metric.bounds($0)!.min }.min()!,
			avg: measured.reduce(0) { $0 + metric.value($1)! } / Double(measured.count),
			max: measured.map { metric.bounds($0)!.max }.max()!
		)
	}

	private func summarizeCategories(_ metric: BreakdownMetric, stats: [BreakdownTargetStats]) -> [BreakdownCategoryItem]? {
		var values: [CategoryValue] = []
		var counts: [String: Int] = [:]

		for value in stats.compactMap(metric.category) {
			if counts[value.label] == nil {
				values.append(value)
			}

			counts[value.label, default: 0] += 1
		}

		guard !values.isEmpty else {
			return nil
		}

		let sorted = BreakdownSorting.stableSorted(values) { lhs, rhs in
			let lhsCount = counts[lhs.label]!
			let rhsCount = counts[rhs.label]!

			if lhsCount != rhsCount {
				return lhsCount > rhsCount ? .orderedAscending : .orderedDescending
			}

			return BreakdownSorting.compareDisplayValues((lhs.label, lhs.number), (rhs.label, rhs.number))
		}

		let items = sorted.map { BreakdownCategoryItem(label: $0.label, count: counts[$0.label]!, isProblem: metric.isProblem($0)) }

		// The website's `limitItems`.
		guard let maximum = metric.maximumItems, items.count > maximum.count else {
			return items
		}

		let others = items[maximum.count...]
		let othersName = others.count == 1 ? maximum.itemName : "\(maximum.itemName)s"

		return items.prefix(maximum.count) + [BreakdownCategoryItem(
			label: "+\(others.count) other \(othersName)",
			count: others.reduce(0) { $0 + $1.count },
			isProblem: false
		)]
	}

	/// `getRangeScale`: bars span the row's largest value, and their colours follow the map's scale, so each value
	/// has its marker's colour.
	private func scale(for metric: BreakdownMetric, summaries: [Summary]) -> Scale? {
		guard case .numeric(let numeric) = metric.kind else {
			return nil
		}

		let maxima = summaries.compactMap { summary -> Double? in
			if case .numeric(let values) = summary { values.max } else { nil }
		}

		guard maxima.contains(where: { $0 > 0 }) else {
			return nil
		}

		let colorScale = numeric.unit == .milliseconds ? LatencyScale.maximumLatency(for: type) : 100
		let largest = max(colorScale, maxima.max()!)
		let magnitude = pow(10, floor(log10(largest)))
		let maximum = Self.scaleSteps.map { $0 * magnitude }.first { $0 >= largest }!

		return Scale(
			maximum: maximum,
			colorScale: colorScale,
			label: "\(ResultSorting.javaScriptString(maximum)) \(numeric.unit.rawValue)"
		)
	}

	/// `toMetricRow`.
	private func row(for metric: BreakdownMetric, summaries: [Summary?], scale: Scale?) -> BreakdownMetricRow {
		let unit: BreakdownUnit? = if case .numeric(let numeric) = metric.kind { numeric.unit } else { nil }

		return BreakdownMetricRow(
			metric: metric,
			label: metric.label(httpSizeMode: httpSizeMode),
			unit: unit,
			scaleLabel: scale?.label,
			cells: summaries.map { summary in
				switch summary {
					case nil: .empty
					case .numeric(let values)?: .numeric(numericSummary(values, scale: scale))
					case .categories(let items)?: .categories(items)
					case .count(let count, let isProblem)?: .count(count, isProblem: isProblem)
					case .noFailures?: .noFailures
				}
			}
		)
	}

	private func numericSummary(_ values: NumericValues, scale: Scale?) -> BreakdownNumericSummary {
		let min = values.metric.format(values.min)
		let avg = values.metric.format(values.avg)
		let max = values.metric.format(values.max)

		return BreakdownNumericSummary(
			min: values.min,
			avg: values.avg,
			max: values.max,
			texts: min == avg && avg == max ? .single(avg) : .range(min: min, avg: avg, max: max),
			isMuted: values.min == 0 && values.avg == 0 && values.max == 0,
			range: scale.map { scale in
				BreakdownRange(
					min: values.min / scale.maximum,
					avg: values.avg / scale.maximum,
					max: values.max / scale.maximum,
					colorScale: scale.colorScale / scale.maximum
				)
			}
		)
	}
}
