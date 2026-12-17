import SwiftUI

/// A labelled control in a form: a caption above the control and a slot below it for the message of an invalid
/// value. The slot is always there, so a message never moves the rows around; rows of fields stack with
/// `FormFieldMetrics.rowSpacing` between them. Without a title the caption's space stays, so a button or checkbox lines up
/// with the fields beside it. Text fields inside go on a well with `gpFieldWell(isInvalid:)`. VoiceOver reads the
/// message as part of the control's label (`gpFieldLabel(_:message:)`).
struct FormField<Content: View>: View {
	var title: String?
	/// An error to show below the control, on one line; its tooltip has it in full.
	var message: String?
	@ViewBuilder var content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(title ?? " ")
				.font(.gpFieldLabel)
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
				.frame(height: FormFieldMetrics.labelHeight)
				.padding(.bottom, FormFieldMetrics.labelSpacing)
				.accessibilityHidden(true)

			if let title {
				content
					.gpFieldLabel(title, message: message)
			} else {
				content
			}

			// The message may be wider than a narrow field; it never changes the field's size.
			Color.clear
				.frame(width: 0, height: FormFieldMetrics.messageSlotHeight)
				.overlay(alignment: .topLeading) {
					if let message {
						FieldMessage(message: message)
							.padding(.top, FormFieldMetrics.messageSpacing)
							.transition(.opacity)
					}
				}
		}
		.gpAnimation(Motion.state, value: message)
	}
}

/// An error below a control, on one line; its tooltip has it in full. VoiceOver reads it with the control instead,
/// which `gpFieldLabel(_:message:)` labels with it.
struct FieldMessage: View {
	let message: String

	/// The message after the name of the field it belongs to, as VoiceOver reads it.
	nonisolated static func spokenText(_ message: String, of title: String) -> String {
		"\(title): \(message)"
	}

	var body: some View {
		HStack(spacing: Spacing.xSmall) {
			FailureDot()

			Text(message)
				.font(.gpSubLabel)
				.foregroundStyle(.gpFailure)
				.lineLimit(1)
		}
		.fixedSize()
		.help(message)
		.accessibilityHidden(true)
	}
}

extension View {
	/// Names a form control for VoiceOver, followed by the message of its invalid value, if any, so that moving to the
	/// control reads the problem.
	func gpFieldLabel(_ title: String, message: String?) -> some View {
		accessibilityLabel(message.map { FieldMessage.spokenText($0, of: title) } ?? title)
	}
}

/// The fixed parts of a `FormField`, for laying out forms.
enum FormFieldMetrics {
	static let labelHeight: CGFloat = 15
	static let labelSpacing: CGFloat = 6
	/// The message's line with the room above it.
	static let messageSlotHeight: CGFloat = messageSpacing + 13
	/// Between a control and its message.
	static let messageSpacing: CGFloat = 6
	/// Between rows of form fields, after the message slot: a message keeps this clear of the next row's labels.
	static let rowSpacing: CGFloat = 10
}

/// The small red dot that marks a problem beside a label or message, so the text itself can stay neutral.
struct FailureDot: View {
	var body: some View {
		Circle()
			.fill(.gpFailure)
			.frame(width: 6, height: 6)
			.accessibilityHidden(true)
	}
}

/// The small grey dot beside the note of a probe that was offline, which is no failure of the test.
struct OfflineDot: View {
	var body: some View {
		Circle()
			.fill(.gpStatusUnavailable)
			.frame(width: 6, height: 6)
			.accessibilityHidden(true)
	}
}

extension View {
	/// The well of a text field: the field fill with an outline that turns brand teal while the field has focus, and
	/// red while its value is invalid. Its height follows the control size. Apply it to a SwiftUI text field, whose
	/// focus it follows itself.
	func gpFieldWell(isInvalid: Bool = false) -> some View {
		modifier(FieldWell(externalFocus: nil, isInvalid: isInvalid))
	}

	/// The well for a text control whose focus SwiftUI cannot see, such as a wrapped AppKit field.
	func gpFieldWell(isFocused: Bool, isInvalid: Bool = false) -> some View {
		modifier(FieldWell(externalFocus: isFocused, isInvalid: isInvalid))
	}
}

private struct FieldWell: ViewModifier {
	/// The focus reported by the caller, or `nil` to follow SwiftUI focus.
	let externalFocus: Bool?
	let isInvalid: Bool

	@FocusState private var hasFocus: Bool
	@State private var isHovered = false
	@Environment(\.controlSize) private var controlSize

	private var isFocused: Bool {
		externalFocus ?? hasFocus
	}

	func body(content: Content) -> some View {
		let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

		content
			.focused($hasFocus)
			.textFieldStyle(.plain)
			.font(ControlMetrics.valueFont(for: controlSize))
			.padding(.horizontal, ControlMetrics.horizontalPadding(for: controlSize))
			.frame(minHeight: ControlMetrics.height(for: controlSize))
			.background { shape.fill(.gpFieldFill) }
			.overlay {
				shape.strokeBorder(strokeColor, lineWidth: isFocused || isInvalid ? 1.5 : 1)
			}
			.gpHover($isHovered)
			.gpAnimation(Motion.state, value: isFocused)
			.gpAnimation(Motion.state, value: isInvalid)
	}

	private var strokeColor: Color {
		if isInvalid {
			.gpFailure
		} else if isFocused {
			.gpBrand
		} else if isHovered {
			.gpControlBorderHover
		} else {
			.gpControlBorder
		}
	}
}

#Preview("Form fields") {
	@Previewable @State var text = "cdn.jsdelivr.net"

	VStack(alignment: .leading, spacing: FormFieldMetrics.rowSpacing) {
		FormField(title: "Target") {
			TextField("Hostname or IP address", text: $text)
				.gpFieldWell()
		}

		FormField(title: "Location", message: "No probes match “Atlantis”.") {
			TextField("World", text: .constant("Atlantis"))
				.gpFieldWell(isInvalid: true)
		}
	}
	.controlSize(.large)
	.padding(Spacing.xLarge)
	.frame(width: 360)
	.background { Color.gpPage }
}
