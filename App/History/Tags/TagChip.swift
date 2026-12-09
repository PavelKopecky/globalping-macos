import SwiftUI

/// A user's tag: its colour's dot and its name in a capsule. In a list it is small on the neutral wash; on the page,
/// beside a run's notes, it is a card-coloured pill with a hairline.
struct TagChip: View {
	enum Size {
		/// In a list's row.
		case small
		/// On the page, in a run's annotations.
		case regular
	}

	let tag: String
	var size = Size.small

	@Environment(\.gpTagColors) private var colors

	init(_ tag: String, size: Size = .small) {
		self.tag = tag
		self.size = size
	}

	var body: some View {
		HStack(spacing: size == .small ? 5 : Spacing.iconGap) {
			TagDot(color: colors[tag] ?? .slate, size: size == .small ? 6 : 8)

			Text(tag)
				.font(size == .small ? .gpColumnHeader : .gpCaption)
				.foregroundStyle(size == .small ? .gpTextSecondary : .gpTextPrimary)
				.lineLimit(1)
		}
		.padding(.leading, size == .small ? 6 : 8)
		.padding(.trailing, size == .small ? 7 : 9)
		.frame(height: size == .small ? 18 : AnnotationMetrics.rowHeight)
		.background {
			if size == .small {
				Capsule().fill(.gpWash)
			} else {
				Capsule().fill(.gpCard).overlay { Capsule().strokeBorder(.gpCardBorder) }
			}
		}
		.fixedSize()
		.accessibilityElement(children: .combine)
	}
}
