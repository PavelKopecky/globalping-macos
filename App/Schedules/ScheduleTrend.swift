import Charts
import GlobalpingKit
import SwiftData
import SwiftUI

/// How far back the trend chart reaches.
enum ScheduleTrendRange: String, CaseIterable, Identifiable {
	case day
	case week
	case month

	var id: Self { self }

	var title: String {
		switch self {
			case .day: "24 Hours"
			case .week: "7 Days"
			case .month: "30 Days"
		}
	}

	var duration: TimeInterval {
		switch self {
			case .day: 24 * 3600
			case .week: 7 * 24 * 3600
			case .month: 30 * 24 * 3600
		}
	}
}

/// The schedule's headline figure over the chosen period: the median latency as a line in a band from the fastest
/// to the slowest probe, the alert threshold, and runs with problems marked; for ping and MTR also the packet loss
/// below it on the same time scale. The line, band and loss break where the schedule didn't run, such as while the
/// Mac slept. Each chart has a caption with its unit, like the results' charts, that names the first target of a
/// comparison, the only one whose figures a run records. Only runs of the schedule's current type are drawn, so an
/// edited schedule's earlier runs don't appear under its new labels. The pointer over either chart marks the run
/// under it on both and shows its figures on a card. Choosing another period slides the control's pill and
/// cross-fades the charts.
struct ScheduleTrendCard: View {
	let schedule: Schedule
	@Binding var range: ScheduleTrendRange

	/// When the page opened. The charts fetch from this far back, so the fetch stays the same while the page redraws,
	/// as it does whenever a schedule run starts or ends.
	@State private var openedAt = Date.now
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		SectionCard(title: "Trend") {
			SegmentedControl(
				title: "Period",
				selection: $range.animation(Motion.reduced(Motion.content, reduceMotion)),
				options: ScheduleTrendRange.allCases.map { .init(value: $0, title: $0.title) }
			)
		} content: {
			// The charts of both periods overlap while they cross-fade, rather than stacking.
			ZStack(alignment: .topLeading) {
				ScheduleTrendCharts(schedule: schedule, range: range, since: openedAt.addingTimeInterval(-range.duration))
					// A new query for the new period.
					.id(range)
					.transition(.opacity)
			}
		}
	}
}

/// The trend's charts over one period up to now, with the runs it covers.
private struct ScheduleTrendCharts: View {
	let schedule: Schedule
	let range: ScheduleTrendRange
	let type: MeasurementType
	/// The comparison's first target, whose figures are the only ones a run records; `nil` for a single target.
	let comparedTarget: String?

	/// The schedule's runs of its current type since a time at or before the period's start.
	@Query private var runs: [MeasurementRecord]
	/// The point under the pointer, which both charts mark; read only by their hover overlays, so that hovering
	/// doesn't redraw the charts.
	@State private var hoveredPoint: UUID?

	init(schedule: Schedule, range: ScheduleTrendRange, since: Date) {
		let template = schedule.template

		self.schedule = schedule
		self.range = range
		type = template?.type ?? .ping
		comparedTarget = template.flatMap { $0.isComparison ? $0.targets.first : nil }
		_runs = Query(.runs(of: schedule.id, type: type, since: since))
	}

	var body: some View {
		let end = Date.now
		let start = end.addingTimeInterval(-range.duration)
		// Whose figures these are, after the figure's name in the captions and VoiceOver titles.
		let whose = comparedTarget.map { " of \($0)" } ?? ""
		let comparisonHelp = comparedTarget.map { "; the figures are \($0)’s, the first of the compared targets" } ?? ""
		let runPoints = runs.filter { $0.createdAt >= start }.map(ScheduleTrendPoint.init)
		let points = ScheduleTrendPoint.segmented(
			ScheduleTrendPoint.bucketed(runPoints, domain: start...end),
			interval: schedule.interval,
			domain: start...end
		)
		// An empty strip under the trend's empty state adds nothing; a run whose probes all failed still has a loss.
		let showsLoss = type.measuresPacketLoss && points.contains { $0.loss != nil }

		VStack(alignment: .leading, spacing: Spacing.card) {
			VStack(alignment: .leading, spacing: Spacing.medium) {
				ChartAxis.caption("Median \(type.latencyName)\(whose) · fastest to slowest · ms")
					.help("The line is each run’s median, the band its fastest to slowest probe; red dots mark runs with problems, the dashed line the alert threshold\(comparisonHelp)")

				ScheduleTrendChart(
					points: points,
					latestMedian: runPoints.last?.median,
					problemCount: runPoints.count(where: \.hasProblems),
					title: "\(type.latencyName.capitalizedFirst)\(whose) over time",
					threshold: schedule.alertRules.latencyAbove,
					domain: start...end,
					hoveredPoint: $hoveredPoint
				)
				.frame(height: 220)
			}

			if showsLoss {
				VStack(alignment: .leading, spacing: Spacing.medium) {
					ChartAxis.caption("Packet loss\(whose) · %")
						.help("Each run’s packet loss across its probes; the dashed line is the alert threshold\(comparisonHelp)")

					ScheduleLossChart(
						points: points,
						title: "Packet loss\(whose) over time",
						threshold: schedule.alertRules.lossAbove,
						domain: start...end,
						hoveredPoint: $hoveredPoint
					)
					.frame(height: 80)
				}
			}
		}
	}
}

/// One run's figures on the trend chart.
private struct ScheduleTrendPoint: Identifiable {
	let id: UUID
	let date: Date
	let fastest: Double?
	let median: Double?
	let slowest: Double?
	let loss: Double?
	/// The runs the point stands for, one unless `bucketed` merged several, and how many of them had problems: probes
	/// failed, or the run did not finish.
	let runCount: Int
	let problemCount: Int
	/// The stretch of time a point of `bucketed` covers; `nil` for a single run.
	let period: Range<Date>?
	/// The continuous stretch of runs the point is in, set by `segmented`: the charts draw each stretch as its own
	/// line, band and area, so they don't bridge a time the schedule didn't run.
	var segment = 0

	init(
		id: UUID,
		date: Date,
		fastest: Double?,
		median: Double?,
		slowest: Double?,
		loss: Double?,
		runCount: Int = 1,
		problemCount: Int,
		period: Range<Date>? = nil
	) {
		self.id = id
		self.date = date
		self.fastest = fastest
		self.median = median
		self.slowest = slowest
		self.loss = loss
		self.runCount = runCount
		self.problemCount = problemCount
		self.period = period
	}

	@MainActor
	init(_ record: MeasurementRecord) {
		self.init(
			id: record.id,
			date: record.createdAt,
			fastest: record.fastest,
			median: record.median,
			slowest: record.slowest,
			loss: record.packetLoss,
			problemCount: record.failureCount > 0 || record.status == .incomplete || record.status == .stopped ? 1 : 0
		)
	}

	var hasProblems: Bool {
		problemCount > 0
	}

	/// The most points the charts draw; a month of a five-minute schedule has over 8,000 runs.
	static let maximumCount = 360

	/// The points as the charts draw them: as they are when there are few, otherwise merged into at most `maximumCount`
	/// equal stretches of `domain`, each with the fastest and slowest of its runs, the median of their medians, the
	/// worst loss, and how many of its runs had problems, so no alert-worthy run disappears.
	static func bucketed(_ points: [ScheduleTrendPoint], domain: ClosedRange<Date>) -> [ScheduleTrendPoint] {
		guard points.count > maximumCount else {
			return points
		}

		let width = bucketWidth(domain)
		let buckets = Dictionary(grouping: points) { point in
			min(max(Int(point.date.timeIntervalSince(domain.lowerBound) / width), 0), maximumCount - 1)
		}

		return buckets.keys.sorted().compactMap { index in
			guard let points = buckets[index], let first = points.first else {
				return nil
			}

			let medians = points.compactMap(\.median).sorted()
			let start = domain.lowerBound.addingTimeInterval(Double(index) * width)

			return ScheduleTrendPoint(
				id: first.id,
				date: start.addingTimeInterval(width / 2),
				fastest: points.compactMap(\.fastest).min(),
				median: medians.isEmpty ? nil : medians[medians.count / 2],
				slowest: points.compactMap(\.slowest).max(),
				loss: points.compactMap(\.loss).max(),
				runCount: points.count,
				problemCount: points.reduce(0) { $0 + $1.problemCount },
				period: start..<start.addingTimeInterval(width)
			)
		}
	}

	/// The time each of `bucketed`'s stretches of `domain` covers.
	static func bucketWidth(_ domain: ClosedRange<Date>) -> TimeInterval {
		domain.upperBound.timeIntervalSince(domain.lowerBound) / Double(maximumCount)
	}

	/// The points, in time order, numbered by continuous stretch. A stretch ends at a gap of more than two and a half
	/// times the schedule's interval, or the width of a bucket if that is longer, since a shorter gap is too narrow to
	/// see: one missed run doesn't break the line, but a night asleep does. Runs from before the interval was
	/// shortened are further apart than that, so they show as dots until they leave the period.
	static func segmented(
		_ points: [ScheduleTrendPoint],
		interval: ScheduleInterval,
		domain: ClosedRange<Date>
	) -> [ScheduleTrendPoint] {
		let longestGap = 2.5 * max(interval.seconds, bucketWidth(domain))
		var segmented = points
		var segment = 0

		for index in segmented.indices.dropFirst() {
			if segmented[index].date.timeIntervalSince(segmented[index - 1].date) > longestGap {
				segment += 1
			}

			segmented[index].segment = segment
		}

		return segmented
	}

	/// The point the pointer at `date` is over: the nearest, as long as the pointer is within that point's stretch or
	/// `reach` of it, so that over a time the schedule didn't run, away from the runs around it, there is none.
	static func nearest(to date: Date, reach: TimeInterval, in points: [ScheduleTrendPoint]) -> ScheduleTrendPoint? {
		guard let nearest = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
			return nil
		}

		let stretch = points.filter { $0.segment == nearest.segment }

		if let first = stretch.first, let last = stretch.last, first.date <= date, date <= last.date {
			return nearest
		}

		return abs(nearest.date.timeIntervalSince(date)) <= reach ? nearest : nil
	}
}

/// The median line in its fastest-to-slowest band, with the alert threshold and problem runs in red.
private struct ScheduleTrendChart: View {
	let points: [ScheduleTrendPoint]
	/// The newest run's median and how many runs had problems, which bucketed points no longer tell, for VoiceOver.
	let latestMedian: Double?
	let problemCount: Int
	/// What the chart shows, for VoiceOver: the figure and, for a comparison, whose it is.
	let title: String
	let threshold: Double?
	let domain: ClosedRange<Date>
	@Binding var hoveredPoint: UUID?

	var body: some View {
		let maximum = max(points.compactMap(\.slowest).max() ?? 0, threshold ?? 0)
		let y = ChartAxis(upTo: maximum)

		Chart {
			ForEach(points) { point in
				if let fastest = point.fastest, let slowest = point.slowest {
					AreaMark(
						x: .value("Time", point.date),
						yStart: .value("Fastest", fastest),
						yEnd: .value("Slowest", slowest),
						series: .value("Stretch", point.segment)
					)
					.foregroundStyle(Color.gpBrand.opacity(0.16))
					// The descriptor's fastest and slowest series stand in for the band.
					.accessibilityHidden(true)
				}
			}

			ForEach(points) { point in
				if let median = point.median {
					LineMark(
						x: .value("Time", point.date),
						y: .value("Median", median),
						series: .value("Stretch", point.segment)
					)
					.foregroundStyle(Color.gpBrand)
					.lineStyle(StrokeStyle(lineWidth: 1.5))
				}
			}

			// A line needs two runs, so a stretch of one run is a dot.
			ForEach(Self.lone(points, \.median).filter { !$0.hasProblems }) { point in
				if let median = point.median {
					PointMark(x: .value("Time", point.date), y: .value("Median", median))
						.foregroundStyle(Color.gpBrand)
						.symbolSize(24)
				}
			}

			ForEach(points.filter(\.hasProblems)) { point in
				PointMark(x: .value("Time", point.date), y: .value("Median", point.median ?? 0))
					.foregroundStyle(Color.gpFailure)
					.symbolSize(24)
			}

			if let threshold {
				RuleMark(y: .value("Alert", threshold))
					.foregroundStyle(Color.gpFailure.opacity(0.6))
					.lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
					.accessibilityLabel("Alert threshold")
					.accessibilityValue("\(threshold.formattedLatency) ms")
			}
		}
		.chartXScale(domain: domain, range: ChartAxis.plotRange)
		.chartYScale(domain: 0...y.upper)
		.chartXAxis {
			AxisMarks(values: .automatic(desiredCount: 6)) { value in
				AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
					if let date = value.as(Date.self) {
						ChartAxis.tickLabel(Self.label(for: date, domain: domain))
					}
				}
			}
		}
		.chartYAxis {
			AxisMarks(position: .leading, values: y.ticks) { value in
				ChartAxis.gridLine

				AxisValueLabel {
					if let latency = value.as(Double.self) {
						ChartAxis.stackedLabel(ChartAxis.format(latency))
					}
				}
			}
		}
		.chartOverlay { proxy in
			ScheduleTrendHover(proxy: proxy, points: points, figure: .latency, hovered: $hoveredPoint)
		}
		.overlay {
			if points.allSatisfy({ $0.median == nil }) {
				ChartAxis.emptyLabel("No runs with figures in this period")
			}
		}
		.accessibilityLabel(title)
		.accessibilityValue(latestMedian.map { "Latest median \($0.formattedLatency) ms" } ?? "No figures")
		.accessibilityChartDescriptor(Descriptor(chart: self, upper: y.upper))
	}

	/// The audio graph and data table: the median, fastest and slowest over time.
	private struct Descriptor: AXChartDescriptorRepresentable {
		let chart: ScheduleTrendChart
		let upper: Double

		func makeChartDescriptor() -> AXChartDescriptor {
			let points = chart.points
			let summary = [
				chart.latestMedian.map { "Latest median \($0.formattedLatency) ms" } ?? "No figures",
				chart.threshold.map { "alert above \($0.formattedLatency) ms" },
				chart.problemCount > 0 ? "\(chart.problemCount) \(chart.problemCount == 1 ? "run" : "runs") with problems" : nil,
			]

			func series(_ name: String, _ value: KeyPath<ScheduleTrendPoint, Double?>) -> AXDataSeriesDescriptor {
				AXDataSeriesDescriptor(name: name, isContinuous: true, dataPoints: points.compactMap { point in
					point[keyPath: value].map { AXDataPoint(x: point.date.timeIntervalSinceReferenceDate, y: $0) }
				})
			}

			return AXChartDescriptor(
				title: chart.title,
				summary: summary.compactMap(\.self).joined(separator: ", "),
				xAxis: AXNumericDataAxisDescriptor.scheduleTime(chart.domain),
				yAxis: AXNumericDataAxisDescriptor(title: "Latency", range: 0...upper, gridlinePositions: []) { "\($0.formattedLatency) ms" },
				additionalAxes: [],
				series: [series("Median", \.median), series("Fastest", \.fastest), series("Slowest", \.slowest)]
			)
		}
	}

	/// The points that are the only one in their stretch with a value at `value`, which no line can draw.
	static func lone(
		_ points: [ScheduleTrendPoint],
		_ value: KeyPath<ScheduleTrendPoint, Double?>
	) -> [ScheduleTrendPoint] {
		let valued = points.filter { $0[keyPath: value] != nil }
		let counts = Dictionary(valued.map { ($0.segment, 1) }, uniquingKeysWith: +)

		return valued.filter { counts[$0.segment] == 1 }
	}

	/// Times for a day, dates for longer.
	static func label(for date: Date, domain: ClosedRange<Date>) -> String {
		domain.showsTimes
			? date.formatted(date: .omitted, time: .shortened)
			: date.formatted(.dateTime.day().month(.abbreviated))
	}
}

/// The mean packet loss of each run, with the alert threshold, on the trend chart's time scale with its x axis left
/// to the trend chart above.
private struct ScheduleLossChart: View {
	let points: [ScheduleTrendPoint]
	/// What the chart shows, for VoiceOver: the figure and, for a comparison, whose it is.
	let title: String
	let threshold: Double?
	let domain: ClosedRange<Date>
	@Binding var hoveredPoint: UUID?

	var body: some View {
		let upper = max(points.compactMap(\.loss).max() ?? 0, threshold ?? 0, 5)
		// Half the trend chart's steps, for a chart about a third as tall.
		let y = ChartAxis(upTo: upper, steps: 2)

		Chart {
			ForEach(points) { point in
				if let loss = point.loss {
					AreaMark(
						x: .value("Time", point.date),
						y: .value("Loss", loss),
						series: .value("Stretch", point.segment),
						stacking: .unstacked
					)
					.foregroundStyle(Color.gpFailure.opacity(0.18))

					LineMark(
						x: .value("Time", point.date),
						y: .value("Loss", loss),
						series: .value("Stretch", point.segment)
					)
					.foregroundStyle(Color.gpFailure.opacity(0.8))
					.lineStyle(StrokeStyle(lineWidth: 1))
				}
			}

			ForEach(ScheduleTrendChart.lone(points, \.loss)) { point in
				if let loss = point.loss {
					PointMark(x: .value("Time", point.date), y: .value("Loss", loss))
						.foregroundStyle(Color.gpFailure.opacity(0.8))
						.symbolSize(16)
				}
			}

			if let threshold {
				RuleMark(y: .value("Alert", threshold))
					.foregroundStyle(Color.gpFailure.opacity(0.6))
					.lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
					.accessibilityLabel("Alert threshold")
					.accessibilityValue("\(threshold.formatted()) %")
			}
		}
		.chartXScale(domain: domain, range: ChartAxis.plotRange)
		.chartYScale(domain: 0...y.upper)
		.chartXAxis(.hidden)
		.chartYAxis {
			AxisMarks(position: .leading, values: y.ticks) { value in
				ChartAxis.gridLine

				AxisValueLabel {
					if let loss = value.as(Double.self) {
						ChartAxis.stackedLabel(ChartAxis.format(loss))
					}
				}
			}
		}
		.chartOverlay { proxy in
			ScheduleTrendHover(proxy: proxy, points: points, figure: .loss, hovered: $hoveredPoint)
		}
		.accessibilityLabel(title)
		.accessibilityChartDescriptor(Descriptor(chart: self, upper: y.upper))
	}

	/// The audio graph and data table: each run's packet loss over time.
	private struct Descriptor: AXChartDescriptorRepresentable {
		let chart: ScheduleLossChart
		let upper: Double

		func makeChartDescriptor() -> AXChartDescriptor {
			let losses = chart.points.compactMap(\.loss)
			let summary = [
				losses.max().map { "Worst \($0.formatted(.number.precision(.fractionLength(0...1)))) %" } ?? "No figures",
				chart.threshold.map { "alert above \($0.formatted()) %" },
			]

			return AXChartDescriptor(
				title: chart.title,
				summary: summary.compactMap(\.self).joined(separator: ", "),
				xAxis: AXNumericDataAxisDescriptor.scheduleTime(chart.domain),
				yAxis: AXNumericDataAxisDescriptor(title: "Packet loss", range: 0...upper, gridlinePositions: []) {
					"\($0.formatted(.number.precision(.fractionLength(0...1)))) %"
				},
				additionalAxes: [],
				series: [
					AXDataSeriesDescriptor(name: "Packet loss", isContinuous: true, dataPoints: chart.points.compactMap { point in
						point.loss.map { AXDataPoint(x: point.date.timeIntervalSinceReferenceDate, y: $0) }
					}),
				]
			)
		}
	}
}

/// The point under the pointer on one of a trend's charts, which marks it on both: a rule at its time, a dot on the
/// chart's figure, and on the latency chart, the card with all of its figures.
private struct ScheduleTrendHover: View {
	enum Figure {
		case latency
		case loss
	}

	let proxy: ChartProxy
	let points: [ScheduleTrendPoint]
	let figure: Figure
	@Binding var hovered: UUID?

	/// How far from a run the pointer still picks it, beyond the stretch of runs it is in.
	static let reach: CGFloat = 8

	var body: some View {
		ChartHover(proxy: proxy, hovered: $hovered) { location in
			guard let date = proxy.value(atX: location.x, as: Date.self), let reached = proxy.value(atX: location.x + Self.reach, as: Date.self) else {
				return nil
			}

			return ScheduleTrendPoint.nearest(to: date, reach: reached.timeIntervalSince(date), in: points)?.id
		} span: { id in
			point(id).flatMap { proxy.position(forX: $0.date) }.map { $0...$0 }
		} marker: { id in
			if let point = point(id), let x = proxy.position(forX: point.date) {
				Rectangle()
					.fill(.gpTextTertiary.opacity(0.6))
					.frame(width: 1, height: proxy.plotSize.height)
					.position(x: x, y: proxy.plotSize.height / 2)

				if let value = value(of: point), let y = proxy.position(forY: value) {
					ChartHoverDot(color: color(of: point))
						.position(x: x, y: y)
				}
			}
		} card: { id in
			if figure == .latency, let point = point(id) {
				ScheduleTrendHoverCard(point: point)
			}
		}
	}

	private func point(_ id: UUID) -> ScheduleTrendPoint? {
		points.first { $0.id == id }
	}

	/// The figure the chart plots, where its line or dot is: a problem run without a median sits on the axis.
	private func value(of point: ScheduleTrendPoint) -> Double? {
		switch figure {
			case .latency: point.median ?? (point.hasProblems ? 0 : nil)
			case .loss: point.loss
		}
	}

	private func color(of point: ScheduleTrendPoint) -> Color {
		figure == .loss || point.hasProblems ? .gpFailure : .gpBrand
	}
}

/// A trend point's figures: when it ran, or the time a merged point covers and how many runs it merged, its median,
/// fastest to slowest and packet loss, and its problems.
private struct ScheduleTrendHoverCard: View {
	let point: ScheduleTrendPoint

	var body: some View {
		ChartHoverCard(title: title) {
			if let median = point.median {
				ChartHoverFigure(name: "Median", value: "\(median.formattedLatency) ms")
			}

			if let fastest = point.fastest, let slowest = point.slowest {
				ChartHoverFigure(name: "Fastest to slowest", value: "\(fastest.formattedLatency)–\(slowest.formattedLatency) ms")
			}

			if let loss = point.loss {
				ChartHoverFigure(name: "Packet loss", value: "\(loss.formattedPercent) %")
			}

			if point.median == nil, point.fastest == nil, point.loss == nil {
				Text("No figures")
			}

			if point.period != nil {
				ChartHoverFigure(name: "Runs", value: "\(point.runCount)")

				if point.hasProblems {
					ChartHoverFigure(name: "With problems", value: "\(point.problemCount)", isProblem: true)
				}
			} else if point.hasProblems {
				HStack(spacing: Spacing.iconGap) {
					FailureDot()

					Text("Run with problems")
				}
			}
		}
	}

	private var title: String {
		if let period = point.period {
			period.formatted(.interval.month(.abbreviated).day().hour().minute())
		} else {
			point.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
		}
	}
}

private extension AXNumericDataAxisDescriptor {
	/// A schedule chart's time axis, in seconds since the reference date, read out as times or dates like its labels.
	static func scheduleTime(_ domain: ClosedRange<Date>) -> AXNumericDataAxisDescriptor {
		AXNumericDataAxisDescriptor(
			title: "Time",
			range: domain.lowerBound.timeIntervalSinceReferenceDate...domain.upperBound.timeIntervalSinceReferenceDate,
			gridlinePositions: []
		) { seconds in
			let date = Date(timeIntervalSinceReferenceDate: seconds)

			return domain.showsTimes
				? date.formatted(date: .omitted, time: .shortened)
				: date.formatted(date: .abbreviated, time: .shortened)
		}
	}
}

private extension ClosedRange<Date> {
	/// Whether a schedule chart over this period tells its runs apart by time rather than by date: for a day or less.
	var showsTimes: Bool {
		upperBound.timeIntervalSince(lowerBound) <= 24 * 3600
	}
}
