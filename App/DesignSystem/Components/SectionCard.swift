import SwiftUI

/// A titled card on the page, used to group related results, with an optional accessory, such as the card's
/// controls, on the trailing side of the title. The header row is as tall as a regular control, so titles sit alike
/// with and without an accessory. Cards inside it render as insets.
struct SectionCard<Content: View, Accessory: View>: View {
	let title: String
	@ViewBuilder var accessory: Accessory
	@ViewBuilder var content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.large) {
			HStack(spacing: Spacing.medium) {
				Text(title)
					.font(.gpCardTitle)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)
					.accessibilityAddTraits(.isHeader)

				Spacer(minLength: Spacing.small)
				accessory
			}
			.frame(height: ControlMetrics.height(for: .regular))

			content
		}
		.padding(Spacing.card)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
	}
}

extension SectionCard where Accessory == EmptyView {
	init(_ title: String, @ViewBuilder content: () -> Content) {
		self.init(title: title, accessory: { EmptyView() }, content: content)
	}
}

#Preview("Section card") {
	VStack(spacing: Spacing.card) {
		SectionCard("Overview") {
			Text("Content goes here.")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
		}

		SectionCard(title: "Probes") {
			Button("Copy Output", systemImage: "doc.on.doc") {}
				.gpGhostButtonStyle()
		} content: {
			Text("PING cdn.jsdelivr.net (104.16.85.20) 56(84) bytes of data.")
				.font(.gpRawOutput)
				.textSelection(.enabled)
		}
	}
	.padding(Spacing.xLarge)
	.frame(width: 480)
	.background { Color.gpPage }
}
