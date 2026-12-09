import Foundation

/// Finds columns for a measurement without requested locations, ported from `inferMeasurementBreakdown` in the
/// website's `measurement-breakdown-inference.js`.
///
/// For each target and split metric it partitions the probes by value (categories, or exact k-medians clusters of
/// numbers) and looks for a location, network or ASN grouping that matches the partition almost exactly, either as a
/// whole or as one named group against the rest.
enum BreakdownInference {
	private static let maximumGroups = 6
	/// Candidates tried across all targets and metrics, unqualified ones included, before giving up.
	private static let maximumCandidates = 8
	private static let minimumCoverage = 0.8
	private static let minimumSilhouette = 0.65
	private static let maximumPartitionMismatches = 10
	private static let maximumPartitionMismatchRate = 0.05
	private static let minimumPartitionPairMatch = 0.9

	/// A partition of probe IDs by value.
	private struct Candidate {
		let sampleGroups: [[Int]]
		let isQualified: Bool
	}

	private struct NumericSample {
		let id: Int
		let raw: Double
		let transformed: Double
	}

	static func split(_ probes: [BreakdownProbe], metrics: [SplitMetric], targetCount: Int) -> BreakdownSplit? {
		let minimumGroupSize = max(3, min(10, Int((0.05 * Double(probes.count)).rounded(.up))))
		var candidateCount = 0

		for target in 0..<targetCount {
			for metric in metrics {
				let usableIDs: [Int]
				let candidates: [Candidate]

				switch metric {
					case .numeric(let numeric):
						let samples = probes.compactMap { probe in
							numeric.value(probe.stats[target]).map { (id: probe.id, raw: $0) }
						}

						usableIDs = samples.map(\.id)
						candidates = hasCoverage(samples.count, of: probes.count)
							? numericCandidates(samples, metric: numeric, minimumGroupSize: minimumGroupSize)
							: []
					default:
						let samples = probes.compactMap { probe in
							metric.category(probe.stats[target]).map { (id: probe.id, value: $0) }
						}

						usableIDs = samples.map(\.id)
						candidates = hasCoverage(samples.count, of: probes.count)
							? categoricalCandidates(samples, minimumGroupSize: minimumGroupSize)
							: []
				}

				for candidate in candidates {
					guard candidateCount < maximumCandidates else {
						return nil
					}

					candidateCount += 1

					if candidate.isQualified, let match = matchMetadata(
						sampleGroups: candidate.sampleGroups,
						probes: probes,
						usableIDs: Set(usableIDs),
						minimumGroupSize: minimumGroupSize
					) {
						return match
					}
				}
			}
		}

		return nil
	}

	private static func hasCoverage(_ count: Int, of total: Int) -> Bool {
		Double(count) / Double(total) >= minimumCoverage
	}

	// MARK: - Numeric candidates

	/// The k-medians solution with the best silhouette whose clusters are large enough and have distinct medians.
	private static func numericCandidates(_ samples: [(id: Int, raw: Double)], metric: NumericMetric, minimumGroupSize: Int) -> [Candidate] {
		let sortedSamples = BreakdownSorting.stableSorted(samples.map { sample in
			NumericSample(id: sample.id, raw: sample.raw, transformed: metric.transformed(sample.raw))
		}) { lhs, rhs in
			compare(lhs.transformed, rhs.transformed)
		}

		let solutions = solveKMedians(sortedSamples, maximumClusters: maximumGroups)
			.filter { clusters in clusters.allSatisfy { $0.count >= minimumGroupSize } }
			.filter { hasDistinctMedians($0, metric: metric) }
			.map { (clusters: $0, silhouette: silhouette($0)) }

		let best = BreakdownSorting.stableSorted(solutions) { lhs, rhs in
			lhs.silhouette != rhs.silhouette
				? compare(rhs.silhouette, lhs.silhouette)
				: compare(Double(lhs.clusters.count), Double(rhs.clusters.count))
		}.first

		guard let best else {
			return []
		}

		return [Candidate(sampleGroups: best.clusters.map { $0.map(\.id) }, isQualified: best.silhouette >= minimumSilhouette)]
	}

	private static func compare(_ lhs: Double, _ rhs: Double) -> ComparisonResult {
		lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
	}

	private struct Block {
		let transformed: Double
		var samples: [NumericSample]
	}

	/// Exact k-medians over blocks of equal values for each cluster count from 2; on ties the scan keeps the
	/// earliest boundaries. The samples are sorted by their transformed values.
	private static func solveKMedians(_ samples: [NumericSample], maximumClusters: Int) -> [[[NumericSample]]] {
		var blocks: [Block] = []

		for sample in samples {
			if let last = blocks.last, last.transformed == sample.transformed {
				blocks[blocks.count - 1].samples.append(sample)
			} else {
				blocks.append(Block(transformed: sample.transformed, samples: [sample]))
			}
		}

		guard blocks.count >= 2 else {
			return []
		}

		let blockCount = blocks.count
		let clusterLimit = min(maximumClusters, blockCount)
		let costs = segmentCosts(blocks)
		var lastClusterStarts = Array(repeating: Array(repeating: -1, count: blockCount + 1), count: clusterLimit + 1)
		var previousCosts = Array(repeating: Double.infinity, count: blockCount + 1)
		var solutions: [[[NumericSample]]] = []

		previousCosts[0] = 0

		for groupCount in 1...clusterLimit {
			var currentCosts = Array(repeating: Double.infinity, count: blockCount + 1)

			for end in groupCount...blockCount {
				var bestCost = Double.infinity
				var bestStart = -1

				for start in (groupCount - 1)..<end {
					let cost = previousCosts[start] + costs[start * blockCount + end - 1]

					if cost < bestCost {
						bestCost = cost
						bestStart = start
					}
				}

				currentCosts[end] = bestCost
				lastClusterStarts[groupCount][end] = bestStart
			}

			if groupCount >= 2 {
				var boundaries = Array(repeating: 0, count: groupCount - 1)
				var end = blockCount

				for group in stride(from: groupCount, to: 1, by: -1) {
					let start = lastClusterStarts[group][end]
					boundaries[group - 2] = start
					end = start
				}

				let starts = [0] + boundaries
				let ends = boundaries + [blockCount]

				solutions.append(zip(starts, ends).map { start, end in blocks[start..<end].flatMap(\.samples) })
			}

			previousCosts = currentCosts
		}

		return solutions
	}

	/// The cost of each block range, `costs[start * count + last]`: the sum of absolute deviations from its
	/// lower median.
	private static func segmentCosts(_ blocks: [Block]) -> [Double] {
		var countPrefix = [0]
		var sumPrefix = [0.0]

		for block in blocks {
			countPrefix.append(countPrefix.last! + block.samples.count)
			sumPrefix.append(sumPrefix.last! + block.transformed * Double(block.samples.count))
		}

		var costs = Array(repeating: 0.0, count: blocks.count * blocks.count)

		for start in blocks.indices {
			var medianIndex = start

			for last in start..<blocks.count {
				let medianPosition = (countPrefix[last + 1] - countPrefix[start] + 1) / 2

				while countPrefix[medianIndex + 1] - countPrefix[start] < medianPosition {
					medianIndex += 1
				}

				let medianValue = blocks[medianIndex].transformed
				let leftCount = Double(countPrefix[medianIndex] - countPrefix[start])
				let leftSum = sumPrefix[medianIndex] - sumPrefix[start]
				let rightCount = Double(countPrefix[last + 1] - countPrefix[medianIndex + 1])
				let rightSum = sumPrefix[last + 1] - sumPrefix[medianIndex + 1]

				costs[start * blocks.count + last] = medianValue * leftCount - leftSum + rightSum - medianValue * rightCount
			}
		}

		return costs
	}

	/// A simplified silhouette: the separation is the distance to the nearest other cluster's mean.
	private static func silhouette(_ clusters: [[NumericSample]]) -> Double {
		let samples = clusters.flatMap { $0 }
		var prefix = [0.0]

		for sample in samples {
			prefix.append(prefix.last! + sample.transformed)
		}

		var ranges: [(start: Int, last: Int)] = []
		var offset = 0

		for cluster in clusters {
			ranges.append((offset, offset + cluster.count - 1))
			offset += cluster.count
		}

		let means = zip(ranges, clusters).map { range, cluster in
			(prefix[range.last + 1] - prefix[range.start]) / Double(cluster.count)
		}

		var total = 0.0

		for (clusterIndex, cluster) in clusters.enumerated() {
			let (start, last) = ranges[clusterIndex]
			let otherMeans = means.enumerated().filter { $0.offset != clusterIndex }.map(\.element)

			for (pointIndex, point) in cluster.enumerated() {
				let index = start + pointIndex
				let leftDistance = point.transformed * Double(index - start) - (prefix[index] - prefix[start])
				let rightDistance = prefix[last + 1] - prefix[index + 1] - point.transformed * Double(last - index)
				let within = (leftDistance + rightDistance) / Double(cluster.count - 1)
				let nearest = otherMeans.reduce(Double.infinity) { min($0, abs(point.transformed - $1)) }
				let denominator = max(within, nearest)

				total += denominator != 0 ? (nearest - within) / denominator : 0
			}
		}

		return total / Double(samples.count)
	}

	/// The clusters' raw medians, in ascending order, must differ by more than a negligible amount; `log1p` can
	/// map distinct raw values to one transformed value, so the raw values get their own sort.
	private static func hasDistinctMedians(_ clusters: [[NumericSample]], metric: NumericMetric) -> Bool {
		let medians = clusters.map { ResultStatistics.median(ofSorted: $0.map(\.raw).sorted())! }

		return zip(medians, medians.dropFirst()).allSatisfy { !metric.isNegligibleDifference($0, $1) }
	}

	// MARK: - Categorical candidates

	/// The partition into all categories (up to six), and each category against the rest; with two categories
	/// both are the same partition.
	private static func categoricalCandidates(_ samples: [(id: Int, value: CategoryValue)], minimumGroupSize: Int) -> [Candidate] {
		var categories: [(value: CategoryValue, ids: [Int])] = []
		var indexByLabel: [String: Int] = [:]

		for sample in samples {
			if let index = indexByLabel[sample.value.label] {
				categories[index].ids.append(sample.id)
			} else {
				indexByLabel[sample.value.label] = categories.count
				categories.append((sample.value, [sample.id]))
			}
		}

		let sorted = BreakdownSorting.stableSorted(categories) { lhs, rhs in
			lhs.ids.count != rhs.ids.count
				? compare(Double(rhs.ids.count), Double(lhs.ids.count))
				: BreakdownSorting.compareDisplayValues((lhs.value.label, lhs.value.number), (rhs.value.label, rhs.value.number))
		}

		guard sorted.count >= 2 else {
			return []
		}

		func candidate(_ sampleGroups: [[Int]]) -> Candidate {
			Candidate(sampleGroups: sampleGroups, isQualified: sampleGroups.allSatisfy { $0.count >= minimumGroupSize })
		}

		let partition = candidate(sorted.map(\.ids))

		if sorted.count == 2 {
			return [partition]
		}

		let complements = sorted.indices.map { index in
			candidate([sorted[index].ids, sorted.indices.filter { $0 != index }.flatMap { sorted[$0].ids }])
		}

		return sorted.count <= maximumGroups ? [partition] + complements : complements
	}

	// MARK: - Metadata matching

	/// The website's `DIMENSIONS`, in the order they are tried.
	private enum Dimension: CaseIterable {
		case continent
		case region
		case country
		case state
		case network
		case asn

		var grouping: MeasurementBreakdown.Grouping {
			switch self {
				case .continent, .region, .country, .state: .location
				case .network: .network
				case .asn: .asn
			}
		}

		var otherLabel: String {
			switch grouping {
				case .location: "Other locations"
				case .network: "Other networks"
				case .asn: "Other ASNs"
			}
		}

		/// The probe's group, or `nil` when it has no value for this dimension.
		func value(of probe: BreakdownProbe) -> (key: String, label: String, sortNumber: Double?)? {
			let location = probe.location

			func nonEmpty(_ value: String?) -> String? {
				value.flatMap { $0.isEmpty ? nil : $0 }
			}

			func code(_ code: String?, name: (String) -> String?) -> (key: String, label: String, sortNumber: Double?)? {
				nonEmpty(code).map { ($0, nonEmpty(name($0)) ?? $0, nil) }
			}

			return switch self {
				case .continent: code(location.continent.rawValue, name: LocationCatalog.continentName(code:))
				case .region: nonEmpty(location.region).map { ($0, $0, nil) }
				case .country: code(location.country, name: LocationCatalog.countryName(code:))
				case .state: code(location.state, name: LocationCatalog.stateName(code:))
				case .network: nonEmpty(location.network).map { ($0, $0, nil) }
				case .asn: (String(location.asn), "AS\(location.asn)", Double(location.asn))
			}
		}
	}

	private struct MetadataGroup {
		let label: String
		let sortNumber: Double?
		/// In result order.
		var probes: [BreakdownProbe]
		/// The probes with a sample.
		var usableIDs: [Int]

		var column: BreakdownGroup {
			BreakdownGroup(label: label, probes: probes)
		}
	}

	private static func matchMetadata(sampleGroups: [[Int]], probes: [BreakdownProbe], usableIDs: Set<Int>, minimumGroupSize: Int) -> BreakdownSplit? {
		for dimension in Dimension.allCases {
			guard let groups = metadataGroups(probes, usableIDs: usableIDs, dimension: dimension), groups.count >= 2 else {
				continue
			}

			let match = matchFullPartition(sampleGroups, groups: groups, minimumGroupSize: minimumGroupSize)
				?? matchNamedGroup(sampleGroups, groups: groups, probes: probes, dimension: dimension, minimumGroupSize: minimumGroupSize)

			if let match {
				return BreakdownSplit(grouping: dimension.grouping, groups: match)
			}
		}

		return nil
	}

	/// The probes grouped by the dimension's value, largest first; `nil` when a probe with a sample has no value,
	/// or for US states when a probe is outside the US.
	private static func metadataGroups(_ probes: [BreakdownProbe], usableIDs: Set<Int>, dimension: Dimension) -> [MetadataGroup]? {
		if dimension == .state, !probes.allSatisfy({ $0.location.country == "US" }) {
			return nil
		}

		var groups: [MetadataGroup] = []
		var indexByKey: [String: Int] = [:]

		for probe in probes {
			let isUsable = usableIDs.contains(probe.id)

			guard let value = dimension.value(of: probe) else {
				if isUsable {
					return nil
				}

				continue
			}

			let index = indexByKey[value.key] ?? {
				groups.append(MetadataGroup(label: value.label, sortNumber: value.sortNumber, probes: [], usableIDs: []))
				indexByKey[value.key] = groups.count - 1

				return groups.count - 1
			}()

			groups[index].probes.append(probe)

			if isUsable {
				groups[index].usableIDs.append(probe.id)
			}
		}

		return BreakdownSorting.stableSorted(groups) { lhs, rhs in
			lhs.probes.count != rhs.probes.count
				? compare(Double(rhs.probes.count), Double(lhs.probes.count))
				: BreakdownSorting.compareDisplayValues((lhs.label, lhs.sortNumber), (rhs.label, rhs.sortNumber))
		}
	}

	private static func hasCoverage(_ group: MetadataGroup, minimumGroupSize: Int) -> Bool {
		group.probes.count >= minimumGroupSize && hasCoverage(group.usableIDs.count, of: group.probes.count)
	}

	private static func matchFullPartition(_ sampleGroups: [[Int]], groups: [MetadataGroup], minimumGroupSize: Int) -> [BreakdownGroup]? {
		guard groups.allSatisfy({ hasCoverage($0, minimumGroupSize: minimumGroupSize) }),
			partitionsApproximatelyMatch(sampleGroups, groups.map(\.usableIDs))
		else {
			return nil
		}

		return groups.map(\.column)
	}

	/// A named group and its complement can only match a two-group value partition.
	private static func matchNamedGroup(
		_ sampleGroups: [[Int]],
		groups: [MetadataGroup],
		probes: [BreakdownProbe],
		dimension: Dimension,
		minimumGroupSize: Int
	) -> [BreakdownGroup]? {
		guard sampleGroups.count == 2 else {
			return nil
		}

		for (namedIndex, namedGroup) in groups.enumerated() where hasCoverage(namedGroup, minimumGroupSize: minimumGroupSize) {
			let otherGroups = groups.enumerated().filter { $0.offset != namedIndex }.map(\.element)
			let otherIDs = Set(otherGroups.flatMap { $0.probes.map(\.id) })
			let otherGroup = MetadataGroup(
				label: dimension.otherLabel,
				sortNumber: nil,
				// In result order, so its sums match the same probes' column in explicit mode.
				probes: probes.filter { otherIDs.contains($0.id) },
				usableIDs: otherGroups.flatMap(\.usableIDs)
			)

			if hasCoverage(otherGroup, minimumGroupSize: minimumGroupSize),
				partitionsApproximatelyMatch(sampleGroups, [namedGroup.usableIDs, otherGroup.usableIDs]) {
				return [namedGroup.column, otherGroup.column]
			}
		}

		return nil
	}

	/// Whether the value partition and the metadata groups (their probes with samples) pair up one to one with
	/// few mismatches overall and at least 90 % precision and recall per pair.
	private static func partitionsApproximatelyMatch(_ sampleGroups: [[Int]], _ metadataGroups: [[Int]]) -> Bool {
		guard sampleGroups.count == metadataGroups.count else {
			return false
		}

		var groupIndexByID: [Int: Int] = [:]

		for (index, group) in metadataGroups.enumerated() {
			for id in group {
				groupIndexByID[id] = index
			}
		}

		let intersections = sampleGroups.map { group in
			var counts = Array(repeating: 0, count: metadataGroups.count)

			for id in group {
				if let index = groupIndexByID[id] {
					counts[index] += 1
				}
			}

			return counts
		}

		let best = bestAssignment(intersections)
		let usableCount = sampleGroups.reduce(0) { $0 + $1.count }
		let allowedMismatches = min(maximumPartitionMismatches, Int((maximumPartitionMismatchRate * Double(usableCount)).rounded(.down)))

		guard usableCount - best.count <= allowedMismatches else {
			return false
		}

		return best.assignment.enumerated().allSatisfy { sampleGroupIndex, metadataGroupIndex in
			let intersectionCount = Double(intersections[sampleGroupIndex][metadataGroupIndex])
			let precision = intersectionCount / Double(sampleGroups[sampleGroupIndex].count)
			let recall = intersectionCount / Double(metadataGroups[metadataGroupIndex].count)

			return precision >= minimumPartitionPairMatch && recall >= minimumPartitionPairMatch
		}
	}

	/// Visits the assignments of sample groups to metadata groups in lexicographic order and keeps the first one
	/// with the highest intersection count.
	private static func bestAssignment(_ intersections: [[Int]]) -> (assignment: [Int], count: Int) {
		var best: (assignment: [Int], count: Int)?

		func visit(_ assignment: [Int], count: Int) {
			if assignment.count == intersections.count {
				if best == nil || count > best!.count {
					best = (assignment, count)
				}

				return
			}

			for (metadataGroupIndex, intersection) in intersections[assignment.count].enumerated()
			where !assignment.contains(metadataGroupIndex) {
				visit(assignment + [metadataGroupIndex], count: count + intersection)
			}
		}

		visit([], count: 0)

		return best!
	}
}
