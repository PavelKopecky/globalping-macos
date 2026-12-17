import SwiftUI

/// A search field, which ⌘F focuses and Escape clears. It applies the text to `text` once typing pauses, so what it
/// searches is not searched on every keystroke, and at once when the field is cleared. The caller sets its width.
struct SearchField: View {
	let prompt: String
	@Binding var text: String
	/// What the search found, such as `3 of 50`, before the clear button.
	var status: String?

	@State private var editedText: String
	@FocusState private var isFocused: Bool

	init(_ prompt: String, text: Binding<String>, status: String? = nil) {
		self.prompt = prompt
		_text = text
		self.status = status
		_editedText = State(initialValue: text.wrappedValue)
	}

	var body: some View {
		HStack(spacing: Spacing.iconGap) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 12))
				.foregroundStyle(.gpTextTertiary)
				.accessibilityHidden(true)

			TextField(prompt, text: $editedText)
				.focused($isFocused)
				.onKeyPress(.escape) {
					guard !editedText.isEmpty else {
						return .ignored
					}

					editedText = ""

					return .handled
				}

			if !editedText.isEmpty {
				if let status {
					Text(status)
						.font(.gpCaption)
						.monospacedDigit()
						.foregroundStyle(.gpTextTertiary)
						.lineLimit(1)
						.fixedSize()
				}

				Button("Clear Search", systemImage: "xmark.circle.fill") {
					editedText = ""
				}
				.gpIconButtonStyle()
			}
		}
		.gpFieldWell()
		.background {
			// ⌘F focuses the field.
			Button("Find") {
				isFocused = true
			}
			.keyboardShortcut("f")
			.hidden()
		}
		.task(id: editedText) {
			if !editedText.isEmpty {
				guard (try? await Task.sleep(for: .milliseconds(200))) != nil else {
					return
				}
			}

			text = editedText
		}
		.onChange(of: text) {
			// Cleared from outside, such as by Clear Filters.
			editedText = text
		}
	}
}
