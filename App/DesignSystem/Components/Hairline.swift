import SwiftUI

/// A 1 pt separator in the card's hairline colour, across its container or, vertical, between columns as tall as the
/// container lets it. Rows of a list are parted by the faint `row` strength, so a long list reads as one block;
/// sections, headers and columns by the full-strength `rule`.
struct Hairline: View {
	enum Strength {
		/// Between the rows of a list: the card's hairline at half strength.
		case row
		/// Between sections of a card, under a header and between columns: the card's hairline itself.
		case rule
	}

	let strength: Strength
	var axis: Axis = .horizontal

	init(_ strength: Strength, axis: Axis = .horizontal) {
		self.strength = strength
		self.axis = axis
	}

	var body: some View {
		Rectangle()
			.fill(.gpCardBorder.opacity(strength == .row ? 0.5 : 1))
			.frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
			.accessibilityHidden(true)
	}
}

#Preview("Hairlines") {
	HStack(spacing: Spacing.card) {
		VStack(spacing: 0) {
			ForEach(["Ping", "DNS", "HTTP"], id: \.self) { title in
				Text(title)
					.frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)

				Hairline(.row)
			}
		}

		Hairline(.rule, axis: .vertical)

		Text("Columns")
			.frame(maxWidth: .infinity, alignment: .leading)
	}
	.fixedSize(horizontal: false, vertical: true)
	.padding(Spacing.card)
	.gpCard()
	.padding(Spacing.xLarge)
	.frame(width: 360)
	.background { Color.gpPage }
}
