import SwiftUI

/// A whole number in a field well, typed or stepped with the chevrons at its trailing edge. Holding a chevron
/// keeps stepping. The chevrons keep to `range`, but a typed number is taken as it is, so the caller validates it.
struct NumberField: View {
	let title: String
	@Binding var value: Int
	let range: ClosedRange<Int>
	/// Why the value is invalid; the well turns red, and the text field's VoiceOver label carries it, since the field
	/// is what takes focus inside the group.
	var message: String?
	var width: CGFloat = 88

	/// What is typed. A whole number goes to `value` as it is typed, so an action clicked straight after typing, such
	/// as Run, sees it; a formatted field would only take it when editing ends.
	@State private var text = ""
	@FocusState private var isEditing: Bool

	var body: some View {
		HStack(spacing: Spacing.xSmall) {
			TextField(title, text: $text)
				.labelsHidden()
				.monospacedDigit()
				.onChange(of: value, initial: true) {
					if Int(text) != value {
						text = String(value)
					}
				}
				.onChange(of: text) {
					if let number = Int(text) {
						value = number
					}
				}
				.focused($isEditing)
				// Return or leaving the field shows the number in use again, for text that isn't one.
				.onSubmit {
					text = String(value)
				}
				.onChange(of: isEditing) {
					if !isEditing {
						text = String(value)
					}
				}
				.gpFieldLabel(title, message: message)
				.accessibilityAdjustableAction { direction in
					if let stepped = stepped(direction) {
						value = stepped
					}
				}

			VStack(spacing: 0) {
				step("Increase \(title)", systemImage: "chevron.up", direction: .increment)
				step("Decrease \(title)", systemImage: "chevron.down", direction: .decrement)
			}
			.buttonRepeatBehavior(.enabled)
			// The chevrons sit closer to the edge than text does.
			.padding(.trailing, -Spacing.xSmall)
		}
		// A label for the field, such as a form field's, names the group, not each chevron.
		.accessibilityElement(children: .contain)
		.gpFieldWell(isInvalid: message != nil)
		.frame(width: width)
	}

	/// A chevron that steps the value. Its glyph sits towards the other chevron, so the pair reads as one stepper as
	/// in AppKit's, while each keeps its whole half of the field as its target.
	private func step(_ label: String, systemImage: String, direction: AccessibilityAdjustmentDirection) -> some View {
		let stepped = stepped(direction)

		return Button {
			if let stepped {
				value = stepped
			}
		} label: {
			Label(label, systemImage: systemImage)
				.padding(direction == .increment ? .top : .bottom, 7)
		}
		.font(.system(size: 10, weight: .semibold))
		.gpIconButtonStyle(width: 18, height: 16)
		// The chevron fades at the end of the range.
		.disabled(stepped == nil)
	}

	/// The value one step in `direction`, brought into the range, such as a typed number past it; `nil` at the end of
	/// the range. The value is compared with the range before stepping, so no typed number can overflow.
	private func stepped(_ direction: AccessibilityAdjustmentDirection) -> Int? {
		switch direction {
			case .increment: value < range.upperBound ? max(value + 1, range.lowerBound) : nil
			case .decrement: value > range.lowerBound ? min(value - 1, range.upperBound) : nil
			@unknown default: nil
		}
	}
}

/// A choice from a short list in a field well, so it lines up with the text fields around it. Its options open in
/// the app's dropdown, the chosen one checked.
struct MenuField<Value: Hashable>: View {
	struct Option: Identifiable {
		let value: Value
		let title: String

		var id: Value { value }
	}

	let title: String
	@Binding var selection: Value
	let options: [Option]
	var isInvalid = false

	@State private var isOpen = false
	@State private var width: CGFloat = 0

	var body: some View {
		Button {
			isOpen.toggle()
		} label: {
			HStack(spacing: Spacing.small) {
				Text(options.first { $0.value == selection }?.title ?? "")
					.foregroundStyle(.gpTextPrimary)

				Image(systemName: "chevron.up.chevron.down")
					.font(.system(size: 10, weight: .semibold))
					.foregroundStyle(.gpTextSecondary)
			}
			.gpFieldWell(isFocused: isOpen, isInvalid: isInvalid)
			.contentShape(.rect)
		}
		.gpRowButtonStyle()
		.fixedSize()
		.onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
		.gpDropdown(isPresented: $isOpen) {
			DropdownMenu(
				entries: options.map { option in
					.action(option.title, isOn: option.value == selection) { selection = option.value }
				},
				minWidth: width
			)
		}
		.accessibilityLabel(title)
		.accessibilityValue(options.first { $0.value == selection }?.title ?? "")
	}
}

extension MenuField where Value: RawRepresentable & CaseIterable, Value.RawValue == String, Value.AllCases: RandomAccessCollection {
	/// Options titled by their raw values.
	init(_ title: String, selection: Binding<Value>, isInvalid: Bool = false, label: (Value) -> String = \.rawValue) {
		self.init(title: title, selection: selection, options: Value.allCases.map { Option(value: $0, title: label($0)) }, isInvalid: isInvalid)
	}
}

extension ToggleStyle where Self == CheckboxFieldStyle {
	/// A 16 pt checkbox with a visible outline and its label, as tall as the fields beside it.
	static var gpCheckbox: CheckboxFieldStyle { CheckboxFieldStyle() }
}

/// A checkbox in the look of the fields: an outlined box that takes a brand teal outline and check when on.
struct CheckboxFieldStyle: ToggleStyle {
	func makeBody(configuration: Configuration) -> some View {
		Checkbox(configuration: configuration)
	}
}

/// A checkbox's box and label. The whole row answers the pointer: the box's outline strengthens as a field's does.
private struct Checkbox: View {
	let configuration: ToggleStyleConfiguration

	@State private var isHovered = false
	@Environment(\.controlSize) private var controlSize
	@Environment(\.isEnabled) private var isEnabled

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 4)

		Button {
			configuration.isOn.toggle()
		} label: {
			HStack(spacing: Spacing.small) {
				shape
					.fill(.gpFieldFill)
					.overlay { shape.strokeBorder(outline, lineWidth: configuration.isOn ? 1.5 : 1) }
					.overlay {
						if configuration.isOn {
							Image(systemName: "checkmark")
								.font(.system(size: 9, weight: .bold))
								.foregroundStyle(.gpBrand)
								.transition(.scale(scale: 0.5).combined(with: .opacity))
						}
					}
					.frame(width: 16, height: 16)
					.gpAnimation(Motion.selection, value: configuration.isOn)

				configuration.label
					.font(ControlMetrics.valueFont(for: controlSize))
					.foregroundStyle(.gpTextPrimary)
			}
			.opacity(isEnabled ? 1 : ControlMetrics.disabledOpacity)
			.frame(minHeight: ControlMetrics.height(for: controlSize))
			.contentShape(.rect)
		}
		.gpRowButtonStyle()
		.gpHover($isHovered, isEnabled: isEnabled)
		.accessibilityRepresentation {
			Toggle(isOn: configuration.$isOn) {
				configuration.label
			}
		}
	}

	private var outline: Color {
		if configuration.isOn {
			.gpBrand
		} else if isHovered {
			.gpControlBorderHover
		} else {
			.gpControlBorder
		}
	}
}
