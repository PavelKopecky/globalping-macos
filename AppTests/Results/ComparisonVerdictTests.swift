import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// Which of two compared targets was faster: on how many of the probes that measured both, and by the median of
/// those probes' differences.
@Suite("Comparison verdict")
@MainActor
struct ComparisonVerdictTests {
	private typealias Result = MeasurementJSON.Result

	/// A ping comparison of `a.example` and `b.example`, the second on the first's probes, with these results.
	private func comparison(first: [Result]?, second: [Result]?) throws -> MeasurementRun {
		let requests = try MeasurementDraft(target: "a.example, b.example", location: "Europe", limit: 5).requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: TestClock.start, requests: [requests[0], requests[1].onProbes(of: "m1")])
		run.targets[0].id = "m1"
		run.targets[1].id = "m2"

		if let first {
			run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m1", target: "a.example", results: first))
		}

		if let second {
			run.targets[1].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m2", target: "b.example", results: second))
		}

		return run
	}

	private func pings(_ latencies: [Double]) -> [Result] {
		latencies.map { .ping(avg: $0) }
	}

	/// The text with the decimal separator of the current locale written as a point.
	private func plain(_ text: String) -> String {
		text.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
	}

	// MARK: - When there is a verdict

	@Test("There is no verdict until the comparison target has results")
	func noVerdictWithoutSecondTarget() throws {
		#expect(ComparisonVerdict(run: try comparison(first: pings([10, 20, 30]), second: nil)) == nil)
	}

	@Test("There is no verdict while either target is still in progress")
	func noVerdictWhileInProgress() throws {
		let secondRunning = try comparison(first: pings([10, 20, 30]), second: [.ping(avg: 22), .ping(avg: 32), .inProgress])
		let firstRunning = try comparison(first: [.ping(avg: 10), .inProgress, .ping(avg: 30)], second: pings([22, 32, 42]))

		#expect(ComparisonVerdict(run: secondRunning) == nil)
		#expect(ComparisonVerdict(run: firstRunning) == nil)
	}

	@Test("A single target has no verdict")
	func noVerdictForOneTarget() throws {
		let requests = try MeasurementDraft(target: "a.example", limit: 3).requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: TestClock.start, requests: requests)
		run.targets[0].id = "m1"
		run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m1", results: pings([10, 20, 30])))

		#expect(ComparisonVerdict(run: run) == nil)
	}

	@Test("Once both targets finished there is a verdict")
	func verdictOnceBothFinished() throws {
		#expect(ComparisonVerdict(run: try comparison(first: pings([10, 20, 30]), second: pings([22, 32, 42]))) != nil)
	}

	// MARK: - What it says

	@Test("The verdict names the faster first target, its wins and the median difference")
	func firstTargetFaster() throws {
		// Differences, second minus first: 12, −5, 15. The first wins on two probes; the median is 12 ms.
		let verdict = try #require(ComparisonVerdict(run: try comparison(first: pings([10, 20, 30]), second: pings([22, 15, 45]))))
		let text = plain(verdict.text)

		#expect(text.contains("a.example"))
		#expect(!text.contains("b.example"))
		#expect(text.contains("faster on 2 of 3 probes"))
		#expect(text.contains("median 12 ms faster"))
	}

	@Test("The verdict names the second target when it is the faster one")
	func secondTargetFaster() throws {
		// Differences, first minus second: 20, 30, −4. The second wins on two probes; the median is 20 ms.
		let verdict = try #require(ComparisonVerdict(run: try comparison(first: pings([40, 60, 16]), second: pings([20, 30, 20]))))
		let text = plain(verdict.text)

		#expect(text.contains("b.example"))
		#expect(!text.contains("a.example"))
		#expect(text.contains("faster on 2 of 3 probes"))
		#expect(text.contains("median 20 ms faster"))
	}

	@Test("The faster target is the one ahead at most probes, even when the other has the lower median of its own")
	func medianOfDifferencesNotDifferenceOfMedians() throws {
		// Own medians: first 30 ms, second 22 ms, which would call the second faster by 8 ms. Per probe, the
		// second is 12 ms slower at three of five probes: the first is faster, by a median of 12 ms.
		let run = try comparison(first: pings([10, 20, 30, 100, 110]), second: pings([22, 32, 42, 15, 16]))
		let verdict = try #require(ComparisonVerdict(run: run))
		let text = plain(verdict.text)

		#expect(text.contains("a.example"))
		#expect(!text.contains("b.example"))
		#expect(text.contains("faster on 3 of 5 probes"))
		#expect(text.contains("median 12 ms faster"))
		#expect(!text.contains("8 ms"))
	}

	@Test("The size is the median of the differences, not the difference of the medians")
	func sizeIsTheMedianOfDifferences() throws {
		// Differences, second minus first: 15, 20, 1; their median is 15 ms. The own medians, 20 and 31 ms, are 11 ms
		// apart.
		let verdict = try #require(ComparisonVerdict(run: try comparison(first: pings([10, 20, 30]), second: pings([25, 40, 31]))))
		let text = plain(verdict.text)

		#expect(text.contains("faster on 3 of 3 probes"))
		#expect(text.contains("median 15 ms faster"))
		#expect(!text.contains("11 ms"))
	}

	@Test("Only probes that measured both targets count")
	func onlyProbesWithBothCount() throws {
		let run = try comparison(first: pings([10, 20, 30]), second: [.ping(avg: 22), .failed(), .ping(avg: 42)])
		let verdict = try #require(ComparisonVerdict(run: run))
		let text = plain(verdict.text)

		#expect(text.contains("faster on 2 of 2 probes"))
		#expect(text.contains("median 12 ms faster"))
	}

	@Test("Probes offline for the comparison target don't count")
	func offlineProbesDontCount() throws {
		let run = try comparison(first: pings([10, 20, 30, 40]), second: [.ping(avg: 25), .offline, .ping(avg: 45), .ping(avg: 55)])
		let verdict = try #require(ComparisonVerdict(run: run))

		#expect(plain(verdict.text).contains("faster on 3 of 3 probes"))
	}

	@Test("A median difference that shows as zero is left out")
	func zeroMedianIsLeftOut() throws {
		// Differences, second minus first: 0.04, 0.04, 15. The median shows as 0.0 ms.
		let verdict = try #require(ComparisonVerdict(run: try comparison(first: pings([10, 20, 30]), second: pings([10.04, 20.04, 45]))))
		let text = plain(verdict.text)

		#expect(text.contains("a.example"))
		#expect(!text.contains("median"))
	}

	@Test("A median of ties is left out")
	func tiedMedianIsLeftOut() throws {
		let run = try comparison(first: pings([10, 20, 30]), second: pings([10, 20, 45]))

		if let verdict = ComparisonVerdict(run: run) {
			#expect(!plain(verdict.text).contains("median"))
		}
	}

	@Test("A small median difference shows with one decimal")
	func smallMedianWithDecimal() throws {
		// Differences, second minus first: 2.5, 2.5, 3. The median is 2.5 ms.
		let verdict = try #require(ComparisonVerdict(run: try comparison(first: pings([1, 2, 3]), second: pings([3.5, 4.5, 6]))))

		#expect(plain(verdict.text).contains("median 2.5 ms faster"))
	}
}
