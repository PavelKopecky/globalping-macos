import Foundation

/// A completion for the part of a location field being typed, such as a country or a city with its country.
public struct LocationSuggestion: Sendable, Hashable, Identifiable {
	public enum Category: String, Sendable, Hashable, CaseIterable {
		/// Probe tags, and `World`.
		case tag
		case country
		case continent
		case city
		case region
		/// US states.
		case state
		case network
	}

	public let category: Category
	/// The primary text, such as `Berlin` or `Germany`.
	public let title: String
	/// Context for the title, such as `Germany (DE)` for a city or `DE` for a country.
	public let detail: String?
	/// The number of probes matching the suggestion together with the earlier parts of the location.
	public let probeCount: Int
	/// The whole field text after accepting the suggestion.
	public let completion: String

	public var id: String {
		"\(category.rawValue):\(completion)"
	}
}

/// The suggestions of one category, in the order the website ranks them.
public struct LocationSuggestionGroup: Sendable, Hashable, Identifiable {
	public let category: LocationSuggestion.Category
	public let suggestions: [LocationSuggestion]

	public var id: LocationSuggestion.Category {
		category
	}
}

/// Suggests completions for a location field from the probes currently online, ported from the website's
/// location input (`src/views/components/location-input.html`): probes are indexed by tag, country, continent,
/// city, region, US state and network; earlier `+` parts of the location narrow the probes; matches are ranked by
/// how well they match the typed part (whole line, line prefix, whole word, word prefix, substring), then by probe
/// count; and at most `limit` suggestions are spread across the categories.
public struct LocationSuggestionIndex: Sendable, Identifiable {
	/// One probe with its searchable values, as the website's `createNormalizedProbeList` builds them. Multi-line
	/// values hold every name the probe answers to, one per line.
	struct IndexedProbe: Sendable {
		/// `city`, `US-<state>` or an empty line, country name, country code.
		let city: String
		let region: String
		/// `US-<state>`, or empty outside the US.
		let state: String
		/// Country name, code and aliases.
		let country: String
		/// Continent name and code.
		let continent: String
		let network: String
		/// Tags without user tags (`u-…`).
		let tags: [String]
		/// Every value lowercased, one per line.
		let allValues: String
	}

	/// One suggestion candidate before ranking.
	struct Item: Sendable {
		var value: String
		/// Lowercased lines the typed part is matched against.
		var normalizedValue: String
		var count: Int
		/// Values that may stay in the field as typed instead of `value`, such as a country code.
		var inputValues: [String]?
		var title: String
		var detail: String?
	}

	/// The suggestion candidates for the probes matching the earlier parts of a location, its conditions. They change
	/// only when a `+` part is completed, so a field keeps them while the user types the current part.
	public struct Candidates: Sendable {
		/// The conditions the probes were filtered by, as in `LocationQuery.EditContext.conditions`.
		public let conditions: [String]
		let itemsByCategory: [LocationSuggestion.Category: [Item]]
		/// Items matching more probes than this add nothing to the conditions and are left out.
		let countCap: Int

		/// Suggestions for the part being typed in `context`, whose conditions must be these candidates' own, at most
		/// `limit` in all, grouped by category.
		public func suggestions(for context: LocationQuery.EditContext, limit: Int = 12) -> [LocationSuggestionGroup] {
			assert(context.conditions == conditions, "Candidates for \(conditions) used for \(context.conditions)")

			let query = context.currentPart.lowercased()

			let sources = sourceOrder.map { category in
				Source(category: category, ranked: rank(itemsByCategory[category] ?? [], category: category, query: query, countCap: countCap, context: context))
			}
			.enumerated()
			.sorted { lhs, rhs in
				let (left, right) = (lhs.element, rhs.element)

				if left.bestRank != right.bestRank {
					return left.bestRank < right.bestRank
				}

				// Categories of the same rank are ordered by the probe count of their first suggestion.
				let (leftCount, rightCount) = (left.ranked.first?.item.count ?? 0, right.ranked.first?.item.count ?? 0)

				return leftCount != rightCount ? leftCount > rightCount : lhs.offset < rhs.offset
			}
			.map(\.element)

			return LocationSuggestionIndex.limit(sources, to: limit).compactMap { source, count in
				guard count > 0 else {
					return nil
				}

				let suggestions = source.ranked.prefix(count).map { ranked in
					LocationSuggestion(
						category: source.category,
						title: ranked.item.title,
						detail: ranked.item.detail,
						probeCount: ranked.item.count,
						completion: completion(for: ranked.item, context: context)
					)
				}

				return LocationSuggestionGroup(category: source.category, suggestions: suggestions)
			}
		}
	}

	/// Distinct for each index built, so a field can tell that the probe list was loaded again.
	public let id = UUID()
	let probes: [IndexedProbe]

	public init(probes: [Probe]) {
		self.probes = probes.map { probe in
			let location = probe.location
			let country = LocationCatalog.country(code: location.country)
			let countryName = country?.name ?? location.country
			let continentName = LocationCatalog.continentName(code: location.continent.rawValue) ?? location.continent.rawValue
			let state = location.state.map { "US-\($0)" } ?? ""
			let tags = probe.tags.filter { !$0.hasPrefix("u-") }

			let city = "\(location.city)\n\(state.isEmpty ? "" : state)\n\(countryName)\n\(location.country)"
			let countryLines = ([countryName, location.country] + (country?.aliases ?? [])).joined(separator: "\n")
			let continentLines = "\(continentName)\n\(location.continent.rawValue)"
			let network = location.network.trimmingCharacters(in: .whitespacesAndNewlines)
			let allValues = [city, location.region, state, countryLines, continentLines, network, tags.joined(separator: "\n")]
				.map { $0.lowercased() }
				.joined(separator: "\n")

			return IndexedProbe(
				city: city,
				region: location.region,
				state: state,
				country: countryLines,
				continent: continentLines,
				network: network,
				tags: tags,
				allValues: allValues
			)
		}
	}

	/// The total number of probes indexed.
	public var probeCount: Int {
		probes.count
	}

	/// Suggestions for the part of `text` being typed, at most `limit` in all, grouped by category.
	public func suggestions(for text: String, limit: Int = 12) -> [LocationSuggestionGroup] {
		let context = LocationQuery.EditContext(text: text)

		return candidates(matching: context.conditions).suggestions(for: context, limit: limit)
	}

	/// The candidates for the probes matching `conditions`, the earlier parts of the location being typed.
	public func candidates(matching conditions: [String]) -> Candidates {
		Self.makeCandidates(for: Self.filter(probes, by: conditions), conditions: conditions)
	}

	// MARK: - Filtering

	/// The website's `filterProbes`: each condition keeps the probes with a value containing it, and only the
	/// exact (whole-line) matches when there are both exact and partial ones. `world` resets to all probes.
	static func filter(_ probes: [IndexedProbe], by conditions: [String]) -> [IndexedProbe] {
		conditions.reduce(probes) { filtered, condition in
			if condition == "world" {
				return probes
			}

			var hasExactMatch = false
			var hasPartialMatch = false
			let matching = filtered.filter { probe in
				guard probe.allValues.contains(condition) else {
					return false
				}

				if hasLine(probe.allValues, equalTo: condition) {
					hasExactMatch = true
				} else {
					hasPartialMatch = true
				}

				return true
			}

			return hasExactMatch && hasPartialMatch ? matching.filter { hasLine($0.allValues, equalTo: condition) } : matching
		}
	}

	private static func hasLine(_ lines: String, equalTo value: String) -> Bool {
		lines.split(separator: "\n", omittingEmptySubsequences: false).contains { $0 == value }
	}

	// MARK: - Candidates

	/// The website's `createIndexFor`.
	static func makeCandidates(for probes: [IndexedProbe], conditions: [String]) -> Candidates {
		var itemsByCategory: [LocationSuggestion.Category: [Item]] = [:]

		var tags = countedValues(probes.flatMap(\.tags)).map { value, count in
			Item(value: value, normalizedValue: value.lowercased(), count: count, title: value)
		}

		tags.insert(Item(value: LocationQuery.world, normalizedValue: "world", count: probes.count, title: LocationQuery.world), at: 0)
		itemsByCategory[.tag] = tags

		itemsByCategory[.city] = countedValues(probes.map(\.city)).map { value, count in
			let lines = value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
			let (city, stateCode, countryName, countryCode) = (lines[0], lines[1], lines[2], lines[3])
			let stateName = stateCode.isEmpty ? "" : (LocationCatalog.stateName(code: String(stateCode.dropFirst(3))) ?? stateCode)

			return Item(
				value: "\(city)+\(stateCode.isEmpty ? countryCode : stateCode)",
				normalizedValue: "\(value.lowercased())\n\(stateName.lowercased())",
				count: count,
				title: city,
				detail: stateName.isEmpty ? "\(countryName) (\(countryCode))" : "\(stateName) (\(stateCode))"
			)
		}

		itemsByCategory[.country] = countedValues(probes.map(\.country)).map { value, count in
			let lines = value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

			return Item(
				value: lines[0],
				normalizedValue: value.lowercased(),
				count: count,
				inputValues: [lines[0], lines[1]],
				title: lines[0],
				detail: lines[1]
			)
		}

		itemsByCategory[.continent] = countedValues(probes.map(\.continent)).map { value, count in
			let name = String(value.split(separator: "\n", omittingEmptySubsequences: false)[0])

			return Item(value: name, normalizedValue: value.lowercased(), count: count, inputValues: [name], title: name)
		}

		itemsByCategory[.region] = countedValues(probes.map(\.region)).map { value, count in
			Item(value: value, normalizedValue: value.lowercased(), count: count, title: value)
		}

		itemsByCategory[.state] = countedValues(probes.map(\.state).filter { !$0.isEmpty }).map { code, count in
			let name = LocationCatalog.stateName(code: String(code.dropFirst(3))) ?? code

			return Item(value: code, normalizedValue: "\(code.lowercased())\n\(name.lowercased())", count: count, title: name, detail: code)
		}

		// Networks are counted case-insensitively; names with commas would split the field and are left out.
		itemsByCategory[.network] = countedValues(probes.map(\.network).filter { !$0.isEmpty && !$0.contains(",") }, caseInsensitive: true)
			.map { value, count in
				Item(value: value, normalizedValue: value.lowercased(), count: count, title: value)
			}

		return Candidates(conditions: conditions, itemsByCategory: itemsByCategory, countCap: conditions.isEmpty ? probes.count : probes.count - 1)
	}

	/// The website's `uniqCountSortNormalize`: distinct values with their counts, most frequent first, keeping the
	/// first spelling of each value and first-seen order among equal counts.
	static func countedValues(_ values: [String], caseInsensitive: Bool = false) -> [(value: String, count: Int)] {
		var order: [String] = []
		var entries: [String: (value: String, count: Int)] = [:]

		for value in values {
			let key = caseInsensitive ? value.lowercased() : value

			if let entry = entries[key] {
				entries[key] = (entry.value, entry.count + 1)
			} else {
				order.append(key)
				entries[key] = (value, 1)
			}
		}

		let counted = order.compactMap { entries[$0] }

		return counted.enumerated()
			.sorted { $0.element.count != $1.element.count ? $0.element.count > $1.element.count : $0.offset < $1.offset }
			.map(\.element)
	}

	// MARK: - Ranking

	/// The website's source order before ranking.
	static let sourceOrder: [LocationSuggestion.Category] = [.tag, .country, .continent, .city, .region, .state, .network]

	struct RankedItem: Sendable {
		let item: Item
		let rank: Int
	}

	struct Source: Sendable {
		let category: LocationSuggestion.Category
		let ranked: [RankedItem]

		var bestRank: Int {
			ranked.map(\.rank).min() ?? .max
		}
	}

	/// The website's `filterSourceResults`: items matching the typed part, best rank first, then by probe count.
	static func rank(_ items: [Item], category: LocationSuggestion.Category, query: String, countCap: Int, context: LocationQuery.EditContext) -> [RankedItem] {
		let ranked = items.compactMap { item -> RankedItem? in
			// Items matching every probe add nothing to the earlier parts, except a city that adds itself.
			if item.count > countCap && (countCap == 0 || category != .city || completion(for: item, context: context) == context.prefix) {
				return nil
			}

			return matchRank(of: query, in: item.normalizedValue).map { RankedItem(item: item, rank: $0) }
		}

		return ranked.enumerated()
			.sorted { lhs, rhs in
				if lhs.element.rank != rhs.element.rank {
					return lhs.element.rank < rhs.element.rank
				}

				return lhs.element.item.count != rhs.element.item.count ? lhs.element.item.count > rhs.element.item.count : lhs.offset < rhs.offset
			}
			.map(\.element)
	}

	/// The first of the website's patterns that matches, as its index: a whole line (0), a line prefix (1), a
	/// whole word (2), a word prefix (3), anywhere (4); or `nil`. An empty query matches any non-empty value at 0.
	/// Word boundaries follow JavaScript's `\b`, which only treats ASCII letters, digits and `_` as word characters.
	/// Both are lowercased already.
	static func matchRank(of query: String, in value: String) -> Int? {
		guard !query.isEmpty else {
			return value.isEmpty ? nil : 0
		}

		let lines = value.split(separator: "\n", omittingEmptySubsequences: false)

		if lines.contains(where: { $0 == query }) {
			return 0
		}

		if lines.contains(where: { $0.hasPrefix(query) }) {
			return 1
		}

		let characters = Array(value.unicodeScalars)
		let needle = Array(query.unicodeScalars)

		guard needle.count <= characters.count else {
			return nil
		}

		func isWord(at index: Int) -> Bool {
			guard index >= 0, index < characters.count else {
				return false
			}

			let scalar = characters[index]

			return scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "_")
		}

		func isBoundary(at index: Int) -> Bool {
			isWord(at: index - 1) != isWord(at: index)
		}

		var best: Int?

		for start in 0...(characters.count - needle.count) where characters[start..<start + needle.count].elementsEqual(needle) {
			let end = start + needle.count
			let rank = isBoundary(at: start) ? (isBoundary(at: end) ? 2 : 3) : 4

			best = min(best ?? rank, rank)

			if rank == 2 {
				break
			}
		}

		return best
	}

	// MARK: - Completion

	/// The website's `getItemInputValue`: the field with the typed part replaced by the item, keeping an alternative
	/// spelling the user typed (such as a country code) and leaving out parts the location already has.
	static func completion(for item: Item, context: LocationQuery.EditContext) -> String {
		let typed = context.currentPart.lowercased()
		let value = item.inputValues?.first { $0.lowercased() == typed } ?? item.value
		let parts = value.split(separator: "+", omittingEmptySubsequences: false)
			.filter { !context.conditions.contains($0.lowercased()) }

		return context.prefix + parts.joined(separator: "+")
	}

	// MARK: - Limit

	/// The website's `initLimit`: spreads `limit` suggestions over the categories, the same number for each where
	/// possible, with the last category taking what is left. Returns each category with its suggestion count.
	static func limit(_ sources: [Source], to limit: Int) -> [(Source, Int)] {
		let nonEmpty = sources.count { !$0.ranked.isEmpty }
		let total = sources.reduce(0) { $0 + $1.ranked.count }

		guard total > 0 else {
			return []
		}

		let minimum = (limit + nonEmpty - 1) / nonEmpty
		let maximum = max(min(total, limit), minimum)
		var limited: [(Source, Int)] = []

		for perSource in minimum...maximum {
			var remaining = limit

			limited = sources.enumerated().map { index, source in
				let sourceLimit = index == sources.count - 1 ? remaining : min(perSource, remaining)
				let count = min(sourceLimit, source.ranked.count)
				remaining = max(remaining - count, 0)

				return (source, count)
			}

			if remaining == 0 {
				return limited
			}
		}

		return limited
	}
}
