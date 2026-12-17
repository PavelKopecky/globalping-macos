import GlobalpingKit
import SwiftUI

extension ProbeSearch {
	/// `text` with the words the search finds in it marked, in the primary text colour, so that a match stays legible
	/// on its mark in secondary text too.
	func highlighting(_ text: String) -> AttributedString {
		var highlighted = AttributedString()
		var start = text.startIndex

		for range in ranges(in: text) {
			var match = AttributedString(text[range])
			match.backgroundColor = .gpSearchMatch
			match.foregroundColor = .gpTextPrimary

			highlighted += AttributedString(text[start..<range.lowerBound])
			highlighted += match
			start = range.upperBound
		}

		highlighted += AttributedString(text[start...])

		return highlighted
	}
}

extension EnvironmentValues {
	/// The search that narrows the probe table, whose words the probes' locations and raw output mark.
	@Entry var gpProbeSearch = ProbeSearch("")
}
