import SwiftUI

/// The brief welcome the main window plays when it first appears after the app was launched by the user: the sidebar
/// logo turns into place and its letters fade in, then the window's content arrives in reading order. Nothing covers
/// the window and nothing waits on it: every view is in place and live from the first frame, and the content is
/// readable after about half a second. With Reduce Motion everything fades in together.
///
/// The window hides its parts while `isOpeningPending` is set in the environment and reveals them when it clears;
/// each part arrives at its `OpeningStep` with `gpOpeningArrival(_:)`.
enum OpeningStep {
	case sidebar
	/// The page as a whole, for the screens that don't stage their own parts.
	case page
	case pageHeader
	/// The first card under the header, such as the composer.
	case firstCard
	/// The card below it, such as the recent runs.
	case secondCard
	/// A row of the second card, by its position.
	case row(Int)

	/// When the part starts arriving, after the logo's mark has started turning in.
	var delay: Double {
		switch self {
			case .sidebar: 0.18
			case .page, .pageHeader: 0.24
			case .firstCard: 0.28
			case .secondCard: 0.32
			case .row(let index): 0.36 + 0.03 * Double(index)
		}
	}
}

/// How the opening moves.
enum OpeningMotion {
	/// How far content rises as it arrives.
	static let rise: CGFloat = 6
	/// The fade that replaces the whole opening with Reduce Motion.
	static let reducedFade = Animation.easeOut(duration: 0.25)
	/// How long a letter of the wordmark takes to fade in.
	static let letterFade = 0.2
	/// When the first letter starts, after the mark, and how far apart the letters start.
	static let firstLetterDelay = 0.08
	static let letterStep = 0.018
}

extension EnvironmentValues {
	/// Whether the main window still holds its parts back for the opening animation.
	@Entry var isOpeningPending = false
}

extension View {
	/// Holds the view back while the opening is pending and brings it in at `step` once it starts: it fades in and
	/// rises into place with `Motion.content`. `nil` leaves the view as it is, for a part whose own parts arrive.
	func gpOpeningArrival(_ step: OpeningStep?) -> some View {
		modifier(OpeningArrival(step: step))
	}
}

private struct OpeningArrival: ViewModifier {
	let step: OpeningStep?

	@Environment(\.isOpeningPending) private var isPending
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		if let step {
			content
				.opacity(isPending ? 0 : 1)
				.offset(y: isPending && !reduceMotion ? OpeningMotion.rise : 0)
				.animation(reduceMotion ? OpeningMotion.reducedFade : Motion.content.delay(step.delay), value: isPending)
		} else {
			content
		}
	}
}

/// The Globalping logo, whose mark turns into place and whose letters fade in one after another while the opening
/// plays. It is drawn from the logo asset twice, once cut to the mark and once to the wordmark's letters, which sit
/// apart from each other, so at rest it looks exactly like the asset.
struct OpeningLogo: View {
	let height: CGFloat

	@Environment(\.isOpeningPending) private var isPending
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// The logo's drawing, in the units of its 178 × 36 artwork: where the mark ends, and where each letter of
	/// "Globalping" starts and the last one ends, halfway across the gaps between them.
	private enum Artwork {
		static let size = CGSize(width: 178, height: 36)
		static let markCentre = UnitPoint(x: 18 / 178, y: 0.5)
		static let letterEdges: [CGFloat] = [40, 62.7, 69.6, 85.9, 101.2, 116.4, 123.2, 139.2, 146.2, 161.5, 178]
	}

	var body: some View {
		let scale = height / Artwork.size.height
		let width = Artwork.size.width * scale

		ZStack(alignment: .leading) {
			mark(width: width, scale: scale)
			wordmark(width: width, scale: scale)
		}
		.frame(width: width, height: height)
	}

	private func logo(width: CGFloat) -> some View {
		Image("Logo")
			.resizable()
			.frame(width: width, height: height)
	}

	/// The mark turns and grows into place with `Motion.reveal` while it fades in quickly.
	private func mark(width: CGFloat, scale: CGFloat) -> some View {
		let turns = isPending && !reduceMotion

		return logo(width: width)
			.mask(alignment: .leading) {
				Rectangle()
					.frame(width: Artwork.letterEdges[0] * scale)
			}
			.scaleEffect(turns ? 0.85 : 1, anchor: Artwork.markCentre)
			.rotationEffect(.degrees(turns ? -25 : 0), anchor: Artwork.markCentre)
			.gpAnimation(Motion.reveal, value: isPending)
			.opacity(isPending ? 0 : 1)
			.animation(reduceMotion ? OpeningMotion.reducedFade : .easeOut(duration: OpeningMotion.letterFade), value: isPending)
	}

	/// Each letter fades in on its own, a little after the one before it.
	private func wordmark(width: CGFloat, scale: CGFloat) -> some View {
		let edges = Artwork.letterEdges

		return logo(width: width)
			.mask(alignment: .leading) {
				ZStack(alignment: .leading) {
					ForEach(edges.indices.dropLast(), id: \.self) { index in
						let delay = OpeningMotion.firstLetterDelay + OpeningMotion.letterStep * Double(index)

						Rectangle()
							.frame(width: (edges[index + 1] - edges[index]) * scale)
							.offset(x: edges[index] * scale)
							.opacity(isPending ? 0 : 1)
							.animation(
								reduceMotion ? OpeningMotion.reducedFade : .easeOut(duration: OpeningMotion.letterFade).delay(delay),
								value: isPending
							)
					}
				}
				.frame(width: width, alignment: .leading)
			}
	}
}
