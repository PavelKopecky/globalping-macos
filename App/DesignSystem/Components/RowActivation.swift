import SwiftUI

extension View {
	/// Makes a list row open something, the way a button would: a click, VoiceOver's default action, and Return or
	/// Space while the row has keyboard focus (with keyboard navigation on in System Settings) all run `open`.
	///
	/// The row's focus ring follows its highlight, which reaches `RowMetrics.outset` past its sides.
	func gpOpensOnActivation(_ open: @escaping () -> Void) -> some View {
		modifier(RowActivation(open: open))
	}
}

private struct RowActivation: ViewModifier {
	let open: () -> Void

	@FocusState private var isFocused: Bool

	func body(content: Content) -> some View {
		content
			.onTapGesture(perform: open)
			// Like a button, a click doesn't take focus: only keyboard navigation does.
			.focusable(interactions: .activate)
			.focused($isFocused)
			.focusEffectDisabled()
			.overlay {
				if isFocused {
					RoundedRectangle(cornerRadius: CornerRadius.control)
						.strokeBorder(.gpBrand, lineWidth: 2)
						.padding(.horizontal, -RowMetrics.outset)
						.allowsHitTesting(false)
				}
			}
			.onKeyPress(keys: [.return, .space]) { _ in
				open()
				return .handled
			}
			.accessibilityAction(.default, open)
	}
}
