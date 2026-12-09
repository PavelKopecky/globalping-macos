import SwiftUI

/// A 6 pt bar on a full-width track: a span between two shares of the track's width. It draws with shapes only, so
/// it is cheap enough for table rows.
struct RangeBar<Fill: ShapeStyle>: View {
	/// The span's ends, from 0 at the track's leading edge to 1 at its trailing edge.
	let start: Double
	let end: Double
	let fill: Fill

	static var height: CGFloat { 6 }

	var body: some View {
		Capsule()
			.fill(.gpBarTrack)
			.overlay {
				BarSpan(start: start, end: end)
					.fill(fill)
			}
			.frame(height: Self.height)
			.accessibilityHidden(true)
	}
}

/// A part of a bar's track between two shares of its width: a capsule, or a plain rectangle for segments that
/// touch. It is at least `minimumWidth` wide and stays inside the track.
struct BarSpan: Shape {
	let start: Double
	let end: Double
	/// By default as wide as the track is tall, so a tiny span is still a dot.
	var minimumWidth: CGFloat?
	var isRound = true

	func path(in rect: CGRect) -> Path {
		let clampedStart = min(max(start, 0), 1)
		let clampedEnd = min(max(end, clampedStart), 1)
		let width = max(rect.width * (clampedEnd - clampedStart), minimumWidth ?? rect.height)
		let x = min(max(rect.minX + rect.width * (clampedStart + clampedEnd) / 2 - width / 2, rect.minX), rect.maxX - width)
		let span = CGRect(x: x, y: rect.minY, width: width, height: rect.height)

		return isRound ? Path(roundedRect: span, cornerRadius: rect.height / 2) : Path(span)
	}
}

#Preview("Range bars") {
	VStack(spacing: Spacing.large) {
		RangeBar(start: 0, end: 0.7, fill: .gpBrand)
		RangeBar(start: 0.2, end: 0.45, fill: .gpBrand)
		RangeBar(start: 0.5, end: 0.5, fill: .gpBrand)
	}
	.padding(Spacing.xLarge)
	.frame(width: 320)
	.gpCard()
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
