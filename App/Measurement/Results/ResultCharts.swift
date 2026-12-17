import Charts
import GlobalpingKit
import SwiftUI

/// The packets of one probe as the globalping.io result table graphs them: a small box with a bar per packet, as
/// tall as its round-trip time on a scale shared by the table and in its latency colour. A packet without a reply
/// is a full-height bar in the colour of unavailable results. Like the website it shows the last 20 packets. It
/// draws with shapes only, so it is cheap enough for table rows.
struct PacketBars: View {
	/// Round-trip times in packet order; `nil` for a packet without a reply.
	let packets: [Double?]
	/// The round-trip time of a full-height bar.
	let scale: Double
	let type: MeasurementType

	nonisolated static let size = CGSize(width: 56, height: 24)

	var body: some View {
		HStack(alignment: .bottom, spacing: 1) {
			ForEach(Array(packets.suffix(20).enumerated()), id: \.offset) { _, rtt in
				Rectangle()
					.fill(rtt.map { Color(latency: $0, type: type) } ?? .gpStatusUnavailable)
					// Even the fastest packet shows as a sliver.
					.frame(height: rtt.map { max(Self.size.height * min($0 / max(scale, 0.001), 1), 2) } ?? Self.size.height)
			}
		}
		.frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
		.background(.gpWash)
		.clipShape(.rect(cornerRadius: 3))
		.accessibilityHidden(true)
	}
}

extension PingResult {
	/// The round-trip time of every packet in order, `nil` for a lost one. The raw output also shows lost packets;
	/// the parsed timings only list replies.
	var packetRTTs: [Double?] {
		let parsed = PingRawOutput(parsing: rawOutput)

		guard !parsed.packets.isEmpty else {
			return timings.map(\.rtt)
		}

		return parsed.packets.map { packet in
			if case .reply(let rtt) = packet {
				return rtt
			}

			return nil
		}
	}
}

extension RouteHop {
	/// The round-trip times of the hop's replies, then `nil` for every packet without one, as the website graphs a
	/// path's last hop.
	var packetRTTs: [Double?] {
		rtts + Array(repeating: nil, count: max(sent - received, 0))
	}
}

/// How the headline latencies of the probes spread: a histogram whose bars take the latency colour of their range.
/// Axes end on a round tick past every value. The pointer over a bar dims the others and shows its range and count.
struct LatencyDistributionChart: View {
	struct Bin: Identifiable {
		let lower: Double
		let upper: Double
		let count: Int

		var id: Double { lower }
		var middle: Double { (lower + upper) / 2 }
	}

	let latencies: [Double]
	let type: MeasurementType
	/// Whether more latencies may still come.
	var isRunning = false

	/// The bar under the pointer, by its range's lower end.
	@State private var hoveredBin: Double?

	/// With fewer latencies a histogram says nothing the table does not.
	static let minimumCount = 4

	/// About 20 bins of a round width covering all values from 0.
	static func bins(for latencies: [Double]) -> [Bin] {
		guard let maximum = latencies.max(), maximum > 0 else {
			return []
		}

		let width = ChartAxis.roundStep(atLeast: maximum / 20)
		let count = Int((maximum / width).rounded(.down)) + 1

		return (0..<count).map { index in
			let lower = Double(index) * width
			let upper = lower + width

			return Bin(lower: lower, upper: upper, count: latencies.count { $0 >= lower && $0 < upper })
		}
	}

	var body: some View {
		let bins = Self.bins(for: latencies)
		let x = ChartAxis(upTo: bins.last?.upper ?? 1)
		let y = ChartAxis(counts: max(bins.map(\.count).max() ?? 0, 3))

		// A small gap on both sides of each bar.
		let inset = (bins.first.map { $0.upper - $0.lower } ?? 0) * 0.08
		// None once more latencies changed the bins' width, until the pointer moves.
		let highlighted = bins.first { $0.lower == hoveredBin && $0.count > 0 }?.lower

		Chart(bins.filter { $0.count > 0 }) { bin in
			RectangleMark(
				xStart: .value("Latency", bin.lower + inset),
				xEnd: .value("Latency", bin.upper - inset),
				yStart: .value("Probes", 0),
				yEnd: .value("Probes", bin.count)
			)
			// The histogram has few bars, so the hovered one can stand out by redrawing them.
			.foregroundStyle(Color(latency: bin.middle, type: type).opacity(highlighted == nil || highlighted == bin.lower ? 0.85 : 0.35))
			.clipShape(.rect(topLeadingRadius: 3, topTrailingRadius: 3))
		}
		.chartXScale(domain: 0...x.upper, range: ChartAxis.plotRange)
		.chartYScale(domain: 0...y.upper)
		.chartXAxis {
			AxisMarks(values: x.ticks) { value in
				AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
					if let latency = value.as(Double.self) {
						ChartAxis.tickLabel(ChartAxis.format(latency))
					}
				}
			}
		}
		.chartYAxis {
			AxisMarks(position: .leading, values: y.ticks) { value in
				ChartAxis.gridLine

				AxisValueLabel {
					if let count = value.as(Double.self) {
						ChartAxis.label(ChartAxis.format(count))
					}
				}
			}
		}
		.chartOverlay { proxy in
			ChartHover(proxy: proxy, hovered: $hoveredBin) { location in
				proxy.value(atX: location.x, as: Double.self).flatMap { latency in
					bins.first { $0.count > 0 && $0.lower <= latency && latency < $0.upper }?.lower
				}
			} span: { lower in
				bins.first { $0.lower == lower && $0.count > 0 }.flatMap { bin in
					guard let start = proxy.position(forX: bin.lower + inset), let end = proxy.position(forX: bin.upper - inset) else {
						return nil
					}

					return start...end
				}
			} marker: { _ in
				EmptyView()
			} card: { lower in
				if let bin = bins.first(where: { $0.lower == lower }) {
					ChartHoverCard(title: "\(ChartAxis.format(bin.lower))–\(ChartAxis.format(bin.upper)) ms") {
						Text(bin.count == 1 ? "1 probe" : "\(bin.count) probes")
					}
				}
			}
		}
		.overlay {
			if latencies.isEmpty {
				ChartAxis.emptyLabel(isRunning ? "No latencies yet" : "No latencies")
			}
		}
		.accessibilityLabel("Latency distribution")
		.accessibilityChartDescriptor(Descriptor(bins: bins, latencies: latencies))
	}

	/// The audio graph and data table: probes per latency range.
	private struct Descriptor: AXChartDescriptorRepresentable {
		let bins: [Bin]
		let latencies: [Double]

		func makeChartDescriptor() -> AXChartDescriptor {
			let ranges = bins.map { "\($0.lower.formattedLatency) to \($0.upper.formattedLatency) ms" }
			let maximum = Double(bins.map(\.count).max() ?? 0)
			let median = latencies.sorted().dropFirst(latencies.count / 2).first

			return AXChartDescriptor(
				title: "Latency distribution",
				summary: median.map { "\(latencies.count) probes, median \($0.formattedLatency) ms" } ?? "No latencies",
				xAxis: AXCategoricalDataAxisDescriptor(title: "Latency", categoryOrder: ranges),
				yAxis: AXNumericDataAxisDescriptor(title: "Probes", range: 0...max(maximum, 1), gridlinePositions: []) { "\(Int($0)) probes" },
				additionalAxes: [],
				series: [
					AXDataSeriesDescriptor(name: "Probes", isContinuous: false, dataPoints: zip(ranges, bins).map { range, bin in
						AXDataPoint(x: range, y: Double(bin.count))
					}),
				]
			)
		}
	}
}

/// The ticks of a chart axis from zero: a round step, and the first tick at or past the largest value as its end.
struct ChartAxis {
	let step: Double
	let upper: Double

	/// About `steps` steps up to `maximum`.
	init(upTo maximum: Double, steps: Double = 4) {
		step = Self.roundStep(atLeast: max(maximum, 1) / steps)
		upper = max(step, (maximum / step).rounded(.up) * step)
	}

	/// Whole counts up to at least `maximum`, in steps of one up to six.
	init(counts maximum: Int) {
		step = maximum <= 6 ? 1 : (Double(maximum) / 4).rounded(.up)
		upper = (Double(maximum) / step).rounded(.up) * step
	}

	var ticks: [Double] {
		Array(stride(from: 0, through: upper + step / 2, by: step))
	}

	/// The plot with room at both ends of the x axis, so the first and the last tick's label is centred under its
	/// mark like the others instead of being pushed inwards or dropped.
	static var plotRange: PlotDimensionScaleRange {
		.plotDimension(startPadding: 10, endPadding: 16)
	}

	/// The only grid lines of a chart: horizontal hairlines.
	static var gridLine: some AxisMark {
		AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
			.foregroundStyle(.gpCardBorder.opacity(0.5))
	}

	/// A chart's title above it: what it plots and, after a middle dot, the unit its tick labels leave out.
	static func caption(_ text: String) -> some View {
		Text(text)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
	}

	/// A tick's value with up to two decimals, which the smallest step, 0.25, needs.
	static func format(_ value: Double) -> String {
		value.formatted(.number.precision(.fractionLength(0...2)))
	}

	static func label(_ text: String) -> some View {
		Text(text)
			.font(.gpSubLabel)
			.monospacedDigit()
			.foregroundStyle(.gpTextTertiary)
	}

	/// A y-axis label of charts stacked on one page: at least as wide as a four-digit value, so their plots start at
	/// the same x whatever their values.
	static func stackedLabel(_ text: String) -> some View {
		ZStack(alignment: .trailing) {
			label(format(8888))
				.hidden()

			label(text)
		}
	}

	/// An x-axis label centred under its tick: the axis places a label's leading edge there.
	static func tickLabel(_ text: String) -> some View {
		label(text)
			.visualEffect { content, proxy in
				content.offset(x: -proxy.size.width / 2)
			}
	}

	/// The note in the middle of a chart without data.
	static func emptyLabel(_ text: String) -> some View {
		Text(text)
			.font(.gpBody)
			.foregroundStyle(.gpTextTertiary)
	}

	/// The smallest of 1, 2, 2.5 and 5 times a power of ten that is at least `minimum`.
	static func roundStep(atLeast minimum: Double) -> Double {
		let magnitude = pow(10, floor(log10(minimum)))

		return [1, 2, 2.5, 5, 10].map { $0 * magnitude }.first { $0 >= minimum } ?? minimum
	}
}

/// What a chart shows for the item under the pointer, such as a run, a bar or a probe's line: `marker` over the plot
/// and a card beside it at the top of the plot. Use it as the chart's `chartOverlay`, with the hovered item's ID in
/// state that the chart's marks don't read unless they are few: moving the pointer then redraws only the overlay,
/// never the marks, of which a route of hundreds of probes has thousands. Arriving and leaving fade with
/// `Motion.hover`; moving from one item to another follows the pointer at once. It is a pointer affordance only:
/// VoiceOver reads the chart's `AXChartDescriptor`.
struct ChartHover<ID: Equatable, Marker: View, Card: View>: View {
	let proxy: ChartProxy
	@Binding var hovered: ID?
	/// The item under the pointer at a position in the plot, if any.
	let hit: (CGPoint) -> ID?
	/// The horizontal extent in the plot of what the item marks, which its card stays clear of; `nil` when the chart no
	/// longer has the item.
	let span: (ID) -> ClosedRange<CGFloat>?
	/// Drawn over the plot, in its coordinates.
	@ViewBuilder let marker: (ID) -> Marker
	@ViewBuilder let card: (ID) -> Card

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		GeometryReader { geometry in
			let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero

			ZStack(alignment: .topLeading) {
				Rectangle()
					.fill(.clear)
					.contentShape(.rect)
					.onContinuousHover { phase in
						switch phase {
							case .active(let location) where plot.contains(location):
								hover(hit(CGPoint(x: location.x - plot.minX, y: location.y - plot.minY)))
							case .active, .ended:
								hover(nil)
						}
					}

				if let hovered, let span = span(hovered) {
					ZStack(alignment: .topLeading) {
						ZStack {
							marker(hovered)
						}
						.frame(width: plot.width, height: plot.height)
						.offset(x: plot.minX, y: plot.minY)

						ChartHoverCardLayout(plot: plot, span: span) {
							card(hovered)
						}
					}
					.allowsHitTesting(false)
					.transition(.opacity)
				}
			}
		}
		.accessibilityHidden(true)
	}

	private func hover(_ id: ID?) {
		guard id != hovered else {
			return
		}

		withAnimation((id == nil) != (hovered == nil) ? Motion.reduced(Motion.hover, reduceMotion) : nil) {
			hovered = id
		}
	}
}

/// The card of a chart's hover: what the pointer is over, such as a time or a range, with an optional line under it
/// such as a probe's place, above its figures, which are `ChartHoverFigure`s or lines of text.
struct ChartHoverCard<Content: View>: View {
	let title: String
	var subtitle: String?
	@ViewBuilder let content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.xSmall) {
			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				Text(title)
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)

				if let subtitle {
					Text(subtitle)
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
				}
			}

			Grid(alignment: .leading, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.xxSmall) {
				content
			}
			.foregroundStyle(.gpTextSecondary)
		}
		.font(.gpBody)
		.lineLimit(1)
		.gpHoverCard()
	}
}

/// A figure on a chart's hover card: its name, and its value on the trailing edge, after a red dot when it is a
/// problem.
struct ChartHoverFigure: View {
	let name: String
	let value: String
	var isProblem = false

	var body: some View {
		GridRow {
			// Takes the card's spare width, so that values stay on its trailing edge under a longer title.
			Text(name)
				.frame(maxWidth: .infinity, alignment: .leading)

			HStack(spacing: Spacing.iconGap) {
				if isProblem {
					FailureDot()
				}

				Text(value)
					.monospacedDigit()
					.foregroundStyle(.gpTextPrimary)
			}
			.gridColumnAlignment(.trailing)
		}
	}
}

/// The dot on the point a chart's hover marks, ringed in the card's colour like the map's dots so that it stands out
/// from the line or band under it.
struct ChartHoverDot: View {
	let color: Color

	var body: some View {
		Circle()
			.fill(color)
			.padding(2)
			.background(.gpCard, in: .circle)
			.frame(width: 10, height: 10)
	}
}

/// Places a chart's hover card at the top of the plot beside what it describes: on the right, or on the left where
/// the plot has no room on the right, and always within the plot.
private struct ChartHoverCardLayout: Layout {
	/// The plot, in the overlay's coordinates.
	let plot: CGRect
	/// What the card describes, in the plot's coordinates.
	let span: ClosedRange<CGFloat>

	/// Wide enough for a probe's place and network on a route's chart.
	static let maximumWidth: CGFloat = 280

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		proposal.replacingUnspecifiedDimensions()
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for subview in subviews {
			let width = min(subview.sizeThatFits(.unspecified).width, Self.maximumWidth, plot.width)
			let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
			let right = plot.minX + span.upperBound + Spacing.small
			let left = plot.minX + span.lowerBound - Spacing.small - size.width
			let x = right + size.width <= plot.maxX ? right : max(left, plot.minX)

			subview.place(
				at: CGPoint(x: bounds.minX + x, y: bounds.minY + plot.minY + Spacing.xSmall),
				anchor: .topLeading,
				proposal: ProposedViewSize(size)
			)
		}
	}
}

/// The average latency at each hop of every probe's path, one line per probe in the latency colour of its
/// destination, so slow segments stand out where lines climb. The pointer at a line's dot, or above or below it at the
/// nearest hop, brings the line forward and shows its probe, the hop and its latency.
struct HopLatencyChart: View {
	struct Series: Identifiable {
		let id: Int
		/// Where the probe is: its network and its place.
		let network: String
		let place: String
		let hops: [RouteHop]
		let color: Color

		/// The probe's place and network, which name its line for VoiceOver.
		var name: String {
			"\(place), \(network)"
		}
	}

	/// A hop of one probe's line.
	struct HopID: Equatable {
		let series: Int
		let hop: Int
	}

	let series: [Series]
	/// Whether more paths may still come.
	var isRunning = false

	/// The hop under the pointer.
	@State private var hoveredHop: HopID?

	/// How far above or below a line's dot at the hop nearest the pointer the pointer still picks the line.
	static let hoverReach: CGFloat = 12

	var body: some View {
		let hopCount = max(series.map { $0.hops.count }.max() ?? 1, 2)
		let y = ChartAxis(upTo: series.flatMap { $0.hops.compactMap(\.average) }.max() ?? 1)

		Chart {
			ForEach(series) { series in
				ForEach(series.hops.filter { $0.average != nil }) { hop in
					LineMark(
						x: .value("Hop", hop.number),
						y: .value("Latency", hop.average ?? 0),
						series: .value("Probe", series.id)
					)
					.foregroundStyle(series.color)
					.lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
					.interpolationMethod(.linear)
					// The hop's dot as the line's symbol rather than a mark of its own, which would double the marks
					// to lay out: a route of hundreds of probes has thousands of hops.
					.symbol(.circle)
					.symbolSize(14)
				}
			}
		}
		.chartXScale(domain: 1...hopCount, range: ChartAxis.plotRange)
		.chartYScale(domain: 0...y.upper)
		.chartXAxis {
			AxisMarks(values: Array(stride(from: 1, through: hopCount, by: max(1, (hopCount + 9) / 10)))) { value in
				AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled, horizontalSpacing: 0) {
					if let hop = value.as(Int.self) {
						ChartAxis.tickLabel("\(hop)")
					}
				}
			}
		}
		.chartYAxis {
			AxisMarks(position: .leading, values: y.ticks) { value in
				ChartAxis.gridLine

				AxisValueLabel {
					if let latency = value.as(Double.self) {
						ChartAxis.label(ChartAxis.format(latency))
					}
				}
			}
		}
		.chartOverlay { proxy in
			ChartHover(proxy: proxy, hovered: $hoveredHop) { location in
				Self.hop(at: location, in: series, proxy: proxy)
			} span: { id in
				hop(id).flatMap { proxy.position(forX: $0.hop.number) }.map { $0...$0 }
			} marker: { id in
				if let line = hop(id), let average = line.hop.average, let x = proxy.position(forX: line.hop.number), let y = proxy.position(forY: average) {
					let path = Path { path in
						path.addLines(line.series.hops.compactMap { hop in
							hop.average.flatMap { average in
								proxy.position(forX: hop.number).flatMap { x in proxy.position(forY: average).map { CGPoint(x: x, y: $0) } }
							}
						})
					}

					// Over the other lines, with an edge in the card's colour that parts it from those of its colour.
					path.stroke(.gpCard, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
					path.stroke(line.series.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

					ChartHoverDot(color: line.series.color)
						.position(x: x, y: y)
				}
			} card: { id in
				if let line = hop(id), let average = line.hop.average {
					ChartHoverCard(title: line.series.network, subtitle: line.series.place) {
						ChartHoverFigure(name: "Hop", value: "\(line.hop.number)")
						ChartHoverFigure(name: "Average", value: "\(average.formattedLatency) ms")
					}
				}
			}
		}
		.overlay {
			if series.allSatisfy({ $0.hops.isEmpty }) {
				ChartAxis.emptyLabel(isRunning ? "No hops yet" : "No hops")
			}
		}
		.accessibilityLabel("Latency by hop")
		.accessibilityChartDescriptor(Descriptor(series: series, hopCount: hopCount, upper: y.upper))
	}

	/// The line and hop of an ID, if the chart still has them.
	private func hop(_ id: HopID) -> (series: Series, hop: RouteHop)? {
		guard let series = series.first(where: { $0.id == id.series }), let hop = series.hops.first(where: { $0.number == id.hop }) else {
			return nil
		}

		return (series, hop)
	}

	/// The line whose dot at the hop nearest the pointer is closest to it vertically, within `hoverReach`.
	private static func hop(at location: CGPoint, in series: [Series], proxy: ChartProxy) -> HopID? {
		guard let number = proxy.value(atX: location.x, as: Double.self).map({ Int($0.rounded()) }) else {
			return nil
		}

		let nearest = series.compactMap { series -> (id: HopID, distance: CGFloat)? in
			guard let average = series.hops.first(where: { $0.number == number })?.average, let y = proxy.position(forY: average) else {
				return nil
			}

			return (HopID(series: series.id, hop: number), abs(y - location.y))
		}
		.min { $0.distance < $1.distance }

		return nearest.flatMap { $0.distance <= hoverReach ? $0.id : nil }
	}

	/// The audio graph and data table: a line per probe, named after where it is.
	private struct Descriptor: AXChartDescriptorRepresentable {
		let series: [Series]
		let hopCount: Int
		let upper: Double

		func makeChartDescriptor() -> AXChartDescriptor {
			AXChartDescriptor(
				title: "Latency by hop",
				summary: "Average latency at each hop of \(series.count) probes’ paths",
				xAxis: AXNumericDataAxisDescriptor(title: "Hop", range: 1...Double(hopCount), gridlinePositions: []) { "hop \(Int($0))" },
				yAxis: AXNumericDataAxisDescriptor(title: "Latency", range: 0...upper, gridlinePositions: []) { "\($0.formattedLatency) ms" },
				additionalAxes: [],
				series: series.map { series in
					AXDataSeriesDescriptor(name: series.name, isContinuous: true, dataPoints: series.hops.compactMap { hop in
						hop.average.map { AXDataPoint(x: Double(hop.number), y: $0) }
					})
				}
			)
		}
	}
}
