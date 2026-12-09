import Foundation
import Testing
@testable import GlobalpingKit

/// The expected breakdowns in `Fixtures/breakdown/expected` come from running the website's `buildMeasurementBreakdown`
/// in Node on the same measurements, with `preparedTestResults` built like `prepareRegularResults` in `_index.html`.
/// Range markers and item sort values are left out; ranges are in percent and statistic texts are strings.
@Suite("Measurement breakdown")
struct BreakdownTests {
	struct Case: CustomTestStringConvertible, Sendable {
		let expected: String
		let measurements: [String]

		var testDescription: String {
			expected
		}
	}

	@Test("Matches buildMeasurementBreakdown", arguments: [
		// Explicit locations: Europe and North America.
		Case(expected: "live-explicit", measurements: ["live/breakdown-ping"]),
		// Two targets on the same probes.
		Case(expected: "live-comparison", measurements: ["live/breakdown-ping", "live/breakdown-ping-compare"]),
		// Inferred from latency clusters by continent, with one offline probe and a timeout.
		Case(expected: "ping-inferred", measurements: ["breakdown/ping-inferred"]),
		// Inferred from the DNS status: one network against the rest.
		Case(expected: "dns-inferred", measurements: ["breakdown/dns-inferred"]),
		// Inferred from the HTTP status by continent; body sizes in bytes.
		Case(expected: "http-inferred", measurements: ["breakdown/http-inferred"]),
		// Explicit locations; Content-Length sizes with more than three values and TLS errors.
		Case(expected: "http-explicit", measurements: ["breakdown/http-explicit"]),
		// No split in the values.
		Case(expected: "ping-uniform", measurements: ["breakdown/ping-uniform"]),
		// 9 of 11 probes online.
		Case(expected: "ping-offline", measurements: ["breakdown/ping-offline"]),
		// Only one requested location (besides World) has probes.
		Case(expected: "ping-one-group", measurements: ["breakdown/ping-one-group"]),
		// 3 probes.
		Case(expected: "live-few-probes", measurements: ["live/ping"]),
	])
	func matchesWebsite(_ testCase: Case) throws {
		let measurements = try testCase.measurements.map { try Fixtures.measurement($0) }
		let expected = try JSONDecoder().decode(WebsiteBreakdown?.self, from: Fixtures.data("breakdown/expected/\(testCase.expected)"))
		let breakdown = MeasurementBreakdown(measurements: measurements)

		guard let expected else {
			#expect(breakdown == nil)
			return
		}

		let actual = try #require(breakdown)

		#expect(actual.title == expected.title)
		#expect(actual.offlineCount == expected.offlineCount)
		#expect(actual.columns.map(\.label) == expected.columns.map(\.location))
		#expect(actual.columns.map(\.probeCount) == expected.columns.map(\.probeCount))
		#expect(actual.targets.map(\.name) == expected.targets.map(\.name))

		for (target, expectedTarget) in zip(actual.targets, expected.targets) {
			#expect(target.rows.map(\.label) == expectedTarget.metricRows.map(\.label))

			for (row, expectedRow) in zip(target.rows, expectedTarget.metricRows) {
				#expect(row.unit?.rawValue == expectedRow.units, "\(row.label)")
				#expect(row.scaleLabel == expectedRow.scaleLabel, "\(row.label)")
				#expect(row.showsOrder == expectedRow.showsOrder, "\(row.label)")
				#expect(row.cells.map(\.withoutRange) == expectedRow.cells.map(\.cell.withoutRange), "\(row.label)")
				#expect(row.cells.map(\.isMuted) == expectedRow.cells.map { $0.isMuted ?? false }, "\(row.label)")

				for (cell, expectedCell) in zip(row.cells, expectedRow.cells) {
					expectRange(cell.range, approximately: expectedCell.cell.range, row: row.label)

					// A lone statistic is styled as the average unless the cell is muted.
					if let statistics = expectedCell.statistics, statistics.count == 1 {
						#expect(statistics[0].className == (cell.isMuted ? "" : "is-avg"), "\(row.label)")
					}
				}
			}
		}
	}

	@Test func explicitColumnsAndGrouping() throws {
		let breakdown = try #require(MeasurementBreakdown(measurements: [try Fixtures.measurement("live/breakdown-ping")]))

		#expect(breakdown.grouping == .location)
		#expect(breakdown.columns == [BreakdownColumn(label: "Europe", probeCount: 6), BreakdownColumn(label: "North America", probeCount: 6)])
		#expect(breakdown.targets.map { $0.rows.map(\.metric) } == [[.latency, .packetLoss]])
	}

	@Test func inferredNetworkGroup() throws {
		let breakdown = try #require(MeasurementBreakdown(measurements: [try Fixtures.measurement("breakdown/dns-inferred")]))
		let statusRow = try #require(breakdown.targets[0].rows.first)

		#expect(breakdown.grouping == .network)
		#expect(breakdown.columns.map(\.label) == ["Deutsche Telekom AG", "Other networks"])
		#expect(statusRow.cells == [
			.categories([BreakdownCategoryItem(label: "NXDOMAIN", count: 7, isProblem: true)]),
			.categories([BreakdownCategoryItem(label: "NOERROR", count: 5, isProblem: false)]),
		])
	}

	@Test func unfinishedMeasurement() throws {
		let results = (0..<12).map { finishedPingJSON(avg: Double($0 < 6 ? 10 : 150)) }
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(status: "in-progress", results: results))

		#expect(MeasurementBreakdown(measurements: [measurement]) == nil)
	}

	@Test func misalignedTargets() throws {
		let measurements = [
			try Fixtures.measurement("live/breakdown-ping"),
			try Fixtures.measurement("live/ping"),
		]

		#expect(MeasurementBreakdown(measurements: measurements) == nil)
	}

	@Test("Formats timings like formatTimingValue", arguments: [
		(0.125, "0.13"), (5.125, "5.13"), (9.995, "9.99"), (9.994999, "9.99"), (99.95, "100"), (99.94, "99.9"),
		(100.5, "101"), (0, "0.00"), (1234.5, "1235"),
	])
	func timingFormat(_ value: Double, expected: String) {
		#expect(BreakdownFormat.timing(value) == expected)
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

	private func expectRange(_ actual: BreakdownRange?, approximately expected: BreakdownRange?, row: String) {
		guard let actual, let expected else {
			#expect(actual == nil && expected == nil, "\(row)")
			return
		}

		for (actualValue, expectedValue) in [
			(actual.min, expected.min), (actual.avg, expected.avg), (actual.max, expected.max), (actual.colorScale, expected.colorScale),
		] {
			#expect(abs(actualValue - expectedValue) < 1e-12, "\(row)")
		}
	}
}

/// The website's breakdown, as `Fixtures/breakdown/expected` stores it.
private struct WebsiteBreakdown: Decodable {
	struct Column: Decodable {
		let location: String
		let probeCount: Int
	}

	struct Target: Decodable {
		let name: String
		let metricRows: [Row]
	}

	struct Row: Decodable {
		let label: String
		let units: String?
		let scaleLabel: String?
		let showsOrder: Bool
		let cells: [Cell]
	}

	struct Cell: Decodable {
		struct Statistic: Decodable {
			let text: String
			let className: String
		}

		struct Item: Decodable {
			let label: String
			let count: Int
			let isProblem: Bool
		}

		/// Percent of the row's scale.
		struct Range: Decodable {
			let min: Double
			let avg: Double
			let max: Double
			let red: Double
		}

		enum Value: Decodable {
			case count(Int)
			case text(String)

			init(from decoder: any Decoder) throws {
				let container = try decoder.singleValueContainer()

				if let count = try? container.decode(Int.self) {
					self = .count(count)
				} else {
					self = .text(try container.decode(String.self))
				}
			}
		}

		let values: [Double]?
		let statistics: [Statistic]?
		let items: [Item]?
		let value: Value?
		let isProblem: Bool?
		let isMuted: Bool?
		let range: Range?

		/// The cell in the kit's model.
		var cell: BreakdownCell {
			if let values, let statistics {
				let texts: BreakdownNumericSummary.Texts = statistics.count == 1
					? .single(statistics[0].text)
					: .range(min: statistics[0].text, avg: statistics[1].text, max: statistics[2].text)

				return .numeric(BreakdownNumericSummary(
					min: values[0],
					avg: values[1],
					max: values[2],
					texts: texts,
					isMuted: isMuted ?? false,
					range: range.map { BreakdownRange(min: $0.min / 100, avg: $0.avg / 100, max: $0.max / 100, colorScale: $0.red / 100) }
				))
			}

			if let items {
				return .categories(items.map { BreakdownCategoryItem(label: $0.label, count: $0.count, isProblem: $0.isProblem) })
			}

			return switch value {
				case .count(let count): .count(count, isProblem: isProblem ?? false)
				case .text("None"): .noFailures
				default: .empty
			}
		}
	}

	let title: String
	let offlineCount: Int
	let columns: [Column]
	let targets: [Target]
}

private extension BreakdownCell {
	var range: BreakdownRange? {
		if case .numeric(let summary) = self {
			return summary.range
		}

		return nil
	}

	var withoutRange: BreakdownCell {
		guard case .numeric(let summary) = self else {
			return self
		}

		return .numeric(BreakdownNumericSummary(
			min: summary.min,
			avg: summary.avg,
			max: summary.max,
			texts: summary.texts,
			isMuted: summary.isMuted,
			range: nil
		))
	}
}
