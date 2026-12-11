import SwiftUI

/// Lexend for titles and the stat numbers; SF Pro for everything else, at fixed sizes: 13 pt for body, table and
/// control text, 12 pt for captions and field labels, 11 pt for sub-labels and column headers; SF Mono for raw output
/// only.
/// Lexend is bundled in `Resources/Fonts` and registered through `ATSApplicationFontsPath`.
extension Font {
	private enum Lexend {
		static let regular = "Lexend-Regular"
		static let semiBold = "Lexend-SemiBold"
	}

	/// The title of a screen.
	static let gpPageTitle = Font.custom(Lexend.semiBold, fixedSize: 24)
	/// The title of a run's results, its target, and of an empty state.
	static let gpResultTitle = Font.custom(Lexend.semiBold, fixedSize: 22)
	/// The title of a card.
	static let gpCardTitle = Font.custom(Lexend.semiBold, fixedSize: 14)
	/// The figures of a stat strip.
	static let gpMetric = Font.custom(Lexend.regular, fixedSize: 26).monospacedDigit()

	/// Body, table and control text.
	static let gpBody = Font.system(size: 13)
	/// A table row's headline value, and the text of regular controls.
	static let gpBodyMedium = Font.system(size: 13, weight: .medium)
	/// A heading inside a card that is not a card title, such as a notice's title or a breakdown's group names: it
	/// stands out from the body text around it by weight alone.
	static let gpBodySemibold = Font.system(size: 13, weight: .semibold)
	/// Secondary text a step below the body, such as a figure's detail line or the account figures in the menu bar.
	static let gpCaption = Font.system(size: 12)
	/// Captions above fields.
	static let gpFieldLabel = Font.system(size: 12, weight: .medium)
	/// The second line of a table cell, units and axis ticks. Use with `gpTextTertiary`.
	static let gpSubLabel = Font.system(size: 11)
	/// Column headers and the labels of figures. Use with `gpTextTertiary`.
	static let gpColumnHeader = Font.system(size: 11, weight: .medium)

	/// Raw probe output.
	static let gpRawOutput = Font.system(size: 12, design: .monospaced)
}

/// The fonts above that text is measured in, for a column sized to its content. Keep them the same as theirs.
extension NSFont {
	/// `Font.gpBody`.
	static var gpBody: NSFont { .systemFont(ofSize: 13) }
	/// `Font.gpColumnHeader`.
	static var gpColumnHeader: NSFont { .systemFont(ofSize: 11, weight: .medium) }
}
