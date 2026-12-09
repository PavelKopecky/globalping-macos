import GlobalpingKit
import SwiftUI

/// Latencies at row size followed by their unit: the figures in 13 pt medium with tabular digits, then `ms` in the
/// tertiary colour a size smaller, `Spacing.xSmall` after them as in a stat strip. The caller colours the figures,
/// usually with `gpLatencyForeground(_:type:)`, and may give several, such as `5,4 · 12 · 98`, which then share the
/// one unit.
struct LatencyFigure<Figures: View>: View {
	private let figures: Figures

	init(@ViewBuilder figures: () -> Figures) {
		self.figures = figures()
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
			figures
				.font(.gpBodyMedium)

			Text("ms")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextTertiary)
		}
		.monospacedDigit()
		.lineLimit(1)
		.fixedSize()
	}
}

#Preview("Latency figures") {
	VStack(alignment: .leading, spacing: Spacing.medium) {
		LatencyFigure {
			Text(verbatim: "5,4")
				.gpLatencyForeground(5.4, type: .ping)
		}

		LatencyFigure {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
				Text(verbatim: "0,6")
					.gpLatencyForeground(0.6, type: .ping)

				Text(verbatim: "·")
					.foregroundStyle(.gpTextTertiary)

				Text(verbatim: "98")
					.gpLatencyForeground(98, type: .ping)
			}
		}
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
