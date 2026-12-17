import Foundation

/// A search through a run's probes, as the probe table narrows them. A probe matches when every word of the text
/// appears, ignoring case and diacritics, in its location (its place and network names, its country, state and
/// continent, its region) or in the raw output of any of its tests, so the same probes match whether the table shows
/// their figures or their raw output. It finds the words in a text the same way, so what the table highlights is
/// what made the probe match.
public struct ProbeSearch: Sendable, Equatable {
	/// The words of the search text, each of which a probe must contain.
	private let words: [String]

	public init(_ text: String) {
		words = text.split(whereSeparator: \.isWhitespace).map(String.init)
	}

	/// Whether the text has no words, so that every probe matches.
	public var isEmpty: Bool {
		words.isEmpty
	}

	public func matches(_ row: MeasurementRun.ProbeRow) -> Bool {
		guard !isEmpty else {
			return true
		}

		let texts = [Self.locationText(of: row.probe.location)] + row.results.compactMap { $0?.rawOutput }

		return words.allSatisfy { word in
			texts.contains { Self.range(of: word, in: $0, from: $0.startIndex) != nil }
		}
	}

	/// Where the words appear in `text`, in order, with occurrences that overlap or touch as one range.
	public func ranges(in text: String) -> [Range<String.Index>] {
		let found = words.flatMap { word in
			var ranges: [Range<String.Index>] = []
			var start = text.startIndex

			while let range = Self.range(of: word, in: text, from: start), !range.isEmpty {
				ranges.append(range)
				start = range.upperBound
			}

			return ranges
		}

		return found.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { merged, range in
			if let last = merged.last, range.lowerBound <= last.upperBound {
				merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
			} else {
				merged.append(range)
			}
		}
	}

	/// The location's names and codes, one per line, so that no word matches across two of them. The country's name
	/// is there for a US probe too, whose place name has its state instead.
	private static func locationText(of location: ProbeLocation) -> String {
		[
			location.placeName,
			location.networkName,
			location.countryName,
			location.country,
			location.state,
			LocationCatalog.continentName(code: location.continent.rawValue),
			location.region,
		]
		.compactMap(\.self)
		.joined(separator: "\n")
	}

	private static func range(of word: String, in text: String, from start: String.Index) -> Range<String.Index>? {
		text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex)
	}
}
