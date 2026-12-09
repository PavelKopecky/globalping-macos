import SwiftUI

/// A run's key figures side by side on one card, in equal columns divided by hairlines: a small label, then the
/// figure with its unit, or the figures of two compared targets, and optionally a line beneath. Figures stay in the primary colour; a bad one gets a
/// small red dot beside its label. Figures roll to their new digits, and can be dimmed while they are still
/// provisional.
struct StatStrip: View {
	struct Stat: Identifiable {
		enum Value: Hashable {
			/// Still loading: a placeholder the size of a typical figure.
			case loading
			/// No figure, for example a latency when every probe failed: a dash.
			case missing
			case figure(String, unit: String?)
			/// A figure for each of two compared targets in their order, such as `5,4 vs 3,6 ms`.
			case pair(Side, Side, unit: String?)
			/// A short text rather than a number, such as an address; it shrinks a little, then truncates in the
			/// middle.
			case text(String)
		}

		/// One target's figure in a pair: written as a string literal, or `nil` for a dash.
		enum Side: Hashable, ExpressibleByStringLiteral, ExpressibleByNilLiteral {
			case figure(String)
			/// The target has no figure: a dash.
			case missing
			/// The target's results have not come in yet: a placeholder.
			case loading

			init(stringLiteral value: String) {
				self = .figure(value)
			}

			init(nilLiteral: ()) {
				self = .missing
			}
		}

		let title: String
		let value: Value
		/// Whether the value is bad, such as packet loss above zero.
		var isProblem = false
		/// A line beneath the figure, such as the difference between two targets.
		var detail: String?

		var id: String { title }
	}

	/// How far provisional figures fade: enough to read as not final, not so far that they look disabled. Other
	/// figures that can be provisional, such as the quick measure's, use it too.
	static let provisionalOpacity: Double = 0.6

	let stats: [Stat]
	/// Dims the figures, for example while only a few probes have reported.
	var isProvisional = false

	var body: some View {
		HStack(spacing: 0) {
			ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
				if index > 0 {
					Hairline(.row, axis: .vertical)
						.padding(.vertical, Spacing.large)
				}

				StatCell(stat: stat, isProvisional: isProvisional)
			}
		}
		.fixedSize(horizontal: false, vertical: true)
		.gpCard()
		.gpAnimation(Motion.state, value: isProvisional)
	}
}

private struct StatCell: View {
	let stat: StatStrip.Stat
	let isProvisional: Bool

	/// The line height of a figure, which shorter values such as texts are centred in.
	private static let figureHeight: CGFloat = 32

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: Spacing.iconGap) {
				Text(stat.title)
					.font(.gpColumnHeader)
					.foregroundStyle(.gpTextTertiary)
					.lineLimit(1)

				if stat.isProblem {
					FailureDot()
				}
			}

			figure
				.lineLimit(1)
				.frame(height: Self.figureHeight)
				.opacity(isProvisional ? StatStrip.provisionalOpacity : 1)

			if let detail = stat.detail {
				Text(detail)
					.font(.gpCaption)
					.monospacedDigit()
					.foregroundStyle(.gpTextSecondary)
					.lineLimit(1)
					.gpNumericTransition()
			}
		}
		.padding(.horizontal, Spacing.card)
		.padding(.vertical, Spacing.large)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.gpAnimation(Motion.number, value: stat.value)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(stat.title)
		.accessibilityValue(accessibilityValue)
	}

	@ViewBuilder
	private var figure: some View {
		switch stat.value {
			case .loading:
				// Sized like a typical figure, so the strip keeps its height while loading.
				Text(verbatim: "000")
					.font(.gpMetric)
					.gpSkeleton(true)
			case .missing:
				figureText(nil)
			case .figure(let text, let unit):
				HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
					figureText(text)

					if let unit {
						unitText(unit)
					}
				}
				.minimumScaleFactor(0.7)
			case .pair(let first, let second, let unit):
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					side(first)

					Text("vs")
						.font(.gpBody)
						.foregroundStyle(.gpTextTertiary)

					side(second)

					if let unit {
						unitText(unit)
					}
				}
				.minimumScaleFactor(0.6)
			case .text(let text):
				Text(text)
					.font(.system(size: 15, weight: .medium))
					.foregroundStyle(.gpTextPrimary)
					.minimumScaleFactor(0.8)
					.truncationMode(.middle)
					.textSelection(.enabled)
					.help(text)
		}
	}

	@ViewBuilder
	private func side(_ side: StatStrip.Stat.Side) -> some View {
		switch side {
			case .figure(let text): figureText(text)
			case .missing: figureText(nil)
			case .loading:
				// As wide as a short figure, so the pair does not jump when it arrives.
				Text(verbatim: "0,0")
					.font(.gpMetric)
					.gpSkeleton(true)
		}
	}

	/// A figure, or a dash in the tertiary colour without one.
	private func figureText(_ text: String?) -> some View {
		Text(text ?? "–")
			.font(.gpMetric)
			.foregroundStyle(text == nil ? .gpTextTertiary : .gpTextPrimary)
			.gpNumericTransition()
	}

	private func unitText(_ unit: String) -> some View {
		Text(unit)
			.font(.gpBody)
			.foregroundStyle(.gpTextTertiary)
	}

	private var accessibilityValue: String {
		func figure(_ text: String?, _ unit: String?) -> String {
			[text ?? "none", unit].compactMap(\.self).joined(separator: " ")
		}

		let value = switch stat.value {
			case .loading: "Loading"
			case .missing: "None"
			case .figure(let text, let unit): figure(text, unit)
			case .pair(let first, let second, let unit): "\(sideText(first)) versus \(figure(sideText(second), unit))"
			case .text(let text): text
		}

		return [value, stat.isProblem ? "problem" : nil, stat.detail].compactMap(\.self).joined(separator: ", ")
	}

	private func sideText(_ side: StatStrip.Stat.Side) -> String {
		switch side {
			case .figure(let text): text
			case .missing: "none"
			case .loading: "loading"
		}
	}
}

#Preview("Stat strip") {
	VStack(spacing: Spacing.card) {
		StatStrip(stats: [
			.init(title: "Fastest", value: .figure("0,6", unit: "ms")),
			.init(title: "Median", value: .figure("5,4", unit: "ms")),
			.init(title: "Slowest", value: .missing),
			.init(title: "Packet loss", value: .figure("2,8", unit: "%"), isProblem: true),
		])

		StatStrip(stats: [
			.init(title: "Latency", value: .pair("5,4", "3,6", unit: "ms"), detail: "−1,8 ms"),
			.init(title: "Hops", value: .loading),
			.init(title: "Destination", value: .text("2a04:4e42:200::485")),
			.init(title: "Packet loss", value: .pair("2,8", nil, unit: "%"), isProblem: true),
		], isProvisional: true)
	}
	.padding(Spacing.xLarge)
	.frame(width: 760)
	.background { Color.gpPage }
}
