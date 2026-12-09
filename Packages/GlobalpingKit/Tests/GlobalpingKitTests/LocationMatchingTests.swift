import Foundation
import Testing
@testable import GlobalpingKit

/// Expected values come from running the website's `measurement-locations.js` in Node on the same probes
/// (`Fixtures/breakdown/probes.json`, indices 0–10: Berlin DE, Frankfurt DE (AWS), Zurich CH, Sao Paulo BR (Vultr),
/// Los Angeles US-CA, Atlanta US-GA, Toronto CA, Tbilisi GE, Istanbul TR, Prague CZ, Asbury US-NJ).
@Suite("Location matching")
struct LocationMatchingTests {
	private static let probes: [Probe] = {
		do {
			return try Fixtures.decode([Probe].self, "breakdown/probes")
		} catch {
			fatalError("Invalid fixture breakdown/probes.json: \(error)")
		}
	}()

	private func matches(_ location: MeasurementLocation) -> [Int] {
		LocationMatching.probes(Self.probes, matching: [location])[0].map { probe in
			Self.probes.firstIndex(of: probe)!
		}
	}

	@Test("Matches magic values like matchProbesToLocations", arguments: [
		// Country codes win over everything, including the `de` prefix of the `de-test` tag.
		("DE", [0, 1]), ("de", [0, 1]), ("deu", [0, 1]), ("Germany", [0, 1]),
		// A country code wins over the state code, a country name over the state name.
		("CA", [6]), ("Georgia", [7]),
		// `US-CA` never matches exactly (known values keep `-`), so it matches as a substring.
		("US-CA", [4]), ("us-ga", [5]), ("California", [4]), ("NJ", [10]),
		// ASCII folding of the magic value, country names and aliases.
		("São Paulo", [3]), ("Zürich", [2]), ("ZURICH", [2]), ("Česká republika", [9]), ("Türkiye", [8]), ("turkey", [8]),
		("AS13335", [4]), ("as16509", [1]),
		// Tag prefixes, network prefixes and network aliases.
		("aws", [1]), ("aws-eu-central", [1]), ("eyeball", [0, 2, 5, 7]), ("de-test", [10]),
		("deutsche", [0]), ("deutsche telekom", [0]), ("Amazon", [1]), ("amazon technologies", []), ("choopa", [3]),
		// User tags only match when nothing else does.
		("u-someone", [2]), ("U-Someone", [2]), ("u-nobody", []),
		// Substrings when no category knows the keyword.
		("frank", [1]), ("asb", [10]), ("Seznam.cz", [9]),
		("Europe", [0, 1, 2, 9]), ("EU", [0, 1, 2, 9]), ("west europe", [0, 1, 2]), ("Western Europe", [0, 1, 2]),
		("south america", [3]),
		// Every keyword must match.
		("Germany+eyeball", [0]), ("Europe+datacenter", [1]), ("north america+as7922", [5]), ("datacenter+US", [4]),
		(" + ", Array(0...10)), ("", Array(0...10)), ("World", []),
	])
	func magic(_ magic: String, expected: [Int]) {
		#expect(matches(.magic(magic)) == expected)
	}

	@Test("Matches location fields like matchProbesToLocations", arguments: [
		(MeasurementLocation(country: "US", state: "CA"), [4]),
		(MeasurementLocation(asn: 13335), [4]),
		(MeasurementLocation(tags: ["aws-eu-central-1"]), [1]),
		(MeasurementLocation(continent: .europe, magic: "telekom"), [0]),
		(MeasurementLocation(network: "vultr"), [3]),
		(MeasurementLocation(country: "de", city: " berlin "), [0]),
		(MeasurementLocation(tags: ["eyeball-network", "u-someone"]), [2]),
		(MeasurementLocation(state: "NJ"), [10]),
	])
	func fields(_ location: MeasurementLocation, expected: [Int]) {
		#expect(matches(location) == expected)
	}

	@Test func measurementProbesKeepTheirOrderPerLocation() throws {
		let probes = try Fixtures.measurement("live/breakdown-ping").results.map(\.probe)
		let matches = LocationMatching.probes(probes, matching: [.magic("Europe"), .magic("North America"), .magic("Germany+US")])

		#expect(matches.map { $0.map { probes.firstIndex(of: $0)! } } == [Array(0...5), Array(6...11), []])
	}

	@Test("Labels locations like getLocationLabel", arguments: [
		(MeasurementLocation(magic: " Berlin "), "Berlin"),
		(MeasurementLocation(country: "DE"), "Germany"),
		(MeasurementLocation(continent: .europe, asn: 3320), "Europe · AS3320"),
		(MeasurementLocation(country: "US", state: "CA"), "United States · California"),
		(MeasurementLocation(tags: ["a", "b"]), "a + b"),
		(MeasurementLocation(), "All locations"),
		(MeasurementLocation(country: "XX"), "XX"),
		(MeasurementLocation(region: "Western Europe", city: "Frankfurt", network: "Hetzner", magic: "Frankfurt"), "Frankfurt · Western Europe · Frankfurt · Hetzner"),
		(MeasurementLocation(magic: ""), "All locations"),
		(MeasurementLocation(continent: .northAmerica, limit: 3), "North America"),
	])
	func label(_ location: MeasurementLocation, expected: String) {
		#expect(LocationMatching.label(for: location) == expected)
	}

	@Test func worldLocation() {
		#expect(LocationMatching.isWorld(.magic("World")))
		#expect(LocationMatching.isWorld(.magic("world")))
		#expect(!LocationMatching.isWorld(.magic(" world")))
		#expect(!LocationMatching.isWorld(MeasurementLocation()))
	}
}
