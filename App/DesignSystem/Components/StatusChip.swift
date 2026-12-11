import SwiftUI

/// The state of a run, or of something checked, as a small neutral chip: only its glyph carries colour. A pulsing
/// teal dot while live, a muted check when done, a muted pause sign when paused, and red for a problem. Changes of
/// state cross-fade.
struct StatusChip: View {
	enum Kind: Hashable {
		case live
		case done
		case paused
		case problem
	}

	let title: String
	let kind: Kind

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	init(_ title: String, kind: Kind) {
		self.title = title
		self.kind = kind
	}

	var body: some View {
		HStack(spacing: Spacing.iconGap) {
			glyph
				.frame(width: 12, height: 12)
				.accessibilityHidden(true)

			Text(title)
				.font(.system(size: 12, weight: .medium))
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
				// Counts roll as probes finish, as the stat strip's figures do. Other words cross-fade: rolling
				// "Starting" into "0 of 10 probes" would morph unrelated letters into each other.
				.gpNumericTransition()
				.id(title.filter { !$0.isNumber })
				.transition(.opacity)
		}
		.padding(.leading, 7)
		.padding(.trailing, 9)
		.frame(height: 22)
		.background(.gpWash, in: .capsule)
		.fixedSize()
		.gpAnimation(Motion.state, value: kind)
		.gpAnimation(Motion.state, value: title)
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private var glyph: some View {
		switch kind {
			case .live:
				Image(systemName: "circle.fill")
					.font(.system(size: 8))
					.foregroundStyle(.gpBrand)
					.symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
					.transition(.opacity)
			case .done:
				Image(systemName: "checkmark.circle.fill")
					.font(.system(size: 12))
					.foregroundStyle(.gpTextTertiary)
					.transition(.opacity)
			case .paused:
				Image(systemName: "pause.circle.fill")
					.font(.system(size: 12))
					.foregroundStyle(.gpTextTertiary)
					.transition(.opacity)
			case .problem:
				Image(systemName: "exclamationmark.circle.fill")
					.font(.system(size: 12))
					.foregroundStyle(.gpFailure)
					.transition(.opacity)
		}
	}
}

#Preview("Status chips") {
	HStack(spacing: Spacing.small) {
		StatusChip("3 of 12 probes", kind: .live)
		StatusChip("Finished", kind: .done)
		StatusChip("10 of 12 succeeded", kind: .problem)
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
