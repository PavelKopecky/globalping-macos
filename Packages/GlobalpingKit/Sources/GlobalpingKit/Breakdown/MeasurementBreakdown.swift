import Foundation

/// How a measurement's results differ between groups of probes, ported from `buildMeasurementBreakdown` in the
/// website's `measurement-breakdown.js`. With two or more requested locations, each location is a column; otherwise
/// the columns are inferred from a clear split in the results that lines up with the probes' locations, networks
/// or ASNs (`measurement-breakdown-inference.js`).
public struct MeasurementBreakdown: Sendable, Hashable {
	public enum Grouping: Sendable, Hashable {
		case location
		case network
		case asn

		public var title: String {
			switch self {
				case .location: "Location breakdown"
				case .network: "Network breakdown"
				case .asn: "ASN breakdown"
			}
		}
	}

	public let grouping: Grouping
	/// Probes left out because they were offline for at least one target.
	public let offlineCount: Int
	public let columns: [BreakdownColumn]
	/// One per target, in the order of the measurements.
	public let targets: [BreakdownTarget]

	public var title: String {
		grouping.title
	}
}

public struct BreakdownColumn: Sendable, Hashable {
	/// A requested location's label (see `LocationMatching.label(for:)`), or an inferred group such as `Europe`,
	/// `AS3320` or `Other networks`.
	public let label: String
	public let probeCount: Int
}

public struct BreakdownTarget: Sendable, Hashable {
	public let name: String
	/// Only the metrics with a value for this target.
	public let rows: [BreakdownMetricRow]
}

public enum BreakdownMetric: Sendable, Hashable {
	case latency
	case packetLoss
	case failures
	case dnsStatus
	case responsesWithoutAnswers
	case queryTime
	case httpStatus
	case httpSize
	case tlsErrors
	case responseTime
}

public enum BreakdownUnit: String, Sendable, Hashable {
	case milliseconds = "ms"
	case percent = "%"
}

public struct BreakdownMetricRow: Sendable, Hashable {
	public let metric: BreakdownMetric
	/// Such as `Latency`; the HTTP size label follows the size mode (`Content length` or `Bytes`).
	public let label: String
	/// Numeric metrics only.
	public let unit: BreakdownUnit?
	/// The value at the right end of the range bars, such as `200 ms`; `nil` when the row has no bars.
	public let scaleLabel: String?
	/// One per column.
	public let cells: [BreakdownCell]

	/// Whether any cell shows a min–avg–max range rather than a single value.
	public var showsOrder: Bool {
		cells.contains { cell in
			if case .numeric(let summary) = cell, case .range = summary.texts {
				return true
			}

			return false
		}
	}
}

public enum BreakdownCell: Sendable, Hashable {
	case numeric(BreakdownNumericSummary)
	/// The values by count, most frequent first.
	case categories([BreakdownCategoryItem])
	/// Probes with a problem, such as an unauthorized TLS certificate.
	case count(Int, isProblem: Bool)
	/// The failures row of a column without failures ("None").
	case noFailures
	/// No probe in the column has a value ("—").
	case empty

	/// The website shows these cells dimmed.
	public var isMuted: Bool {
		switch self {
			case .numeric(let summary): summary.isMuted
			case .categories: false
			case .count(let count, _): count == 0
			case .noFailures, .empty: true
		}
	}
}

public struct BreakdownNumericSummary: Sendable, Hashable {
	public enum Texts: Sendable, Hashable {
		/// The minimum, average and maximum format the same.
		case single(String)
		case range(min: String, avg: String, max: String)
	}

	public let min: Double
	public let avg: Double
	public let max: Double
	/// Formatted like the results table, without units.
	public let texts: Texts
	/// All three values are zero.
	public let isMuted: Bool
	/// `nil` when no cell of the row has a value above zero.
	public let range: BreakdownRange?
}

/// Positions on a row's range bar, as fractions of its scale (`scaleLabel`).
public struct BreakdownRange: Sendable, Hashable {
	public let min: Double
	public let avg: Double
	public let max: Double
	/// Where the latency colour scale reaches its slowest colour (`LatencyScale`), or 100 % for packet loss.
	public let colorScale: Double
}

public struct BreakdownCategoryItem: Sendable, Hashable {
	/// Such as `NOERROR`, `200`, `1172 B`, `Target error` or `+2 other sizes`.
	public let label: String
	public let count: Int
	public let isProblem: Bool
}

extension MeasurementBreakdown {
	/// The website shows a breakdown with at least this many online probes.
	static let minimumOnlineProbes = 10

	/// Builds the breakdown of finished measurements, one per target. Comparison measurements run the later targets
	/// on the first measurement's probes, so their results line up by index. The requested locations are the first
	/// measurement's `locations`.
	///
	/// Returns `nil` when the website shows no breakdown: a measurement is not finished, fewer than 10 probes are
	/// online, fewer than two requested locations have probes, or no split is found. Also when the measurements
	/// have different numbers of results, so they cannot line up.
	public init?(measurements: [MeasurementResponse]) {
		guard let first = measurements.first,
			measurements.allSatisfy({ $0.status == .finished && $0.results.count == first.results.count })
		else {
			return nil
		}

		let type = first.type
		let httpSizeMode = type == .http
			? HttpBodySize.Mode(results: measurements.flatMap { $0.results.map(\.result) })
			: .none

		let probes = first.results.indices.map { index in
			BreakdownProbe(
				id: index,
				probe: first.results[index].probe,
				stats: measurements.map { BreakdownTargetStats(result: $0.results[index].result, httpSizeMode: httpSizeMode) }
			)
		}

		let onlineProbes = probes.filter { probe in !probe.stats.contains(where: \.isOffline) }

		guard onlineProbes.count >= Self.minimumOnlineProbes else {
			return nil
		}

		let locations = first.locations ?? []
		let split = locations.count <= 1
			? BreakdownInference.split(onlineProbes, metrics: SplitMetric.metrics(for: type), targetCount: measurements.count)
			: Self.locationSplit(onlineProbes, locations: locations)

		guard let split else {
			return nil
		}

		grouping = split.grouping
		offlineCount = probes.count - onlineProbes.count
		columns = split.groups.map { BreakdownColumn(label: $0.label, probeCount: $0.probes.count) }
		targets = BreakdownSummarizer(groups: split.groups, type: type, httpSizeMode: httpSizeMode)
			.targets(names: measurements.map(\.target))
	}

	/// `getExplicitBreakdown`: one column per requested location with probes, except `World`.
	private static func locationSplit(_ probes: [BreakdownProbe], locations: [MeasurementLocation]) -> BreakdownSplit? {
		let requested = locations.filter { !LocationMatching.isWorld($0) }
		let groups = zip(requested, LocationMatching.probes(probes, matching: requested))
			.map { location, probes in BreakdownGroup(label: LocationMatching.label(for: location), probes: probes) }
			.filter { !$0.probes.isEmpty }

		guard groups.count >= 2 else {
			return nil
		}

		return BreakdownSplit(grouping: .location, groups: BreakdownGroup.sorted(groups))
	}
}

/// A probe's location and its figures per target, in the API's result order.
struct BreakdownProbe: LocatedProbe, Sendable {
	/// The result's index in the measurement.
	let id: Int
	let location: ProbeLocation
	let tags: [String]
	let stats: [BreakdownTargetStats]

	init(id: Int, probe: MeasurementProbe, stats: [BreakdownTargetStats]) {
		self.id = id
		location = probe.location
		tags = probe.tags
		self.stats = stats
	}
}

/// One column's probes, in result order.
struct BreakdownGroup: Sendable {
	let label: String
	let probes: [BreakdownProbe]

	/// The website's `compareGroups` for requested locations: the largest group first, then by label.
	static func sorted(_ groups: [BreakdownGroup]) -> [BreakdownGroup] {
		BreakdownSorting.stableSorted(groups) { lhs, rhs in
			if lhs.probes.count != rhs.probes.count {
				return lhs.probes.count > rhs.probes.count ? .orderedAscending : .orderedDescending
			}

			return BreakdownSorting.compareDisplayValues((lhs.label, nil), (rhs.label, nil))
		}
	}
}

struct BreakdownSplit: Sendable {
	let grouping: MeasurementBreakdown.Grouping
	let groups: [BreakdownGroup]
}

enum BreakdownSorting {
	/// The website's `compareDisplayValues`: by number when there is one, otherwise by label in English collation.
	static func compareDisplayValues(_ lhs: (label: String, number: Double?), _ rhs: (label: String, number: Double?)) -> ComparisonResult {
		if let lhsNumber = lhs.number, let rhsNumber = rhs.number {
			return lhsNumber < rhsNumber ? .orderedAscending : lhsNumber > rhsNumber ? .orderedDescending : .orderedSame
		}

		return lhs.label.compare(rhs.label, locale: Locale(identifier: "en"))
	}

	/// Sorts like JavaScript's stable `Array.prototype.sort` with a comparator.
	static func stableSorted<Element>(_ elements: [Element], by compare: (Element, Element) -> ComparisonResult) -> [Element] {
		elements.enumerated()
			.sorted { lhs, rhs in
				switch compare(lhs.element, rhs.element) {
					case .orderedAscending: true
					case .orderedDescending: false
					case .orderedSame: lhs.offset < rhs.offset
				}
			}
			.map(\.element)
	}
}
