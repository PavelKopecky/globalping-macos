import SwiftUI

/// A row of mutually exclusive options on a grey track, the chosen one on a pill: white inside a hairline, as on the
/// website, or a lighter slate in dark mode, with its icon in brand teal. Used instead of the system's segmented picker, whose
/// accent-filled selection is too loud here. Its height follows the control size, like buttons and fields; the
/// extra large size is for a screen's main switch, with a roomier track.
struct SegmentedControl<Value: Hashable>: View {
	struct Option: Identifiable {
		let value: Value
		let title: String
		var systemImage: String?
		/// What the option means, shown as its tooltip.
		var help: String?

		var id: Value { value }
	}

	let title: String
	@Binding var selection: Value
	let options: [Option]

	@Environment(\.controlSize) private var controlSize

	var body: some View {
		let isProminent = controlSize == .extraLarge
		let inset: CGFloat = isProminent ? 3 : 2
		let height = ControlMetrics.height(for: controlSize) + (isProminent ? 4 : 0)
		let cornerRadius = CornerRadius.control + (isProminent ? 2 : 0)
		let shape = RoundedRectangle(cornerRadius: cornerRadius)

		HStack(spacing: Spacing.xxSmall) {
			ForEach(options) { option in
				Segment(
					option: option,
					isSelected: option.value == selection,
					height: height - inset * 2,
					font: ControlMetrics.labelFont(for: controlSize),
					horizontalPadding: isProminent ? 14 : ControlMetrics.horizontalPadding(for: controlSize)
				) {
					selection = option.value
				}
				.anchorPreference(key: SegmentBounds.self, value: .bounds) { [AnyHashable(option.value): $0] }
			}
		}
		// One pill for the whole control, which slides to the chosen segment's frame. A pill per segment would fade
		// out in one place while fading in at the other, leaving a ghost of both mid-way. The frames come from the
		// same layout as the segments, so a control that appears, as in a section that opens, shows its pill in place
		// rather than shrinking it from the whole control, as a matched geometry effect did.
		.backgroundPreferenceValue(SegmentBounds.self) { bounds in
			GeometryReader { proxy in
				if let anchor = bounds[AnyHashable(selection)] {
					let frame = proxy[anchor]

					SelectionPill(cornerRadius: cornerRadius - inset)
						.frame(width: frame.width, height: frame.height)
						.offset(x: frame.minX, y: frame.minY)
				}
			}
		}
		// Only the selection slides; whatever else the choice changes updates at once.
		.gpAnimation(Motion.selection, value: selection)
		.padding(inset)
		.background(.gpTrackFill, in: shape)
		.fixedSize()
		.accessibilityElement(children: .contain)
		.accessibilityLabel(title)
	}
}

/// Every segment's bounds, by its option's value.
private struct SegmentBounds: PreferenceKey {
	static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }

	static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) {
		value.merge(nextValue()) { $1 }
	}
}

/// The chosen segment's pill: white inside a card's hairline, or a lighter slate in dark mode.
private struct SelectionPill: View {
	let cornerRadius: CGFloat

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: cornerRadius)

		shape
			.fill(.gpSelectedFill)
			.overlay { shape.strokeBorder(.gpCardBorder) }
	}
}

private struct Segment<Value: Hashable>: View {
	let option: SegmentedControl<Value>.Option
	let isSelected: Bool
	let height: CGFloat
	let font: Font
	let horizontalPadding: CGFloat
	let action: () -> Void

	@State private var isHovered = false
	@Environment(\.isEnabled) private var isEnabled

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.iconGap) {
				if let systemImage = option.systemImage {
					Image(systemName: systemImage)
						.foregroundStyle(isSelected ? .gpBrand : .gpTextSecondary)
						.accessibilityHidden(true)
				}

				Text(option.title)
					.foregroundStyle(isSelected || isHovered ? .gpTextPrimary : .gpTextSecondary)
			}
			.font(font)
			.lineLimit(1)
			.padding(.horizontal, horizontalPadding)
			.frame(height: height)
			.contentShape(.rect)
		}
		.gpRowButtonStyle()
		.opacity(isEnabled ? 1 : ControlMetrics.disabledOpacity)
		.gpHover($isHovered, isEnabled: isEnabled && !isSelected)
		.help(option.help ?? "")
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

#Preview("Segmented control") {
	@Previewable @State var selection = "ping"

	VStack(alignment: .leading, spacing: Spacing.large) {
		SegmentedControl(title: "Type", selection: $selection, options: [
			.init(value: "ping", title: "Ping", systemImage: "dot.radiowaves.left.and.right"),
			.init(value: "dns", title: "DNS", systemImage: "server.rack"),
			.init(value: "http", title: "HTTP", systemImage: "globe"),
		])
		.controlSize(.extraLarge)

		SegmentedControl(title: "Show", selection: $selection, options: [
			.init(value: "ping", title: "Table"),
			.init(value: "dns", title: "Raw"),
		])
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
