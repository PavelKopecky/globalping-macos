import SwiftUI

extension View {
	/// Parts a list row from the one above with a row-strength `Hairline` along its top edge; the first row has none,
	/// so the list's edges stay the card's. The line overlays the row, so separated and first rows are as tall.
	func gpRowSeparator(isFirst: Bool) -> some View {
		overlay(alignment: .top) {
			if !isFirst {
				Hairline(.row)
			}
		}
	}
}
