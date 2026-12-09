import SwiftUI

// Expanding and collapsing: the container's height animates and its content is uncovered from the top edge, as if
// it had always been there under the container's bottom edge. The content itself never fades, scales or moves.
//
// Everything around the container has to move with it, so change the condition in a transaction that animates the
// whole window, as `withAnimation` or a binding's `animation(_:)` do, rather than with `animation(_:value:)` on the
// container: the views outside that would jump to their final place while the container still animates.

extension View {
	/// The transition of content that an expanding container reveals, such as the options under Advanced: clipped
	/// from the bottom while the container grows, and again while it shrinks. Change the condition with
	/// `Motion.reveal` for the whole window, which the container's height then follows too. With Reduce Motion the
	/// content cross-fades instead. Inside a lazy stack, reveal content with `LazyStackReveal`.
	///
	/// Not for a window its hosting controller sizes to its content: AppKit resizing the window to each frame of
	/// the animated layout loops until the app crashes. The menu bar panel's window follows its content itself.
	func gpRevealTransition() -> some View {
		modifier(RevealTransition())
	}

	/// Clips the view at the bottom edge of its bounds while they animate, for a container whose content is
	/// replaced by content of another height, such as a form's options when the type changes. Replace the content
	/// without animation, with `.transaction(value:)` clearing the animation on a stack that holds it, so only the
	/// container moves: on a `Group`, the modifier reaches only the views inside, while the swap itself happens in the
	/// stack around it and still animates. A `.transition(.identity)` would also take the content away at once when
	/// the container itself goes.
	func gpRevealBounds() -> some View {
		clipShape(BottomEdgeClip())
	}
}

/// Content that opens and closes inside a lazy stack, such as a table row's detail: revealed the way
/// `gpRevealTransition()` reveals it, along `Motion.revealSpring`, and built only while it shows.
///
/// A lazy stack moves the views below one whose height animates on their own rather than with it, so rows it builds
/// as they scroll into view slide across the opening or closing content. Here the reveal advances on every frame
/// through ordinary updates instead, which the stack lays out like any other change. Change `isExpanded` without
/// animation. With Reduce Motion the content opens and closes at once.
struct LazyStackReveal<Content: View>: View {
	let isExpanded: Bool
	@ViewBuilder let content: () -> Content

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	/// When the current movement started, while one runs.
	@State private var start: Date?
	/// The fraction shown when the current movement started.
	@State private var origin: CGFloat = 0
	@State private var target: CGFloat

	init(isExpanded: Bool, @ViewBuilder content: @escaping () -> Content) {
		self.isExpanded = isExpanded
		self.content = content
		_target = State(initialValue: isExpanded ? 1 : 0)
	}

	var body: some View {
		TimelineView(.animation(paused: start == nil)) { context in
			let fraction = fraction(at: context.date)

			if fraction > 0 {
				content()
					.modifier(Reveal(fraction: min(fraction, 1)))
			}
		}
		.onChange(of: isExpanded) {
			let now = Date.now
			origin = reduceMotion ? 0 : fraction(at: now)
			start = reduceMotion ? nil : now
			target = isExpanded ? 1 : 0
		}
		.task(id: start) {
			guard let start else { return }

			try? await Task.sleep(for: .seconds(Motion.revealSpring.settlingDuration))

			if self.start == start {
				self.start = nil
			}
		}
	}

	private func fraction(at date: Date) -> CGFloat {
		guard let start else { return target }

		let time = max(date.timeIntervalSince(start), 0)

		return origin + (target - origin) * Motion.revealSpring.value(target: 1, time: time)
	}
}

private struct RevealTransition: ViewModifier {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content.transition(reduceMotion ? .opacity : .modifier(active: Reveal(fraction: 0), identity: Reveal(fraction: 1)))
	}
}

/// Shows the top `fraction` of the content's height. The clip is on the content itself rather than on the layout's
/// bounds: a view being removed keeps its last layout while its transition runs, but its clip still animates.
private struct Reveal: ViewModifier {
	let fraction: CGFloat

	func body(content: Content) -> some View {
		RevealLayout(fraction: fraction) {
			content
				.clipShape(RevealClip(fraction: fraction))
		}
	}
}

/// Takes `fraction` of its content's height and pins the content to the top at its full height.
private struct RevealLayout: Layout {
	var fraction: CGFloat

	var animatableData: CGFloat {
		get { fraction }
		set { fraction = newValue }
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))

		return CGSize(width: size.width, height: size.height * fraction)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
	}
}

/// Far enough to hold anything drawn outside a clip's bounds.
private let clipOverflow: CGFloat = 4096

/// The top `fraction` of the bounds, open at the top and sides so that only the bottom edge cuts: shadows and focus
/// rings that reach past the sides stay whole. Fully revealed, it does not clip at all.
private struct RevealClip: Shape {
	var fraction: CGFloat

	var animatableData: CGFloat {
		get { fraction }
		set { fraction = newValue }
	}

	func path(in rect: CGRect) -> Path {
		let height = fraction < 1 ? rect.height * fraction : rect.height + clipOverflow

		return Path(CGRect(x: rect.minX - clipOverflow, y: rect.minY - clipOverflow, width: rect.width + clipOverflow * 2, height: height + clipOverflow))
	}
}

/// The bounds, open at the top and sides so that only the bottom edge cuts.
private struct BottomEdgeClip: Shape {
	func path(in rect: CGRect) -> Path {
		Path(CGRect(x: rect.minX - clipOverflow, y: rect.minY - clipOverflow, width: rect.width + clipOverflow * 2, height: rect.height + clipOverflow))
	}
}
