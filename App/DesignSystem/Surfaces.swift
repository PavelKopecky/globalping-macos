import SwiftUI

// Content sits on flat surfaces: an opaque card defined by its hairline, and insets inside it. Liquid Glass is kept
// for what floats over content, such as the location suggestions; every availability check for it lives here.

extension View {
	/// Puts the view on a card of the given shape: the card fill with a hairline, and in light mode a faint shadow.
	/// Inside another card it becomes an inset instead.
	func gpCard(in shape: some InsettableShape = .rect(cornerRadius: CornerRadius.card)) -> some View {
		modifier(CardSurface(shape: shape))
	}

	/// Puts a floating panel, such as a suggestion list that opens over other content, on glass with a soft shadow
	/// that lifts it off what it covers. Before macOS 26 it is a thick material.
	@ViewBuilder
	func gpFloatingGlass(in shape: some Shape) -> some View {
		let content = environment(\.gpIsOnCard, true)

		if #available(macOS 26.0, *) {
			content
				.glassEffect(.regular, in: shape)
				.shadow(color: .gpShadow.opacity(0.18), radius: 18, y: 8)
		} else {
			content
				.background { shape.fill(.thickMaterial) }
				.overlay { shape.stroke(.gpControlBorder) }
				.shadow(color: .gpShadow.opacity(0.18), radius: 18, y: 8)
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
