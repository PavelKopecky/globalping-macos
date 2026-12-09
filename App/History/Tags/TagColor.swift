import SwiftData
import SwiftUI

/// The colour of a tag's dot, in the order the swatches show them and new tags take them.
enum TagColor: String, CaseIterable, Identifiable {
	case teal
	case blue
	case violet
	case pink
	case amber
	case red
	case slate

	var id: Self { self }

	var title: String {
		rawValue.capitalized
	}

	var color: Color {
		switch self {
			case .teal: .gpTagTeal
			case .blue: .gpTagBlue
			case .violet: .gpTagViolet
			case .pink: .gpTagPink
			case .amber: .gpTagAmber
			case .red: .gpTagRed
			case .slate: .gpTagSlate
		}
	}
}

extension RecordTag {
	/// The colour of its dot; slate for a value this version does not know.
	var color: TagColor {
		get { TagColor(rawValue: colorRawValue) ?? .slate }
		set { colorRawValue = newValue.rawValue }
	}
}

extension EnvironmentValues {
	/// The colour of every tag by name, for the chips. Set with `gpProvidesTagColors()`.
	@Entry var gpTagColors: [String: TagColor] = [:]
}

extension View {
	/// Gives the views inside the tags' colours, kept in step with the store. Apply it once per window, inside the
	/// model container.
	func gpProvidesTagColors() -> some View {
		modifier(TagColorsProvider())
	}
}

private struct TagColorsProvider: ViewModifier {
	@Query private var tags: [RecordTag]

	func body(content: Content) -> some View {
		content.environment(\.gpTagColors, Dictionary(tags.map { ($0.name, $0.color) }) { first, _ in first })
	}
}

/// The dot before a tag's name.
struct TagDot: View {
	let color: TagColor
	var size: CGFloat = 8

	var body: some View {
		Circle()
			.fill(color.color)
			.frame(width: size, height: size)
			.accessibilityHidden(true)
	}
}

/// The swatches a tag's colour is chosen from.
struct TagColorSwatches: View {
	@Binding var selection: TagColor

	var body: some View {
		HStack(spacing: Spacing.small) {
			ForEach(TagColor.allCases) { color in
				Button(color.title) {
					selection = color
				}
				.buttonStyle(SwatchButtonStyle(color: color, isSelected: color == selection))
				.accessibilityLabel(color.title)
				.accessibilityAddTraits(color == selection ? .isSelected : [])
				.help(color.title)
			}
		}
	}
}

private struct SwatchButtonStyle: ButtonStyle {
	let color: TagColor
	let isSelected: Bool

	func makeBody(configuration: Configuration) -> some View {
		Circle()
			.fill(color.color)
			.frame(width: 16, height: 16)
			// The chosen swatch wears a ring of its own colour, a gap away.
			.padding(3)
			.overlay {
				Circle().strokeBorder(color.color, lineWidth: 1.5).opacity(isSelected ? 1 : 0)
			}
			.contentShape(.circle)
	}
}
