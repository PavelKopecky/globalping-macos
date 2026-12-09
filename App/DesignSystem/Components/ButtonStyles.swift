import SwiftUI

extension View {
	/// The screen's main action: a solid neutral fill, navy or near-white, as tall and as rounded as the fields
	/// beside it. `minWidth` keeps a short title from making a narrow button. Two halves of a split button square
	/// the edges where they meet with `squaredEdge`; with `iconOnly` a half shows only its icon.
	func gpPrimaryButtonStyle(minWidth: CGFloat? = nil, squaredEdge: HorizontalEdge? = nil, iconOnly: Bool = false) -> some View {
		buttonStyle(ControlButtonStyle(kind: .primary, minWidth: minWidth, isIconOnly: iconOnly, squaredEdge: squaredEdge))
	}

	/// An action that deserves an outline, such as running again or stopping.
	func gpSecondaryButtonStyle() -> some View {
		buttonStyle(ControlButtonStyle(kind: .secondary))
	}

	/// A quiet action without an outline, in secondary text, washed while hovered: copying, opening elsewhere,
	/// disclosing more. With `iconOnly` it is a square that shows only the label's icon.
	func gpGhostButtonStyle(iconOnly: Bool = false) -> some View {
		buttonStyle(ControlButtonStyle(kind: .ghost, isIconOnly: iconOnly))
	}

	/// A bare icon inside a field or beside a tag, such as a number field's chevrons or a clear or remove cross: secondary
	/// text that brightens to primary under the pointer, without a fill, and fades while disabled. It shows only the
	/// label's icon, its title staying as the accessibility label; `width` and `height` set the box around the icon that
	/// answers the pointer.
	func gpIconButtonStyle(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
		buttonStyle(IconButtonStyle(width: width, height: height))
	}

	/// A row, suggestion or segment that answers the pointer and the click with a highlight of its own. Its label stays
	/// as it is: the plain style would dim it while pressed, a flicker on every click.
	func gpRowButtonStyle() -> some View {
		buttonStyle(RowButtonStyle())
	}
}

/// The three sizes of controls, chosen with `controlSize(_:)`, so fields, buttons, menus and segmented controls
/// line up: large (36 pt) for a form and its main action, regular (32 pt) for every other control, and small (28 pt)
/// only for actions inside a row or banner. Nothing is smaller.
enum ControlMetrics {
	/// How far a disabled control fades: buttons, segments and the parts of fields alike, so a disabled control reads
	/// the same wherever it is.
	static let disabledOpacity: Double = 0.4

	static func height(for size: ControlSize) -> CGFloat {
		switch size {
			case .large, .extraLarge: 36
			case .small, .mini: 28
			default: 32
		}
	}

	static func horizontalPadding(for size: ControlSize) -> CGFloat {
		height(for: size) == 28 ? Spacing.small : Spacing.medium
	}

	/// The text of buttons and segments.
	static func labelFont(for size: ControlSize) -> Font {
		switch height(for: size) {
			case 36: .system(size: 14, weight: .medium)
			case 28: .system(size: 12, weight: .medium)
			default: .gpBodyMedium
		}
	}

	/// The text of fields and menus, which hold values rather than name actions.
	static func valueFont(for size: ControlSize) -> Font {
		.system(size: valueFontSize(for: size))
	}

	static func valueFontSize(for size: ControlSize) -> CGFloat {
		switch height(for: size) {
			case 36: 14
			case 28: 12
			default: 13
		}
	}
}

private struct ControlButtonStyle: ButtonStyle {
	enum Kind {
		case primary
		case secondary
		case ghost
	}

	let kind: Kind
	var minWidth: CGFloat?
	var isIconOnly = false
	var squaredEdge: HorizontalEdge?

	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.controlSize) private var controlSize
	@State private var isHovered = false

	func makeBody(configuration: Configuration) -> some View {
		let leading = squaredEdge == .leading ? 0 : CornerRadius.control
		let trailing = squaredEdge == .trailing ? 0 : CornerRadius.control
		let shape = UnevenRoundedRectangle(topLeadingRadius: leading, bottomLeadingRadius: leading, bottomTrailingRadius: trailing, topTrailingRadius: trailing)
		let height = ControlMetrics.height(for: controlSize)
		let padding = isIconOnly ? 0 : ControlMetrics.horizontalPadding(for: controlSize) + (kind == .primary ? 6 : 0)

		configuration.label
			.labelStyle(ControlLabelStyle(isIconOnly: isIconOnly))
			.font(kind == .primary ? ControlMetrics.labelFont(for: controlSize).weight(.semibold) : ControlMetrics.labelFont(for: controlSize))
			.foregroundStyle(foreground)
			.lineLimit(1)
			.padding(.horizontal, padding)
			.frame(minWidth: isIconOnly ? minWidth ?? height : minWidth, minHeight: height)
			.background {
				background(shape, isPressed: configuration.isPressed)
			}
			.contentShape(shape)
			.opacity(isEnabled ? 1 : ControlMetrics.disabledOpacity)
			.fixedSize()
			.gpHover($isHovered, isEnabled: isEnabled)
	}

	private var foreground: Color {
		switch kind {
			case .primary: .gpOnPrimary
			case .secondary: .gpTextPrimary
			case .ghost: isHovered ? .gpTextPrimary : .gpTextSecondary
		}
	}

	@ViewBuilder
	private func background(_ shape: UnevenRoundedRectangle, isPressed: Bool) -> some View {
		switch kind {
			case .primary:
				// Under the pointer the fill moves towards its text colour: a lighter navy, or a greyer white in dark
				// mode, as the website's dark button lightens. Pressing moves it further.
				shape
					.fill(.gpPrimaryFill)
					.overlay {
						shape.fill(.gpOnPrimary.opacity(isPressed ? 0.26 : isHovered ? 0.16 : 0))
					}
			case .secondary:
				shape
					.fill(isPressed ? Color.gpWash : isHovered ? .gpHover : .clear)
					.overlay { shape.strokeBorder(isHovered ? Color.gpControlBorderHover : .gpControlBorder) }
			case .ghost:
				shape
					.fill(isPressed ? Color.gpWash : isHovered ? .gpHover : .clear)
		}
	}
}

private struct IconButtonStyle: ButtonStyle {
	let width: CGFloat?
	let height: CGFloat?

	@Environment(\.isEnabled) private var isEnabled
	@State private var isHovered = false

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.labelStyle(.iconOnly)
			.foregroundStyle(isHovered ? .gpTextPrimary : .gpTextSecondary)
			.opacity(isEnabled ? 1 : ControlMetrics.disabledOpacity)
			.frame(width: width, height: height)
			.contentShape(.rect)
			.gpHover($isHovered, isEnabled: isEnabled)
	}
}

private struct RowButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
	}
}

/// A control's icon and title: the icon a point larger than the text, 6 pt before it. Without the title, the icon
/// still carries it as its accessibility label.
private struct ControlLabelStyle: LabelStyle {
	let isIconOnly: Bool

	func makeBody(configuration: Configuration) -> some View {
		if isIconOnly {
			configuration.icon
				.imageScale(.medium)
				.accessibilityLabel { _ in configuration.title }
		} else {
			HStack(spacing: Spacing.iconGap) {
				configuration.icon
					.imageScale(.medium)

				configuration.title
			}
		}
	}
}

#Preview("Buttons") {
	VStack(alignment: .leading, spacing: Spacing.large) {
		ForEach([ControlSize.large, .regular, .small], id: \.self) { size in
			HStack(spacing: Spacing.medium) {
				Button("Run", systemImage: "play.fill") {}
					.gpPrimaryButtonStyle(minWidth: 104)

				Button("Run Again", systemImage: "arrow.clockwise") {}
					.gpSecondaryButtonStyle()

				Button("Copy Output", systemImage: "doc.on.doc") {}
					.gpGhostButtonStyle()

				Button("Disabled") {}
					.gpSecondaryButtonStyle()
					.disabled(true)
			}
			.controlSize(size)
		}
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
