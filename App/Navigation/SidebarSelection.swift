import AppKit
import SwiftUI

extension View {
	/// Marks the selected sidebar row with a quiet neutral wash instead of the system's accent bar, so the row keeps
	/// its usual label colours, and the row under the pointer with a fainter one. Apply it to every row of the
	/// sidebar list.
	///
	/// It turns off the system selection highlight of the list's backing table view. Selection itself, keyboard
	/// navigation, type-select and VoiceOver are unaffected, because they belong to the table view and not its
	/// drawing. If the table view is not found, nothing breaks: the system highlight simply shows over the wash.
	func sidebarRowBackground(isSelected: Bool) -> some View {
		modifier(SidebarRowBackground(isSelected: isSelected))
	}
}

private struct SidebarRowBackground: ViewModifier {
	let isSelected: Bool

	@State private var isHovered = false

	func body(content: Content) -> some View {
		content
			// The pointer counts anywhere across the row, not only over its label.
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(.rect)
			.gpHover($isHovered)
			.background {
				SystemSelectionHighlightRemover()
			}
			.listRowBackground(SidebarRowWash(isSelected: isSelected, isHovered: isHovered))
	}
}

private struct SidebarRowWash: View {
	let isSelected: Bool
	let isHovered: Bool

	@Environment(\.appearsActive) private var appearsActive
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

		shape
			.fill(isSelected ? Color.gpWash : isHovered ? .gpHover : .clear)
			// The list hosts row backgrounds apart from the rows, so the hover's animation doesn't reach the wash: it
			// fades on its own. Keyed on the hover alone, so the selection still moves at once.
			.gpAnimation(Motion.hover, value: isHovered)
			// With Increase Contrast a wash alone is too faint to find.
			.overlay {
				if isSelected && contrast == .increased {
					shape.strokeBorder(.gpControlBorder)
				}
			}
			// Like the system highlight, the selection wash dims in an inactive window. It moves to the new row at
			// once, as the screen switches at once; only the hover wash fades, as everywhere else.
			.opacity(appearsActive ? 1 : 0.6)
			.padding(.horizontal, Spacing.small)
	}
}

/// Sets the selection highlight style of the enclosing table view to none. It sits in a row's content, so the table
/// view is one of its ancestors: SwiftUI backs sidebar lists with an `NSOutlineView` and, as checked on macOS 27,
/// does not reset the style when the selection or appearance changes.
private struct SystemSelectionHighlightRemover: NSViewRepresentable {
	func makeNSView(context: Context) -> RemoverView {
		RemoverView()
	}

	func updateNSView(_ view: RemoverView, context: Context) {
		view.removeHighlight()
	}

	final class RemoverView: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			removeHighlight()
		}

		func removeHighlight() {
			var ancestor = superview

			while let view = ancestor {
				if let tableView = view as? NSTableView {
					if tableView.selectionHighlightStyle != .none {
						tableView.selectionHighlightStyle = .none
					}

					return
				}

				ancestor = view.superview
			}
		}
	}
}
