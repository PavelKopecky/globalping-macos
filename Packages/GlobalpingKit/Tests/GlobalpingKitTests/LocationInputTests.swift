import Foundation
import Testing
@testable import GlobalpingKit

@Suite("Location query")
struct LocationQueryTests {
	@Test func locationsAreTrimmedNonEmptyParts() {
		#expect(LocationQuery.locations(from: " Germany , Tokyo+JP,, ") == [.magic("Germany"), .magic("Tokyo+JP")])
	}

	@Test func emptyFieldMeansWorld() {
		#expect(LocationQuery.locations(from: "  ") == [.magic("World")])
	}

	@Test func editContextSplitsAroundTheTypedPart() {
		let context = LocationQuery.EditContext(text: "Europe, Germany+ Ber")

		#expect(context.prefix == "Europe, Germany+ ")
		#expect(context.conditions == ["germany"])
		#expect(context.currentPart == "Ber")
	}

	@Test func editContextSortsConditions() {
		let context = LocationQuery.EditContext(text: "Zurich+CH+")

		#expect(context.prefix == "Zurich+CH+")
		#expect(context.conditions == ["ch", "zurich"])
		#expect(context.currentPart.isEmpty)
	}
}

/// Expected values come from running the website's location input code (`location-input.html`, extracted verbatim
/// into a Node script) on `live/probes.json`; the output is `website/location-suggestions.json`.
@Suite("Location suggestions")
struct LocationSuggestionTests {
	struct Expected: Decodable {
		struct Group: Decodable {
			struct Item: Decodable {
				let value: String
				let count: Int
			}

			let category: String
			let items: [Item]
		}

		let query: String
		let groups: [Group]
	}

	static let categoryNames: [LocationSuggestion.Category: String] = [
		.tag: "tags",
		.country: "countries",
		.continent: "continents",
		.city: "cities",
		.region: "regions",
		.state: "states",
		.network: "networks",
	]

	static let index: LocationSuggestionIndex = {
		do {
			return LocationSuggestionIndex(probes: try Fixtures.decode([Probe].self, "live/probes"))
		} catch {
			fatalError("Could not load probes: \(error)")
		}
	}()

	static func expectations() throws -> [Expected] {
		try JSONDecoder().decode([Expected].self, from: Fixtures.data("website/location-suggestions"))
	}

	@Test("Matches the website's suggestions", arguments: try expectations())
	func matchesWebsite(expected: Expected) {
		let groups = Self.index.suggestions(for: expected.query)

		#expect(groups.map { Self.categoryNames[$0.category] } == expected.groups.map(\.category), "query \(expected.query)")

		for (group, expectedGroup) in zip(groups, expected.groups) {
			#expect(group.suggestions.map(\.completion) == expectedGroup.items.map(\.value), "query \(expected.query)")
			#expect(group.suggestions.map(\.probeCount) == expectedGroup.items.map(\.count), "query \(expected.query)")
		}
	}

	@Test func citiesShowTheirCountryOrState() throws {
		let cities = try #require(Self.index.suggestions(for: "new y").first { $0.category == .city })
		let newYork = try #require(cities.suggestions.first { $0.title == "New York" })

		#expect(newYork.detail == "New York (US-NY)")
		#expect(Self.index.suggestions(for: "ams").first?.suggestions.first?.detail == "Netherlands (NL)")
	}

	@Test func matchRanks() {
		#expect(LocationSuggestionIndex.matchRank(of: "germany", in: "germany\nde") == 0)
		#expect(LocationSuggestionIndex.matchRank(of: "ger", in: "germany\nde") == 1)
		#expect(LocationSuggestionIndex.matchRank(of: "york", in: "new york\nus-ny") == 2)
		#expect(LocationSuggestionIndex.matchRank(of: "yo", in: "new york") == 3)
		#expect(LocationSuggestionIndex.matchRank(of: "ork", in: "new york") == 4)
		#expect(LocationSuggestionIndex.matchRank(of: "xyz", in: "new york") == nil)
		#expect(LocationSuggestionIndex.matchRank(of: "", in: "anything") == 0)
	}
}
