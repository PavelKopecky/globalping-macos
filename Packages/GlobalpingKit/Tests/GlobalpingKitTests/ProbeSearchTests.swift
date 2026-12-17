import Foundation
import Testing
@testable import GlobalpingKit

@Suite("Probe search")
struct ProbeSearchTests {
	private func row(
		city: String = "Frankfurt",
		country: String = "DE",
		state: String? = nil,
		continent: ContinentCode = .europe,
		region: String = "Western Europe",
		network: String = "Deutsche Telekom AG",
		asn: Int = 3320,
		results: [TestResult?] = [.inProgress(rawOutput: "")]
	) -> MeasurementRun.ProbeRow {
		let location = ProbeLocation(
			continent: continent,
			region: region,
			country: country,
			state: state,
			city: city,
			asn: asn,
			network: network,
			latitude: 0,
			longitude: 0
		)

		return MeasurementRun.ProbeRow(id: 0, probe: MeasurementProbe(location: location, tags: [], resolvers: []), results: results)
	}

	private func matches(_ text: String, _ row: MeasurementRun.ProbeRow) -> Bool {
		ProbeSearch(text).matches(row)
	}

	@Test func emptyTextMatchesEveryProbe() {
		let search = ProbeSearch(" \n ")

		#expect(search.isEmpty)
		#expect(search.matches(row()))
		#expect(search.ranges(in: "anything").isEmpty)
	}

	@Test func matchesTheLocationsNamesAndCodes() {
		let frankfurt = row()

		for text in ["frankfurt", "Germany", "de", "telekom", "AS3320", "3320", "europe", "western"] {
			#expect(matches(text, frankfurt), "\(text)")
		}

		#expect(!matches("paris", frankfurt))
	}

	@Test func matchesAUSProbesStateAndCountry() {
		let austin = row(city: "Austin", country: "US", state: "TX", continent: .northAmerica, region: "Northern America")

		#expect(matches("texas", austin))
		#expect(matches("tx", austin))
		#expect(matches("united states", austin))
		#expect(matches("north america", austin))
	}

	@Test func ignoresCaseAndDiacritics() {
		let zurich = row(city: "Zürich", country: "CH")

		#expect(matches("zurich", zurich))
		#expect(matches("ZÜRICH", zurich))
		#expect(ProbeSearch("ZURICH").ranges(in: "Zürich, Switzerland").map { "Zürich, Switzerland"[$0] } == ["Zürich"])
	}

	@Test func everyWordMustMatchTheLocationOrTheOutput() {
		let probe = row(results: [.failed(rawOutput: "ping: 192.0.2.1: Name or service not known", failureSource: nil)])

		#expect(matches("192.0.2.1", probe))
		#expect(matches("frankfurt 192.0.2.1", probe))
		#expect(!matches("frankfurt 198.51.100.1", probe))
		#expect(!matches("paris 192.0.2.1", probe))
	}

	@Test func matchesTheOutputOfAnyComparedTarget() {
		let probe = row(results: [.inProgress(rawOutput: "PING a.example"), .offline(rawOutput: "probe b.example offline"), nil])

		#expect(matches("a.example", probe))
		#expect(matches("b.example", probe))
		#expect(!matches("c.example", probe))
	}

	@Test func matchesAFinishedTestsRawOutput() throws {
		let measurement = try Fixtures.measurement("live/ping")
		let result = try #require(measurement.results.first)
		let probe = MeasurementRun.ProbeRow(id: 0, probe: result.probe, results: [result.result])
		let word = try #require(result.result.rawOutput.split(separator: " ").first.map(String.init))

		#expect(matches(word, probe))
	}

	@Test func rangesAreInOrderAndMergedWhereTheyOverlap() {
		let text = "PING example.com (192.0.2.1): example"
		let ranges = ProbeSearch("ample exam ping").ranges(in: text)

		#expect(ranges.map { text[$0] } == ["PING", "example", "example"])
	}
}
