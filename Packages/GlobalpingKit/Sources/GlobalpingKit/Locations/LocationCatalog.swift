import Foundation

/// The country, continent and US state names that the globalping.io website bundles (`src/assets/json`) and the
/// API's magic location matching understands, plus the API's region names and aliases.
public enum LocationCatalog {
	public struct Country: Decodable, Sendable, Hashable {
		/// ISO 3166-1 alpha-2.
		public let code: String
		public let name: String
		/// ISO 3166-1 alpha-3.
		public let iso3: String?
		public let aliases: [String]?
	}

	public struct Continent: Decodable, Sendable, Hashable {
		public let code: String
		public let name: String
	}

	public struct USState: Decodable, Sendable, Hashable {
		/// The two-letter postal code, used with a `US-` prefix in magic locations.
		public let code: String
		public let name: String
	}

	public static let countries: [Country] = load("countries")
	public static let continents: [Continent] = load("continents")
	public static let usStates: [USState] = load("usa-states")

	/// The API's region names (`globalping-api/src/lib/location/regions`).
	public static let regions = [
		"Northern Africa",
		"Eastern Africa",
		"Middle Africa",
		"Southern Africa",
		"Western Africa",
		"Antarctica",
		"Caribbean",
		"Central America",
		"South America",
		"Northern America",
		"Central Asia",
		"Eastern Asia",
		"South-eastern Asia",
		"Southern Asia",
		"Western Asia",
		"Eastern Europe",
		"Northern Europe",
		"Southern Europe",
		"Western Europe",
		"Australia and New Zealand",
		"Melanesia",
		"Micronesia",
		"Polynesia",
	]

	/// Groups of region names the API treats as the same region, lowercased.
	public static let regionAliases = [
		["northern africa", "north africa"],
		["eastern africa", "east africa"],
		["western africa", "west africa"],
		["south america", "southern america"],
		["eastern asia", "east asia"],
		["south-eastern asia", "south-east asia"],
		["southern asia", "south asia"],
		["western asia", "west asia"],
		["eastern europe", "east europe"],
		["northern europe", "north europe"],
		["southern europe", "south europe"],
		["western europe", "west europe"],
	]

	/// Groups of network names the API treats as the same network, lowercased.
	public static let networkAliases = [
		["amazon.com", "amazon technologies"],
		["vultr", "choopa"],
		["netia", "internetia"],
	]

	private static let countriesByCode = Dictionary(countries.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
	private static let continentNamesByCode = Dictionary(continents.map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })
	private static let stateNamesByCode = Dictionary(usStates.map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })

	public static func country(code: String) -> Country? {
		countriesByCode[code]
	}

	public static func countryName(code: String) -> String? {
		countriesByCode[code]?.name
	}

	public static func continentName(code: String) -> String? {
		continentNamesByCode[code]
	}

	/// The name of a US state by its two-letter code, without the `US-` prefix.
	public static func stateName(code: String) -> String? {
		stateNamesByCode[code]
	}

	private static func load<T: Decodable>(_ name: String) -> [T] {
		guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
			fatalError("Missing bundled resource \(name).json")
		}

		do {
			return try JSONDecoder().decode([T].self, from: Data(contentsOf: url))
		} catch {
			fatalError("Invalid bundled resource \(name).json: \(error)")
		}
	}
}
