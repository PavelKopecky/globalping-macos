import SwiftUI

extension View {
	/// While `isLoading`, shows the view as placeholder shapes with a soft light sweeping across them, and hides it
	/// from accessibility (pair it with a loading label or value where the context needs one). The sweep stops
	/// as soon as loading ends or the view disappears, and is left out with Reduce Motion.
	///
	/// When loading ends, the placeholder cross-fades into the content (under the current animation). Apply it to
	/// the content inside a surface, not to the surface itself, so cards stay solid.
	func gpSkeleton(_ isLoading: Bool) -> some View {
		modifier(Skeleton(isLoading: isLoading))
	}
}

/// A still placeholder for one value of a table row that is loading: a short capsule in the bar track's colour. Rows
/// use it instead of `gpSkeleton(_:)`, whose sweep would run a timeline in every row of a long list.
struct SkeletonBlock: View {
	var width: CGFloat = 32

	var body: some View {
		Capsule()
			.fill(.gpBarTrack)
			.frame(width: width, height: 8)
			.accessibilityHidden(true)
	}
}

private struct Skeleton: ViewModifier {
	let isLoading: Bool

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		// Only the placeholder is masked, so loaded content is never clipped.
		if isLoading {
			content
				.redacted(reason: .placeholder)
				.mask {
					if reduceMotion {
						Rectangle()
					} else {
						Shimmer()
					}
				}
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		} else {
			content
		}
	}
}

/// An opacity mask with a bright band sweeping from leading to trailing.
private struct Shimmer: View {
	private static let period = 1.6
	/// The opacity outside the band.
	private static let dimming = 0.45

	var body: some View {
		TimelineView(.animation) { timeline in
			let progress = timeline.date.timeIntervalSinceReferenceDate
				.truncatingRemainder(dividingBy: Self.period) / Self.period
			// The band's centre travels from half a width before the leading edge to half a width past the trailing one.
			let center = progress * 2 - 0.5

			// Only the alpha of a mask matters, so the colour is irrelevant.
			LinearGradient(
				colors: [.black.opacity(Self.dimming), .black, .black.opacity(Self.dimming)],
				startPoint: UnitPoint(x: center - 0.5, y: 0.5),
				endPoint: UnitPoint(x: center + 0.5, y: 0.5)
			)
		}
	}
}

#Preview("Skeleton") {
	VStack(alignment: .leading, spacing: Spacing.small) {
		Text("Frankfurt, Germany · Hetzner Online")
			.font(.gpBody)
		Text("64 bytes from 104.16.85.20: icmp_seq=1 ttl=59 time=24.2 ms")
			.font(.gpRawOutput)
	}
	.foregroundStyle(.gpTextPrimary)
	.gpSkeleton(true)
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
