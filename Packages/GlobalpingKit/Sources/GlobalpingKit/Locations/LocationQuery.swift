import Foundation

/// The text of a location field: comma-separated locations, each a magic value whose `+`-separated parts are
/// combined filters, such as `Germany, Tokyo+JP, AS13335`.
public enum LocationQuery {
	/// The magic value the website sends when the field is empty, matching probes anywhere.
	public static let world = "World"

	/// One magic location per non-empty comma-separated part, trimmed; `World` when there is none.
	public static func locations(from text: String) -> [MeasurementLocation] {
		let parts = text.split(separator: ",")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }

		return (parts.isEmpty ? [world] : parts).map { MeasurementLocation.magic($0) }
	}

	/// The field split around the part being typed: the last `+` part of the last comma-separated location.
	/// Suggestions complete that part and keep everything before it, as in the website's location input.
	public struct EditContext: Sendable, Hashable {
		/// The text kept in front of a completion: earlier locations, earlier parts of the current location, and the
		/// whitespace the current part starts with.
		public let prefix: String
		/// Earlier parts of the current location, trimmed, lowercased and sorted; probes must match all of them.
		public let conditions: [String]
		/// The part being typed, trimmed.
		public let currentPart: String

		public init(text: String) {
			let locations = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
			let current = locations.last ?? ""
			let parts = current.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
			let previousParts = parts.dropLast()
			let currentPart = parts.last ?? ""
			let leadingWhitespace = currentPart.prefix { $0.isWhitespace }

			var prefix = locations.dropLast().joined(separator: ",")

			if !prefix.isEmpty {
				prefix += ","
			}

			if !previousParts.isEmpty {
				prefix += previousParts.joined(separator: "+") + "+"
			}

			self.prefix = prefix + leadingWhitespace
			self.conditions = previousParts
				.map { $0.trimmingCharacters(in: .whitespaces) }
				.filter { !$0.isEmpty }
				.map { $0.lowercased() }
				.sorted()
			self.currentPart = currentPart.trimmingCharacters(in: .whitespaces)
		}
	}
}
