import SwiftUI

// Content sits on flat surfaces: an opaque card defined by its hairline, and insets inside it. What floats over
// content, such as the dropdowns and the location suggestions, is a card with a stronger outline and a shadow.

extension View {
	/// Puts the view on a card of the given shape: the card fill with a hairline, and in light mode a faint shadow.
	/// Inside another card it becomes an inset instead.
	func gpCard(in shape: some InsettableShape = .rect(cornerRadius: CornerRadius.card)) -> some View {
		modifier(CardSurface(shape: shape))
	}

	/// Puts a floating panel, such as a dropdown or a suggestion list that opens over other content, on the card fill
	/// with an outline and a soft shadow that lifts it off what it covers.
	func gpFloatingPanel(in shape: some InsettableShape) -> some View {
		environment(\.gpIsOnCard, true)
			.clipShape(shape)
			.overlay { shape.strokeBorder(.gpControlBorder) }
			.background {
				shape
					.fill(.gpCard)
					.shadow(color: .gpShadow.opacity(0.16), radius: 14, y: 6)
					.shadow(color: .gpShadow.opacity(0.06), radius: 2, y: 1)
			}
	}

	/// For a scroll view on the backdrop: on macOS 26 content scrolling out at the top fades and blurs away (the
	/// soft scroll edge effect) instead of being cut by the window's edge.
	@ViewBuilder
	func gpSoftScrollEdge() -> some View {
		if #available(macOS 26.0, *) {
			scrollEdgeEffectStyle(.soft, for: .top)
		} else {
			self
		}
	}
}

extension EnvironmentValues {
	/// Whether the view sits on a card, so nested cards render as insets.
	@Entry var gpIsOnCard = false
}

private struct CardSurface<CardShape: InsettableShape>: ViewModifier {
	let shape: CardShape

	@Environment(\.gpIsOnCard) private var isOnCard
	@Environment(\.colorScheme) private var colorScheme

	func body(content: Content) -> some View {
		content
			.environment(\.gpIsOnCard, true)
			.background {
				if isOnCard {
					shape
						.fill(.gpInsetFill)
						.overlay { shape.strokeBorder(.gpCardBorder) }
				} else {
					shape
						.fill(.gpCard)
						// In dark mode the hairline alone defines the card.
						.shadow(color: .gpShadow.opacity(colorScheme == .dark ? 0 : 0.06), radius: 2, y: 1)
						.overlay { shape.strokeBorder(.gpCardBorder) }
				}
			}
	}
}
