import GlobalpingKit
import SwiftUI

/// How the results differ between groups of probes, laid out like the globalping.io breakdown: a column per
/// requested location or inferred group, with the metrics stacked in it. When comparing, each target has a heading
/// and its own set of columns. The columns share the card's width equally down to a minimum width; below it they
/// keep that width and scroll sideways.
struct BreakdownView: View {
	let breakdown: MeasurementBreakdown

	/// The width of the card's content.
	@State private var width: CGFloat = 0

	private static let minimumColumnWidth: CGFloat = 210
	/// The padding inside a column. The grid reaches this far into the card's padding, so the cells' text lines up
	/// with the card's title.
	private static let cellInset = Spacing.medium

	/// The width the columns share when they fit: the card's content and the insets of the outer columns. Also the
	/// visible width of the grid when it scrolls.
	private var gridWidth: CGFloat {
		width + 2 * Self.cellInset
	}

	private var isScrolling: Bool {
		gridWidth / CGFloat(breakdown.columns.count) < Self.minimumColumnWidth
	}

	private var columnWidth: CGFloat {
		isScrolling ? Self.minimumColumnWidth : gridWidth / CGFloat(breakdown.columns.count)
	}

	var body: some View {
		SectionCard(title: breakdown.title) {
			if breakdown.offlineCount > 0 {
				Text("\(breakdown.offlineCount) offline \(breakdown.offlineCount == 1 ? "probe" : "probes") excluded")
					.font(.gpCaption)
					.foregroundStyle(.gpTextSecondary)
			}
		} content: {
			Group {
				if isScrolling {
					// The scroll view reaches the card's edges, so the columns are cut off there rather than inside the
					// card's padding.
					ScrollView(.horizontal) {
						targets
							.padding(.horizontal, Spacing.card - Self.cellInset)
							// Room for the overlay scroller below the last range bar.
							.padding(.bottom, Spacing.small)
					}
					.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, -Spacing.card)
				} else {
					targets
						.padding(.horizontal, -Self.cellInset)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
		}
	}

	/// Each target's columns, under its heading and parted by a line when comparing.
	private var targets: some View {
		VStack(alignment: .leading, spacing: 0) {
			ForEach(Array(breakdown.targets.enumerated()), id: \.offset) { index, target in
				if breakdown.targets.count > 1 {
					if index > 0 {
						Hairline(.rule)
							.padding(.horizontal, Self.cellInset)
							.padding(.top, Spacing.large)
							.padding(.bottom, Spacing.medium)
					}

					heading(of: target)
				}

				grid(of: target)
			}
		}
	}

	/// A target's name, which stays in view while the columns scroll, as the website's sticky heading does.
	private func heading(of target: BreakdownTarget) -> some View {
		let restingX = Spacing.card - Self.cellInset
		let isScrolling = isScrolling

		return HStack(spacing: Spacing.iconGap) {
			Image(systemName: "scope")
				.foregroundStyle(.gpTextTertiary)
				.accessibilityHidden(true)

			Text(target.name)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)
				.truncationMode(.middle)
		}
		.font(.gpBodySemibold)
		.padding(.horizontal, Self.cellInset)
		.padding(.bottom, Spacing.small)
		.frame(width: gridWidth, alignment: .leading)
		.visualEffect { content, proxy in
			content.offset(x: isScrolling ? max(0, restingX - proxy.frame(in: .scrollView(axis: .horizontal)).minX) : 0)
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}

	/// A target's columns: a header row with the groups, then a row per metric, so a metric lines up across the
	/// columns however its cells wrap.
	private func grid(of target: BreakdownTarget) -> some View {
		// The first range explains its markers; the website repeats this on every range.
		let legendMetric = target.rows.first(where: \.showsOrder)?.metric

		return Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
			GridRow {
				ForEach(Array(breakdown.columns.enumerated()), id: \.offset) { _, column in
					columnHeader(column)
						.padding(.horizontal, Self.cellInset)
						.padding(.bottom, Spacing.xSmall)
						.frame(width: columnWidth, alignment: .leading)
				}
			}

			ForEach(target.rows, id: \.metric) { row in
				GridRow {
					ForEach(Array(zip(breakdown.columns, row.cells).enumerated()), id: \.offset) { _, item in
						BreakdownCellView(row: row, cell: item.1, showsLegend: row.metric == legendMetric)
							.padding(.horizontal, Self.cellInset)
							.padding(.top, Spacing.small)
							.frame(width: columnWidth, alignment: .leading)
							// A container named after the metric and the group, which the cell's own text leaves out.
							.accessibilityElement(children: .contain)
							.accessibilityLabel("\(row.label), \(item.0.label)")
					}
				}
			}
		}
		.overlay(alignment: .topLeading) {
			ForEach(1..<breakdown.columns.count, id: \.self) { index in
				Hairline(.rule, axis: .vertical)
					.offset(x: CGFloat(index) * columnWidth)
			}
		}
	}

	/// The group's name with its probe count in a pill, a step smaller and lighter than the name.
	private func columnHeader(_ column: BreakdownColumn) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
			Text(column.label)
				.font(.gpBodySemibold)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(2)

			Text(column.probeCount == 1 ? "1 probe" : "\(column.probeCount) probes")
				.font(.gpSubLabel)
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
				.padding(.horizontal, Spacing.small)
				.padding(.vertical, 1)
				.background(.gpWash, in: .capsule)
				.fixedSize()
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}
}

/// One group's value for a metric: the metric's name leading and its value trailing, as on the website, with the
/// range bar below a numeric value. The value drops below the name when the column is too narrow for both.
///
/// The name and the value share the body size; the legend, the counts of categories and the scale a step smaller.
/// The average, or a lone figure, is semibold, counts and categories medium, and everything else regular. The name and
/// the emphasised figures are in the primary colour, the minimum and maximum, units, counts and quiet values in the
/// secondary one, and the slashes, the legend and the scale in the tertiary one.
private struct BreakdownCellView: View {
	let row: BreakdownMetricRow
	let cell: BreakdownCell
	/// Whether the name is followed by the key to the range's markers.
	let showsLegend: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.xSmall) {
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
					label

					Spacer(minLength: 0)

					value
						.lineLimit(1)
				}

				VStack(alignment: .leading, spacing: Spacing.xxSmall) {
					label
						.fixedSize(horizontal: false, vertical: true)

					value
						.multilineTextAlignment(.trailing)
						.fixedSize(horizontal: false, vertical: true)
						.frame(maxWidth: .infinity, alignment: .trailing)
				}
			}

			if case .numeric(let summary) = cell, let range = summary.range {
				BreakdownRangeBar(range: range, scaleLabel: row.scaleLabel.map(localized))
			}
		}
	}

	/// The metric's name, which the cell's accessibility container already reads.
	private var label: some View {
		(Text(row.label).font(.gpBody).foregroundStyle(.gpTextPrimary) + (showsLegend ? Text(verbatim: " ") + Self.legend : Text(verbatim: "")))
			.help(help)
			.accessibilityHidden(true)
	}

	/// `(▲ min / ● avg / ▼ max)`, the markers in their colour on the bar.
	private static var legend: Text {
		let parts = [("▲", "min"), ("●", "avg"), ("▼", "max")].map { glyph, name in
			Text(verbatim: glyph).font(.system(size: 7)).baselineOffset(1).foregroundStyle(.gpTextSecondary) + Text(verbatim: "\u{2009}\(name)")
		}

		return (Text(verbatim: "(") + parts.dropFirst().reduce(parts[0]) { $0 + Text(verbatim: " / ") + $1 } + Text(verbatim: ")"))
			.font(.gpSubLabel)
			.foregroundStyle(.gpTextTertiary)
	}

	/// What the metric's values show, and the scale of its range bars.
	private var help: String {
		var parts: [String] = []

		if row.showsOrder {
			parts.append("The minimum, average and maximum; on the bar ▲ marks the minimum, ● the average and ▼ the maximum")
		}

		if let scaleLabel = row.scaleLabel {
			parts.append("Bars run from 0 to \(localized(scaleLabel))")
		}

		return parts.isEmpty ? row.label : parts.joined(separator: ". ") + "."
	}

	@ViewBuilder
	private var value: some View {
		switch cell {
			case .numeric(let summary):
				figures(summary)
					.monospacedDigit()
					.accessibilityLabel(spokenFigures(summary))
			case .categories(let items):
				categories(items)
					.accessibilityLabel(items.map { "\($0.label)\($0.isProblem ? ", problem" : ""), \($0.count)" }.joined(separator: "; "))
			case .count(let count, let isProblem):
				// Red for a problem, as a problem category is.
				if count == 0 {
					quiet(Text(verbatim: "0"))
				} else {
					Text("\(count)")
						.font(.gpBodyMedium)
						.monospacedDigit()
						.foregroundStyle(isProblem ? .gpFailure : .gpTextPrimary)
				}
			case .noFailures:
				quiet(Text("None"))
			case .empty:
				quiet(Text(verbatim: "–"))
		}
	}

	/// A value with nothing to report, such as a zero count or no failures.
	private func quiet(_ text: Text) -> Text {
		text.font(.gpBody).foregroundStyle(.gpTextSecondary)
	}

	/// `12.1 / 24.3 / 80.9 ms`, the average emphasised and the minimum and maximum muted, or a single value when
	/// all three read the same. A value of zero throughout is quiet.
	private func figures(_ summary: BreakdownNumericSummary) -> Text {
		let unit = row.unit.map { quiet(Text(verbatim: " \($0.rawValue)")) } ?? Text(verbatim: "")
		let emphasised = { (text: String) in
			summary.isMuted ? quiet(Text(localized(text))) : Text(localized(text)).font(.gpBodySemibold).foregroundStyle(.gpTextPrimary)
		}

		switch summary.texts {
			case .single(let text):
				return emphasised(text) + unit
			case .range(let min, let avg, let max):
				let separator = Text(verbatim: " / ").font(.gpBody).foregroundStyle(.gpTextTertiary)

				return quiet(Text(localized(min))) + separator + emphasised(avg) + separator + quiet(Text(localized(max))) + unit
		}
	}

	/// The figures with their roles, which the slashes leave to the eye.
	private func spokenFigures(_ summary: BreakdownNumericSummary) -> String {
		let unit = row.unit.map { " \($0.rawValue)" } ?? ""

		switch summary.texts {
			case .single(let text):
				return localized(text) + unit
			case .range(let min, let avg, let max):
				return "average \(localized(avg))\(unit), minimum \(localized(min)), maximum \(localized(max))"
		}
	}

	/// `200 (11×), 404 (1×)`: problem values in red, the counts muted.
	private func categories(_ items: [BreakdownCategoryItem]) -> Text {
		items.enumerated().reduce(Text(verbatim: "")) { text, item in
			let (index, category) = item
			let label = Text(category.label).font(.gpBodyMedium).foregroundStyle(category.isProblem ? .gpFailure : .gpTextPrimary)
			let count = Text(verbatim: " (\(category.count)×)").font(.gpSubLabel).monospacedDigit().foregroundStyle(.gpTextSecondary)

			return text + quiet(Text(verbatim: index > 0 ? ", " : "")) + label + count
		}
	}
}

/// A figure the kit formats as the website does, with a point before any decimals, in the user's decimal separator
/// like the app's other figures.
private func localized(_ figure: String) -> String {
	figure.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
}

/// A metric's range as the globalping.io breakdown draws it: a track from zero to the metric's scale, faintly in
/// the latency colours in light mode, the span from the minimum to the maximum in the full colours, and markers on it, an upward
/// triangle at the minimum, a dot at the average and a downward triangle at the maximum. The ends of the scale
/// are labelled below.
private struct BreakdownRangeBar: View {
	let range: BreakdownRange
	let scaleLabel: String?

	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		VStack(spacing: 0) {
			// On a dark card the faint colours would turn muddy, so the track is neutral there.
			Capsule()
				.fill(colorScheme == .dark ? AnyShapeStyle(.gpBarTrack) : AnyShapeStyle(gradient.opacity(0.3)))
				.overlay {
					BarSpan(start: range.min, end: range.max, minimumWidth: 0)
						.fill(gradient)
				}
				.frame(height: 4)
				.frame(height: BreakdownRangeMarker.height)
				.overlay {
					marker(.minimum, at: range.min)
					marker(.maximum, at: range.max)
					marker(.average, at: range.avg)
				}

			HStack {
				Text(verbatim: "0")

				Spacer()

				if let scaleLabel {
					Text(scaleLabel)
				}
			}
			.font(.gpSubLabel)
			.monospacedDigit()
			.foregroundStyle(.gpTextTertiary)
			.lineLimit(1)
		}
		.accessibilityHidden(true)
	}

	/// A marker with a ring in the card's colour, which parts it from the bar and from a marker beside it.
	private func marker(_ kind: BreakdownRangeMarker.Kind, at position: Double) -> some View {
		let shape = BreakdownRangeMarker(kind: kind, position: position)

		return shape
			.stroke(.gpCard, style: StrokeStyle(lineWidth: 5, lineJoin: .round))
			.overlay {
				shape
					.fill(.gpTextSecondary)
					.stroke(.gpTextSecondary, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
			}
	}

	/// The latency colours from zero to `colorScale`, slowest beyond it.
	private var gradient: LinearGradient {
		let scale = max(range.colorScale, 0.01)
		let stops = stride(from: 0.0, through: 1.0, by: 0.125).map { position in
			Gradient.Stop(color: Color(LatencyScale.color(forLatency: min(position / scale, 1) * 200, maximum: 200)), location: position)
		}

		return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
	}
}

/// A marker of a `BreakdownRangeBar`, centred on a share of the bar's width.
private struct BreakdownRangeMarker: Shape {
	enum Kind {
		case minimum
		case average
		case maximum
	}

	let kind: Kind
	let position: Double

	static let height: CGFloat = 14

	func path(in rect: CGRect) -> Path {
		let center = CGPoint(x: rect.minX + rect.width * min(max(position, 0), 1), y: rect.midY)

		switch kind {
			case .average:
				return Path(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5))
			case .minimum, .maximum:
				// The tip points up for the minimum and down for the maximum.
				let direction: CGFloat = kind == .minimum ? -1 : 1
				var path = Path()

				path.move(to: CGPoint(x: center.x, y: center.y + 2.5 * direction))
				path.addLine(to: CGPoint(x: center.x + 2.75, y: center.y - 2.5 * direction))
				path.addLine(to: CGPoint(x: center.x - 2.75, y: center.y - 2.5 * direction))
				path.closeSubpath()

				return path
		}
	}
}
