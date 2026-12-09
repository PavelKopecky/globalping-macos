import GlobalpingKit
import SwiftUI

/// The four headline figures of a run for its stat strip, by measurement type. With several probes: the fastest,
/// median and slowest headline latency and the type's own figure. With one probe, that probe's own figures. A
/// comparison shows each figure for both targets, and their difference beneath once both have one.
struct ResultFigures {
	let run: MeasurementRun
	/// Whether results are still coming in: a target without results then shows a placeholder rather than a dash.
	let isRunning: Bool

	private var statistics: [ResultStatistics] {
		run.targets.indices.map { ResultStatistics(results: run.results(forTarget: $0)) }
	}

	/// Whether results have started to come in but a target still lacks those of half of the probes, so the figures
	/// may still move a lot.
	var isProvisional: Bool {
		let completed = statistics.map(\.completedCount)

		return !run.isFinished && completed.contains { $0 > 0 } && (completed.min() ?? 0) * 2 < (run.probesCount ?? 0)
	}

	var stats: [StatStrip.Stat] {
		let statistics = statistics

		guard run.probesCount != 1 else {
			return singleProbeStats(statistics)
		}

		let spread = [
			stat("Fastest", statistics, \.fastest, format: .latency, unit: "ms"),
			stat("Median", statistics, \.median, format: .latency, unit: "ms"),
			stat("Slowest", statistics, \.slowest, format: .latency, unit: "ms"),
		]

		switch run.type {
			case .ping:
				return spread + [stat("Packet loss", statistics, \.averageLoss, format: .percent, unit: "%") { $0 > 0 }]
			case .mtr:
				return spread + [stat("Loss at target", statistics, \.averageLoss, format: .percent, unit: "%") { $0 > 0 }]
			case .traceroute:
				return spread + [stat("Median hops", statistics, \.medianHopCount, format: .decimal, unit: nil)]
			case .dns, .http:
				return spread + [stat("Errors", statistics, { Double($0.problemCount) }, format: .count, unit: errorsUnit(statistics)) { $0 > 0 }]
		}
	}

	/// `of 12`, and for HTTP the status codes when the probes got at most two different ones: `of 12 · all 200`.
	private func errorsUnit(_ statistics: [ResultStatistics]) -> String {
		let total = "of \(run.probesCount ?? statistics[0].probeCount)"
		let codes = Set(run.results(forTarget: 0).compactMap { ResultSummary(result: $0.result).httpStatusCode }).sorted()

		guard run.type == .http, !run.isComparison, run.isFinished, (1...2).contains(codes.count) else {
			return total
		}

		return "\(total) · \(codes.count == 1 ? "all " : "")\(codes.map(String.init).joined(separator: ", "))"
	}

	// MARK: - One probe

	private func singleProbeStats(_ statistics: [ResultStatistics]) -> [StatStrip.Stat] {
		let results = run.targets.indices.map { index -> FinishedTestResult? in
			if case .finished(let finished) = run.results(forTarget: index).first?.result {
				return finished
			}

			return nil
		}

		let isLoading = statistics.allSatisfy { $0.completedCount == 0 }
		let pending = isPending(statistics)

		func figure(_ title: String, unit: String?, format: FigureFormat = .latency, _ value: (FinishedTestResult) -> Double?) -> StatStrip.Stat {
			stat(title, values: results.map { $0.flatMap(value) }, pending: pending, isLoading: isLoading, format: format, unit: unit, isProblem: { _ in false })
		}

		/// A text for each target, with a dash for one without it; once when they agree.
		func text(_ title: String, isProblem: Bool = false, _ value: (FinishedTestResult) -> String?) -> StatStrip.Stat {
			let texts = results.map { $0.flatMap(value) }

			if isLoading {
				return StatStrip.Stat(title: title, value: .loading)
			}

			guard let first = texts.compactMap(\.self).first else {
				return StatStrip.Stat(title: title, value: .missing)
			}

			let text = texts.allSatisfy { $0 == first } ? first : zip(texts, pending).map { $0 ?? ($1 ? "…" : "–") }.joined(separator: " vs ")

			return StatStrip.Stat(title: title, value: .text(text), isProblem: isProblem)
		}

		let latency = stat(run.type.headlineTitle, statistics, \.median, format: .latency, unit: "ms")
		let hops = stat("Hops", statistics, \.medianHopCount, format: .count, unit: nil)
		let hasProblem = statistics.contains { $0.problemCount > 0 }

		switch run.type {
			case .ping:
				return [
					stat("Average", statistics, \.median, format: .latency, unit: "ms"),
					figure("Minimum", unit: "ms") { $0.ping?.stats.min },
					figure("Maximum", unit: "ms") { $0.ping?.stats.max },
					stat("Packet loss", statistics, \.averageLoss, format: .percent, unit: "%") { $0 > 0 },
				]
			case .traceroute:
				// `8 of 8` while every target's path is as long.
				let hopCounts = Set(results.compactMap { $0?.traceroute?.hops.count })

				return [
					latency,
					hops,
					text("Destination") { $0.traceroute.flatMap { $0.resolvedAddress ?? $0.resolvedHostname } },
					figure("Hops answered", unit: hopCounts.count == 1 ? "of \(hopCounts.first ?? 0)" : nil, format: .count) { result in
						result.traceroute.map { traceroute in Double(traceroute.hops.count { !$0.timings.isEmpty }) }
					},
				]
			case .mtr:
				return [
					latency,
					hops,
					text("Destination") { $0.mtr.flatMap { $0.resolvedAddress ?? $0.resolvedHostname } },
					stat("Packet loss", statistics, \.averageLoss, format: .percent, unit: "%") { $0 > 0 },
				]
			case .dns:
				return [
					latency,
					figure("Answers", unit: nil, format: .count) { $0.dns?.finalResponse.map { Double($0.answers.count) } },
					text("Resolver") { $0.dns?.finalResponse?.resolver },
					text("Status", isProblem: hasProblem) { ResultSummary(result: .finished($0)).dnsStatus?.text },
				]
			case .http:
				return [
					latency,
					figure("First byte", unit: "ms") { $0.http?.timings.firstByte.map(Double.init) },
					figure("DNS lookup", unit: "ms") { $0.http?.timings.dns.map(Double.init) },
					text("Status", isProblem: hasProblem) { $0.http.map { "\($0.statusCode) \($0.statusCodeName)" } },
				]
		}
	}

	// MARK: - Figures

	/// One figure for each target, from its statistics. A target without completed tests is still loading.
	private func stat(
		_ title: String,
		_ statistics: [ResultStatistics],
		_ figure: (ResultStatistics) -> Double?,
		format: FigureFormat,
		unit: String?,
		isProblem: (Double) -> Bool = { _ in false }
	) -> StatStrip.Stat {
		stat(
			title,
			values: statistics.map { $0.completedCount == 0 ? nil : figure($0) },
			pending: isPending(statistics),
			isLoading: statistics.allSatisfy { $0.completedCount == 0 },
			format: format,
			unit: unit,
			isProblem: isProblem
		)
	}

	/// For each target, whether its results are still to come.
	private func isPending(_ statistics: [ResultStatistics]) -> [Bool] {
		statistics.map { isRunning && $0.completedCount == 0 }
	}

	/// `pending` marks the targets whose results are still to come, which show a placeholder rather than a dash.
	private func stat(_ title: String, values: [Double?], pending: [Bool], isLoading: Bool, format: FigureFormat, unit: String?, isProblem: (Double) -> Bool) -> StatStrip.Stat {
		if isLoading {
			return StatStrip.Stat(title: title, value: .loading)
		}

		let hasProblem = values.contains { $0.map(isProblem) ?? false }

		if values.allSatisfy({ $0 == nil }) {
			return StatStrip.Stat(title: title, value: .missing)
		}

		guard values.count == 2 else {
			return StatStrip.Stat(title: title, value: .figure(values[0].map(format.text) ?? "–", unit: unit), isProblem: hasProblem)
		}

		// The difference of the figures as shown, so it never contradicts them; none while they show the same.
		let difference = values[0].flatMap { first in values[1].map { format.rounded($0) - format.rounded(first) } }
		let detail = difference.flatMap { difference -> String? in
			let text = difference.formattedSigned(format.text)

			return text == format.text(0) ? nil : text + (unit.map { " \($0)" } ?? "")
		}

		let sides = zip(values, pending).map { value, isPending -> StatStrip.Stat.Side in
			value.map { .figure(format.text($0)) } ?? (isPending ? .loading : .missing)
		}

		return StatStrip.Stat(title: title, value: .pair(sides[0], sides[1], unit: unit), isProblem: hasProblem, detail: detail)
	}
}

private extension FinishedTestResult {
	var ping: PingResult? {
		if case .ping(let result) = self { result } else { nil }
	}

	var traceroute: TracerouteResult? {
		if case .traceroute(let result) = self { result } else { nil }
	}

	var mtr: MtrResult? {
		if case .mtr(let result) = self { result } else { nil }
	}

	var dns: DnsResult? {
		if case .dns(let result) = self { result } else { nil }
	}

	var http: HttpResult? {
		if case .http(let result) = self { result } else { nil }
	}
}
