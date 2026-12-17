import GlobalpingKit
import SwiftUI

/// The overview card of a run's results: the probes on a map next to the type's chart. A route from a single probe
/// has nothing to map, and a handful of latencies nothing to chart, so the other one takes the card. When comparing,
/// the card picks the target whose results colour the map and the chart; that choice is its own, so switching it
/// leaves the rest of the results as they are.
struct ResultOverview: View {
	let run: MeasurementRun
	let isRunning: Bool

	/// The target whose results colour the map and chart, when comparing.
	@State private var overviewTarget = 0

	private var target: Int {
		min(overviewTarget, run.targets.count - 1)
	}

	private var overviewResults: [ProbeResult] {
		run.results(forTarget: target)
	}

	var body: some View {
		SectionCard(title: "Overview") {
			if run.isComparison {
				SegmentedControl(
					title: "Show",
					selection: $overviewTarget,
					options: run.targets.enumerated().map { index, target in .init(value: index, title: target.target, help: "Show \(target.target) on the map and chart") }
				)
			}
		} content: {
			if run.type.isRoute && run.probesCount == 1 {
				chart
					.frame(height: 200)
			} else if !run.type.isRoute && expectedLatencyCount < LatencyDistributionChart.minimumCount {
				map
					.frame(height: 220)
			} else {
				OverviewLayout {
					map
					chart
				}
			}
		}
	}

	/// How many latencies the chart will have: every probe may still report one while the run goes on.
	private var expectedLatencyCount: Int {
		let results = overviewResults

		return results.count { probeResult in
			let summary = ResultSummary(result: probeResult.result)

			return summary.latency != nil || (isRunning && summary.headline == .inProgress)
		} + (isRunning ? max((run.probesCount ?? LatencyDistributionChart.minimumCount) - results.count, 0) : 0)
	}

	private var map: some View {
		let markers = run.probeRows.map { row in
			ProbeMap.Marker(id: row.id, location: row.probe.location, summaries: row.results.map { $0.map(ResultSummary.init(result:)) })
		}

		return ProbeMap(markers: markers, targets: run.targets.map(\.target), overviewTarget: target, type: run.type)
			.overlay {
				// The outline covers the whole map for hit testing; the dots under it must keep the pointer.
				RoundedRectangle(cornerRadius: CornerRadius.control)
					.strokeBorder(.gpCardBorder)
					.allowsHitTesting(false)
			}
	}

	private var chart: some View {
		let results = overviewResults

		return VStack(alignment: .leading, spacing: Spacing.medium) {
			ChartAxis.caption(run.type.isRoute ? "Latency by hop · ms" : "Probes by \(run.type.headlineTitle.lowercased()) · ms")
				.help(run.type.isRoute ? "Each line is one probe’s path: the average latency at every hop" : "How many probes measured each latency")

			if run.type.isRoute {
				HopLatencyChart(series: results.enumerated().compactMap { index, probeResult in
					let hops = routeHops(of: probeResult.result)

					guard !hops.isEmpty else {
						return nil
					}

					let tone = LatencyScale.tone(for: ResultSummary(result: probeResult.result), type: run.type)

					return HopLatencyChart.Series(
						id: index,
						network: probeResult.probe.location.networkName,
						place: probeResult.probe.location.placeName,
						hops: hops,
						color: Color(tone: tone)
					)
				}, isRunning: isRunning)
			} else {
				LatencyDistributionChart(latencies: results.compactMap { ResultSummary(result: $0.result).latency }, type: run.type, isRunning: isRunning)
			}
		}
	}

	private func routeHops(of result: TestResult) -> [RouteHop] {
		switch result {
			case .finished(.traceroute(let traceroute)): traceroute.routeHops
			case .finished(.mtr(let mtr)): mtr.routeHops
			default: []
		}
	}
}

/// Places the map and the chart of the overview by the width they get: side by side with a fixed chart when wide,
/// sharing the width when narrower, and stacked when narrow.
private struct OverviewLayout: Layout {
	private struct Frames {
		let map: CGRect
		let chart: CGRect

		var size: CGSize {
			map.union(chart).size
		}
	}

	private static let spacing = Spacing.card

	private func frames(in width: CGFloat) -> Frames {
		if width >= 900 {
			let chartWidth: CGFloat = 360

			return Frames(
				map: CGRect(x: 0, y: 0, width: width - chartWidth - Self.spacing, height: 300),
				chart: CGRect(x: width - chartWidth, y: 0, width: chartWidth, height: 300)
			)
		}

		if width >= 680 {
			let mapWidth = ((width - Self.spacing) * 0.58).rounded()

			return Frames(
				map: CGRect(x: 0, y: 0, width: mapWidth, height: 260),
				chart: CGRect(x: mapWidth + Self.spacing, y: 0, width: width - mapWidth - Self.spacing, height: 260)
			)
		}

		return Frames(
			map: CGRect(x: 0, y: 0, width: width, height: 220),
			chart: CGRect(x: 0, y: 220 + Self.spacing, width: width, height: 160)
		)
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		frames(in: proposal.width ?? 900).size
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let frames = frames(in: bounds.width)

		for (subview, frame) in zip(subviews, [frames.map, frames.chart]) {
			subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
		}
	}
}

extension MeasurementType {
	/// Traceroute and MTR, which measure a path hop by hop.
	var isRoute: Bool {
		self == .traceroute || self == .mtr
	}
}
