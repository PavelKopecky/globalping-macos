import Foundation

/// A probe with a location and tags: a `Probe` from `/v1/probes` or the `MeasurementProbe` of a result.
public protocol LocatedProbe {
	var location: ProbeLocation { get }
	var tags: [String] { get }
}

extension Probe: LocatedProbe {}
extension MeasurementProbe: LocatedProbe {}

/// Which probes belong to which requested location, and how locations are labelled, ported from the website's
/// `measurement-locations.js` (`matchProbesToLocations`, `getLocationLabel` and `isWorldLocation`).
public enum LocationMatching {
	/// The probes that match each location, in the order of `locations`; each list keeps the order of `probes`.
	///
	/// Magic values follow the API's selector: the value is folded to ASCII and split into `+`-separated keywords,
	/// and each keyword matches exactly in the first category that knows it (country code, ISO3, country name, alias,
	/// city, state, continent, region, ASN, tag prefix, network prefix, network alias), or else as a substring of any
	/// value. Unknown `u-` keywords fall back to user tags. Categories without a fixed list of values (cities, tags,
	/// networks) only know the values of the given probes. The other location fields must all match.
	public static func probes<P: LocatedProbe>(_ probes: [P], matching locations: [MeasurementLocation]) -> [[P]] {
		let indexedProbes = probes.map { IndexedProbe(probe: $0) }

		func exactCategory(of keyword: String) -> MagicCategory? {
			MagicCategory.allCases.first { category in
				switch category.exactMatch {
					case .known(let values):
						values.contains(keyword)
					case .asnPattern:
						keyword.wholeMatch(of: /as\d+/.asciiOnlyDigits()) != nil
					case .probeValues:
						indexedProbes.contains { $0.valuesByCategory[category.rawValue].contains(keyword) }
				}
			}
		}

		return locations.map { location in
			let keywords = magicKeywords(location.magic ?? "")
				.map { keyword in (keyword, category: exactCategory(of: keyword.system)) }
				.enumerated()
				.sorted { lhs, rhs in
					let lhsPrecedence = lhs.element.category?.rawValue ?? .max
					let rhsPrecedence = rhs.element.category?.rawValue ?? .max

					return lhsPrecedence == rhsPrecedence ? lhs.offset < rhs.offset : lhsPrecedence < rhsPrecedence
				}
				.map(\.element)

			var matching = indexedProbes

			for (keyword, category) in keywords {
				var filtered = matching.filter { candidate in
					if let category {
						return candidate.valuesByCategory[category.rawValue].contains(keyword.system)
					}

					return candidate.valuesByCategory.contains { values in values.contains { $0.contains(keyword.system) } }
				}

				if filtered.isEmpty, keyword.userTag.hasPrefix("u-") {
					filtered = matching.filter { candidate in
						candidate.probe.tags.contains { normalized($0) == keyword.userTag }
					}
				}

				matching = filtered
			}

			return matching.map(\.probe).filter { matchesFields(of: location, probe: $0) }
		}
	}

	/// The website's column and filter label, such as `Berlin`, `Europe · AS3320` or `All locations`.
	public static func label(for location: MeasurementLocation) -> String {
		var parts: [String] = []

		if let magic = location.magic, !magic.isEmpty {
			parts.append(magic.trimmingCharacters(in: .whitespacesAndNewlines))
		}

		for field in LocationField.allCases {
			let values = field.requestedValues(in: location)

			if !values.isEmpty {
				parts.append(values.map { field.valueLabel($0) }.joined(separator: " + "))
			}
		}

		let label = parts.joined(separator: " · ")

		return label.isEmpty ? "All locations" : label
	}

	/// Whether the location is the website's default `World` magic location, which selects probes worldwide.
	public static func isWorld(_ location: MeasurementLocation) -> Bool {
		location.magic?.lowercased() == "world"
	}

	/// Lowercases and folds to ASCII like the API's any-ascii does for common letters: the website's `toAsciiLowerCase`.
	static func asciiLowercased(_ value: String) -> String {
		var scalars = String.UnicodeScalarView()

		for scalar in value.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
			switch scalar.properties.generalCategory {
				case .nonspacingMark, .spacingMark, .enclosingMark:
					continue
				default:
					if let replacement = asciiReplacements[scalar] {
						scalars.append(contentsOf: replacement.unicodeScalars)
					} else {
						scalars.append(scalar)
					}
			}
		}

		return String(scalars)
	}

	/// What the API's any-ascii produces for common letters and marks without a Unicode decomposition.
	private static let asciiReplacements: [Unicode.Scalar: String] = [
		"æ": "ae", "ð": "d", "ø": "o", "þ": "th", "ß": "ss", "đ": "d", "ħ": "h", "ı": "i", "ł": "l", "ŋ": "ng",
		"œ": "oe", "ŧ": "t", "ə": "e", "‘": "'", "’": "'", "“": "\"", "”": "\"", "–": "-", "—": "-",
	]

	private struct MagicKeyword {
		/// The keyword as the API's system matching sees it, with `-` turned into spaces.
		let system: String
		/// The keyword as a user tag, such as `u-someone`.
		let userTag: String
	}

	/// The API folds the magic value to ASCII and ignores empty keywords.
	private static func magicKeywords(_ magic: String) -> [MagicKeyword] {
		asciiLowercased(magic)
			.split(separator: "+", omittingEmptySubsequences: false)
			.map { value in
				MagicKeyword(
					system: value.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines),
					userTag: value.trimmingCharacters(in: .whitespacesAndNewlines)
				)
			}
			.filter { !$0.system.isEmpty }
	}

	/// The website's `normalizeValue`.
	private static func normalized(_ value: String) -> String {
		value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
	}

	private static func matchesFields(of location: MeasurementLocation, probe: some LocatedProbe) -> Bool {
		LocationField.allCases.allSatisfy { field in
			let values = field.probeValues(of: probe).map(normalized)

			return field.requestedValues(in: location).allSatisfy { values.contains(normalized($0)) }
		}
	}

	private struct IndexedProbe<P: LocatedProbe> {
		let probe: P
		/// The probe's values per magic category, indexed by `MagicCategory.rawValue`.
		let valuesByCategory: [Set<String>]

		init(probe: P) {
			self.probe = probe
			valuesByCategory = MagicCategory.allCases.map { category in
				MagicCategory.indexValues(category.values(of: probe))
			}
		}
	}
}

// MARK: - Location fields

/// The website's `LOCATION_FIELDS`, in label order.
private enum LocationField: CaseIterable {
	case continent
	case region
	case country
	case state
	case city
	case asn
	case network
	case tags

	func requestedValues(in location: MeasurementLocation) -> [String] {
		switch self {
			case .continent: location.continent.map { [$0.rawValue] } ?? []
			case .region: location.region.map { [$0] } ?? []
			case .country: location.country.map { [$0] } ?? []
			case .state: location.state.map { [$0] } ?? []
			case .city: location.city.map { [$0] } ?? []
			case .asn: location.asn.map { [String($0)] } ?? []
			case .network: location.network.map { [$0] } ?? []
			case .tags: location.tags ?? []
		}
	}

	/// A probe without a state has an empty one, like the website's `normalizeValue(null)`.
	func probeValues(of probe: some LocatedProbe) -> [String] {
		let location = probe.location

		return switch self {
			case .continent: [location.continent.rawValue]
			case .region: [location.region]
			case .country: [location.country]
			case .state: [location.state ?? ""]
			case .city: [location.city]
			case .asn: [String(location.asn)]
			case .network: [location.network]
			case .tags: probe.tags
		}
	}

	/// The website's `getFieldValueLabel`: names for codes, `AS` numbers, and other values as they are.
	func valueLabel(_ value: String) -> String {
		let name: String? = switch self {
			case .continent: LocationCatalog.continentName(code: value)
			case .country: LocationCatalog.countryName(code: value)
			case .state: LocationCatalog.stateName(code: value)
			case .asn: "AS\(value)"
			case .region, .city, .network, .tags: nil
		}

		return name.flatMap { $0.isEmpty ? nil : $0 } ?? value
	}
}

// MARK: - Magic categories

/// The website's `MAGIC_CATEGORIES`, in the order of the API's magic selector precedence.
private enum MagicCategory: Int, CaseIterable {
	case countryCode
	case countryISO3
	case countryName
	case countryAlias
	case city
	case stateCode
	case prefixedStateCode
	case stateName
	case continentCode
	case continentName
	case region
	case regionAlias
	case asn
	case tag
	case networkPrefix
	case networkAlias

	enum ExactMatch {
		/// Matches exactly only these values, so the category keeps its meaning when no probe has them.
		case known(Set<String>)
		/// Matches `as` followed by digits.
		case asnPattern
		/// Matches the values of the given probes.
		case probeValues
	}

	var exactMatch: ExactMatch {
		switch self {
			case .countryCode: .known(Known.countryCodes)
			case .countryISO3: .known(Known.countryISO3s)
			case .countryName: .known(Known.countryNames)
			case .countryAlias: .known(Known.countryAliases)
			case .city, .tag, .networkPrefix: .probeValues
			case .stateCode: .known(Known.stateCodes)
			case .prefixedStateCode: .known(Known.prefixedStateCodes)
			case .stateName: .known(Known.stateNames)
			case .continentCode: .known(Known.continentCodes)
			case .continentName: .known(Known.continentNames)
			case .region: .known(Known.regions)
			case .regionAlias: .known(Known.regionAliases)
			case .asn: .asnPattern
			case .networkAlias: .known(Known.networkAliases)
		}
	}

	func values(of probe: some LocatedProbe) -> [String?] {
		let location = probe.location
		let country = Known.asciiCountriesByCode[location.country]

		return switch self {
			case .countryCode: [location.country]
			case .countryISO3: [country?.iso3]
			case .countryName: [country?.name]
			case .countryAlias: country?.aliases ?? []
			case .city: [location.city]
			case .stateCode: [location.state]
			case .prefixedStateCode: location.state.map { ["US-\($0)"] } ?? []
			case .stateName: [location.state.flatMap { LocationCatalog.stateName(code: $0) }]
			case .continentCode: [location.continent.rawValue]
			case .continentName: [LocationCatalog.continentName(code: location.continent.rawValue)]
			case .region: [location.region]
			case .regionAlias: Self.aliasGroup(in: LocationCatalog.regionAliases, containing: location.region)
			case .asn: ["AS\(location.asn)"]
			case .tag: probe.tags.filter { !$0.hasPrefix("u-") }.flatMap { Self.prefixes(of: $0, separator: "-") }
			case .networkPrefix: Self.prefixes(of: location.network.lowercased(), separator: " ")
			case .networkAlias: Self.aliasGroup(in: LocationCatalog.networkAliases, containing: location.network)
		}
	}

	/// Like the API, known values are only lowercased while probe values and keywords also turn `-` into a space,
	/// so a known value containing `-` never matches exactly.
	static func knownValues(_ values: [String?]) -> Set<String> {
		Set(values.compactMap { value in value.flatMap { $0.isEmpty ? nil : $0.lowercased() } })
	}

	static func indexValues(_ values: [String?]) -> Set<String> {
		Set(values.compactMap { value in
			value.flatMap { $0.isEmpty ? nil : $0.lowercased().replacingOccurrences(of: "-", with: " ") }
		})
	}

	private static func aliasGroup(in groups: [[String]], containing value: String) -> [String] {
		groups.first { $0.contains(value.lowercased()) } ?? []
	}

	/// `a-b-c` → `a`, `a-b`, `a-b-c`.
	private static func prefixes(of value: String, separator: Character) -> [String] {
		let parts = value.split(separator: separator, omittingEmptySubsequences: false)

		return parts.indices.map { index in parts[...index].joined(separator: String(separator)) }
	}
}

/// The values the magic categories know, built from `LocationCatalog`.
private enum Known {
	struct AsciiCountry {
		let iso3: String?
		let name: String
		let aliases: [String]
	}

	/// Country names and aliases folded to ASCII, as the API matches them.
	static let asciiCountriesByCode: [String: AsciiCountry] = Dictionary(
		LocationCatalog.countries.map { country in
			(country.code, AsciiCountry(
				iso3: country.iso3,
				name: LocationMatching.asciiLowercased(country.name),
				aliases: (country.aliases ?? []).map(LocationMatching.asciiLowercased)
			))
		},
		uniquingKeysWith: { _, last in last }
	)

	static let countryCodes = MagicCategory.knownValues(LocationCatalog.countries.map(\.code))
	static let countryISO3s = MagicCategory.knownValues(LocationCatalog.countries.map(\.iso3))
	static let countryNames = MagicCategory.knownValues(asciiCountriesByCode.values.map(\.name))
	static let countryAliases = MagicCategory.knownValues(asciiCountriesByCode.values.flatMap(\.aliases))
	static let stateCodes = MagicCategory.knownValues(LocationCatalog.usStates.map(\.code))
	static let prefixedStateCodes = MagicCategory.knownValues(LocationCatalog.usStates.map { "US-\($0.code)" })
	static let stateNames = MagicCategory.knownValues(LocationCatalog.usStates.map(\.name))
	static let continentCodes = MagicCategory.knownValues(LocationCatalog.continents.map(\.code))
	static let continentNames = MagicCategory.knownValues(LocationCatalog.continents.map(\.name))
	static let regions = MagicCategory.knownValues(LocationCatalog.regions)
	static let regionAliases = MagicCategory.knownValues(LocationCatalog.regionAliases.flatMap { $0 })
	static let networkAliases = MagicCategory.knownValues(LocationCatalog.networkAliases.flatMap { $0 })
}
