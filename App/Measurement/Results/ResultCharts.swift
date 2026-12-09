import Charts
import GlobalpingKit
import SwiftUI

/// A ping's per-packet round-trip times as a small line with a dot per packet in its latency colour. Lost packets
/// show as gaps marked by a hollow dot on the baseline.
struct RTTSparkline: View {
	/// Round-trip times in packet order; `nil` for a packet without a reply.
	let rtts: [Double?]

	var body: some View {
		Canvas { context, size in
			guard !rtts.isEmpty else {
				return
			}

			let values = rtts.compactMap(\.self)
			let top = max(values.max() ?? 1, 1)
			let bottom = values.min() ?? 0
			// Leaves room for the dots.
			let inset: CGFloat = 3
			let span = max(top - bottom, top * 0.2)
			let step = rtts.count > 1 ? (size.width - inset * 2) / CGFloat(rtts.count - 1) : 0

			func point(_ index: Int, _ rtt: Double) -> CGPoint {
				let fraction = (rtt - (top - span)) / span
				let x = rtts.count > 1 ? inset + step * CGFloat(index) : size.width / 2

				return CGPoint(x: x, y: inset + (size.height - inset * 2) * (1 - fraction))
			}

			var line = Path()
			var isDrawing = false

			for (index, rtt) in rtts.enumerated() {
				guard let rtt else {
					isDrawing = false
					continue
				}

				if isDrawing {
					line.addLine(to: point(index, rtt))
				} else {
					line.move(to: point(index, rtt))
					isDrawing = true
				}
			}

			context.stroke(line, with: .color(.gpTextTertiary.opacity(0.6)), lineWidth: 1.25)

			for (index, rtt) in rtts.enumerated() {
				if let rtt {
					let center = point(index, rtt)
					let dot = Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
					context.fill(dot, with: .color(Color(latency: rtt, type: .ping)))
				} else {
					let x = rtts.count > 1 ? inset + step * CGFloat(index) : size.width / 2
					let dot = Path(ellipseIn: CGRect(x: x - 2, y: size.height - inset - 2, width: 4, height: 4))
					context.stroke(dot, with: .color(.gpFailure), lineWidth: 1)
				}
			}
		}
		.accessibilityElement()
		.accessibilityLabel("Packet round-trip times")
		.accessibilityValue(rtts.map { $0.map { "\($0.formattedLatency) ms" } ?? "lost" }.joined(separator: ", "))
	}
}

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
/// Axes end on a round tick past every value.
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

		Chart(bins.filter { $0.count > 0 }) { bin in
			RectangleMark(
				xStart: .value("Latency", bin.lower + inset),
				xEnd: .value("Latency", bin.upper - inset),
				yStart: .value("Probes", 0),
				yEnd: .value("Probes", bin.count)
			)
			.foregroundStyle(Color(latency: bin.middle, type: type).opacity(0.85))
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

/// The average latency at each hop of every probe's path, one line per probe in the latency colour of its
/// destination, so slow segments stand out where lines climb.
struct HopLatencyChart: View {
	struct Series: Identifiable {
		let id: Int
		/// Where the probe is, which names its line for VoiceOver.
		let name: String
		let hops: [RouteHop]
		let color: Color
	}

	let series: [Series]
	/// Whether more paths may still come.
	var isRunning = false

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
		.overlay {
			if series.allSatisfy({ $0.hops.isEmpty }) {
				ChartAxis.emptyLabel(isRunning ? "No hops yet" : "No hops")
			}
		}
		.accessibilityLabel("Latency by hop")
		.accessibilityChartDescriptor(Descriptor(series: series, hopCount: hopCount, upper: y.upper))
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
