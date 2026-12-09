import AppKit
import SwiftUI

/// A plain single-line text field that reports the keys a completion list needs: arrows move through suggestions,
/// Tab and Return accept one, Escape closes the list. Each handler returns whether it handled the key; unhandled keys
/// keep their usual behaviour, so Tab still moves focus and Return still submits.
///
/// SwiftUI's `TextField` does not pass the arrow keys on reliably, because the field editor consumes them first.
struct CompletingTextField: NSViewRepresentable {
	enum Key {
		case up
		case down
		case tab
		case `return`
		case escape
	}

	@Binding var text: String
	var placeholder: String
	@Binding var isFocused: Bool
	/// Called for the keys above; return `true` to consume the key.
	var onKey: (Key) -> Bool

	func makeNSView(context: Context) -> NSTextField {
		let field = FocusReportingTextField()
		field.onFocus = { [coordinator = context.coordinator] in
			coordinator.parent.isFocused = true
		}
		field.isBordered = false
		field.drawsBackground = false
		field.textColor = NSColor(Color.gpTextPrimary)
		field.focusRingType = .none
		field.lineBreakMode = .byTruncatingTail
		field.cell?.isScrollable = true
		field.cell?.wraps = false
		field.delegate = context.coordinator
		field.setContentHuggingPriority(.defaultLow, for: .horizontal)
		field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

		return field
	}

	func updateNSView(_ field: NSTextField, context: Context) {
		context.coordinator.parent = self
		field.font = .systemFont(ofSize: ControlMetrics.valueFontSize(for: context.environment.controlSize))

		if field.stringValue != text {
			field.stringValue = text
		}

		field.placeholderAttributedString = NSAttributedString(
			string: placeholder,
			attributes: [.foregroundColor: NSColor(Color.gpTextTertiary), .font: field.font ?? .systemFont(ofSize: NSFont.systemFontSize)]
		)
	}

	func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
		CGSize(width: proposal.width ?? 160, height: nsView.intrinsicContentSize.height)
	}

	func makeCoordinator() -> Coordinator {
		Coordinator(parent: self)
	}

	/// Reports gaining focus: `controlTextDidBeginEditing` only arrives with the first keystroke. Losing focus is
	/// reported by `controlTextDidEndEditing`, because the field editor takes over first responder right away.
	final class FocusReportingTextField: NSTextField {
		var onFocus: (() -> Void)?

		override func becomeFirstResponder() -> Bool {
			let became = super.becomeFirstResponder()

			if became {
				onFocus?()
			}

			return became
		}
	}

	@MainActor
	final class Coordinator: NSObject, NSTextFieldDelegate {
		var parent: CompletingTextField

		init(parent: CompletingTextField) {
			self.parent = parent
		}

		func controlTextDidEndEditing(_ notification: Notification) {
			parent.isFocused = false
		}

		func controlTextDidChange(_ notification: Notification) {
			guard let field = notification.object as? NSTextField else {
				return
			}

			parent.text = field.stringValue
		}

		func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
			let key: Key? = switch selector {
				case #selector(NSResponder.moveUp(_:)): .up
				case #selector(NSResponder.moveDown(_:)): .down
				case #selector(NSResponder.insertTab(_:)): .tab
				case #selector(NSResponder.insertNewline(_:)): .return
				case #selector(NSResponder.cancelOperation(_:)): .escape
				default: nil
			}

			return key.map(parent.onKey) ?? false
		}
	}
}
