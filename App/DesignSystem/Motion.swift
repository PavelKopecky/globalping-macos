import SwiftUI

/// Shared animation curves, so motion feels the same everywhere. A container that grows or shrinks, such as a row's
/// detail opening or a banner arriving, moves with `reveal`; content cross-fading in place, such as loaded content
/// replacing a placeholder, with `content`; a control's choice moving, such as a segmented control's pill or a
/// checkbox, with `selection`; a component changing state with `state`; changing numbers rolling with `number`; and
/// the pointer's arrival with `hover`. The curves ease out without overshoot, except `selection`'s slight settle. Their
/// durations are the time to settle: most of the movement happens in the first half, so they read as quick and calm
/// rather than slow. Switching screens is instant.
///
/// Apply them with `gpAnimation(_:value:)`, or `withAnimation(Motion.reduced(_:reduceMotion))`: with Reduce Motion,
/// changes then apply at once, so nothing slides, grows or rotates, and repeating effects stand still.
enum Motion {
	/// A container growing or shrinking as content opens, closes or arrives, and whatever it moves along with it.
	static let reveal = Animation.spring(revealSpring)
	/// `reveal`'s curve, for motion driven frame by frame rather than by an animation.
	static let revealSpring = Spring.smooth(duration: 0.42)
	/// Content replacing other content in place, such as loaded content replacing a placeholder.
	static let content = Animation.smooth(duration: 0.32)
	/// A control's choice moving, such as a segmented control's pill sliding or a checkbox's check.
	static let selection = Animation.spring(duration: 0.36, bounce: 0.1)
	/// A component changing state, such as a status finishing or a field taking focus.
	static let state = Animation.smooth(duration: 0.28)
	/// Numbers rolling to their new value: long enough that the digits read as they turn.
	static let number = Animation.smooth(duration: 0.4)
	/// The pointer entering or leaving a control or row: short, so the feedback still feels immediate. Apply it with
	/// `gpHover(_:)`.
	static let hover = Animation.easeOut(duration: 0.15)

	/// `animation`, or none with Reduce Motion, for `withAnimation`.
	static func reduced(_ animation: Animation, _ reduceMotion: Bool) -> Animation? {
		reduceMotion ? nil : animation
	}
}

extension View {
	/// Animates the changes `value` causes with one of `Motion`'s curves, or applies them at once with Reduce Motion.
	func gpAnimation(_ animation: Animation, value: some Equatable) -> some View {
		modifier(ReducibleAnimation(animation: animation, value: value))
	}

	/// Rolls the digits of changing numbers, or cross-fades them with Reduce Motion.
	func gpNumericTransition() -> some View {
		modifier(NumericTransition())
	}
}

private struct ReducibleAnimation<Value: Equatable>: ViewModifier {
	let animation: Animation
	let value: Value

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content.animation(Motion.reduced(animation, reduceMotion), value: value)
	}
}

private struct NumericTransition: ViewModifier {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content.contentTransition(reduceMotion ? .opacity : .numericText())
	}
}
