import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// How results write their figures and failures.
@Suite("Result formatting")
@MainActor
struct ResultFormattingTests {
	/// The text with the decimal separator of the current locale written as a point, so expectations read the same in
	/// every locale.
	private func plain(_ text: String) -> String {
		text.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
	}

	// MARK: - Latency

	@Test("Latencies below 10 ms show one decimal", arguments: [
		(3.14, "3.1"), (0.0, "0.0"), (0.26, "0.3"), (9.04, "9.0"), (5.0, "5.0"),
	])
	func latencyBelowTen(value: Double, text: String) {
		#expect(plain(value.formattedLatency) == text)
	}

	@Test("Latencies from 10 ms show whole milliseconds", arguments: [
		(10.0, "10"), (12.4, "12"), (12.6, "13"), (123.4, "123"), (999.0, "999"),
	])
	func latencyFromTen(value: Double, text: String) {
		#expect(plain(value.formattedLatency) == text)
	}

	// MARK: - Packet round-trip time

	@Test("Packet times show as ping prints them: three, two, one and no decimals", arguments: [
		(0.1234, "0.123"), (0.5, "0.500"), (5.671, "5.67"), (1.0, "1.00"), (12.34, "12.3"), (99.94, "99.9"), (123.4, "123"),
	])
	func packetRTT(value: Double, text: String) {
		#expect(plain(value.formattedPacketRTT) == text)
	}

	@Test("Packet times are not grouped")
	func packetRTTWithoutGrouping() {
		#expect(plain((1234.4).formattedPacketRTT) == "1234")
		#expect(plain((12345.0).formattedPacketRTT) == "12345")
	}

	// MARK: - Signed differences

	@Test("A negative difference has a typographic minus")
	func negativeDifference() {
		let text = (-12.0).formattedSigned { $0.formattedLatency }

		#expect(text == "\u{2212}12")
		#expect(!text.contains("-"))
	}

	@Test("A positive difference has a plus")
	func positiveDifference() {
		#expect(plain((1.8).formattedSigned { $0.formattedLatency }) == "+1.8")
		#expect((25.0).formattedSigned { $0.formattedLatency } == "+25")
	}

	@Test("A difference that shows as zero has no sign", arguments: [0.0, 0.04, -0.04, -0.0])
	func zeroDifference(value: Double) {
		let text = plain(value.formattedSigned { $0.formattedLatency })

		#expect(text == "0.0")
	}

	@Test("A whole-millisecond difference that rounds to zero has no sign")
	func zeroDifferenceInAnotherFormat() {
		let whole: (Double) -> String = { String(Int($0.rounded())) }

		#expect((0.3).formattedSigned(whole) == "0")
		#expect((-0.3).formattedSigned(whole) == "0")
	}

	@Test("The signed latency uses the latency's format")
	func signedLatency() {
		#expect((-12.0).formattedSignedLatency == "\u{2212}12")
		#expect(plain((1.84).formattedSignedLatency) == "+1.8")
		#expect(plain((0.02).formattedSignedLatency) == "0.0")
	}

	// MARK: - Percent

	@Test("Percents show whole numbers from 10 %", arguments: [
		(50.0, "50"), (12.4, "12"), (12.6, "13"), (100.0, "100"), (10.0, "10"),
	])
	func percentFromTen(value: Double, text: String) {
		#expect(plain(value.formattedPercent) == text)
	}

	@Test("Percents below 10 % show one decimal when there is a fraction", arguments: [
		(2.5, "2.5"), (0.26, "0.3"), (7.75, "7.8"),
	])
	func percentBelowTenWithFraction(value: Double, text: String) {
		#expect(plain(value.formattedPercent) == text)
	}

	@Test("Whole percents below 10 % show no decimal", arguments: [
		(0.0, "0"), (2.0, "2"), (5.0, "5"),
	])
	func wholePercentBelowTen(value: Double, text: String) {
		#expect(plain(value.formattedPercent) == text)
	}

	// MARK: - Failures

	@Test("A target that did not resolve reads as such")
	func unresolvedTarget() {
		let text = ResultText.failureDescription(source: .target, rawOutput: "queryA ENOTFOUND does-not-exist-gp-macos.jsdelivr.net")

		#expect(text == "Could not resolve does-not-exist-gp-macos.jsdelivr.net")
	}

	@Test("A target error follows its source with what the probe printed first")
	func targetError() {
		#expect(ResultText.failureDescription(source: .target, rawOutput: "ping: unknown host") == "Target error: ping: unknown host")
	}

	@Test("Only the first line the probe printed counts")
	func firstLineOnly() {
		let text = ResultText.failureDescription(source: .target, rawOutput: "ping: unknown host\nmore output\n")

		#expect(text == "Target error: ping: unknown host")
	}

	@Test("A DNS failure reads the first comment after dig's banner, without its semicolons")
	func digFailure() {
		let rawOutput = """
		; <<>> DiG 9.16.50-Debian <<>> -t A jsdelivr.com @93.184.215.14 -p 53 -4 +timeout=5 +tries=2 +nofail +nocookie +nosplit +nsid
		;; global options: +cmd
		;; connection timed out; no servers could be reached
		"""

		#expect(ResultText.failureDescription(source: .resolver, rawOutput: rawOutput) == "Resolver error: connection timed out; no servers could be reached")
	}

	@Test("A dig failure from the fixture reads the same way")
	func digFailureFromFixture() throws {
		let snapshot = try TestFixtures.snapshot("share/dns-timeout")
		let failures = snapshot.measurement.results.compactMap { item -> (FailureSource?, String)? in
			guard case .failed(let rawOutput, let source) = item.result else {
				return nil
			}

			return (source, rawOutput)
		}
		let failure = try #require(failures.first { $0.1.contains("connection timed out") })

		#expect(ResultText.failureDescription(source: failure.0, rawOutput: failure.1) == "Resolver error: connection timed out; no servers could be reached")
	}

	@Test("An internal error reads as such")
	func internalError() {
		#expect(ResultText.failureDescription(source: .internal, rawOutput: "something broke") == "Internal error")
	}

	// MARK: - Figure formats

	@Test("A figure's rounded value is the value its text shows", arguments: [
		(FigureFormat.latency, 3.14), (.latency, 9.96), (.latency, 12.6), (.latency, 0.04), (.latency, 456.5),
		(.percent, 2.46), (.percent, 12.4), (.percent, 0), (.percent, 7.0),
		(.latency, 12.5), (.percent, 12.5), (.count, 2.6), (.count, 3), (.count, 2.5),
		(.decimal, 2.5), (.decimal, 3),
	])
	func roundedMatchesText(format: FigureFormat, value: Double) throws {
		let digits = plain(format.text(value)).filter { $0.isNumber || $0 == "." || $0 == "-" || $0 == "\u{2212}" }
		let shown = try #require(Double(digits.replacingOccurrences(of: "\u{2212}", with: "-")))

		#expect(format.rounded(value) == shown)
	}

	@Test("A latency figure rounds as its text does")
	func latencyRounding() {
		#expect(FigureFormat.latency.rounded(3.14) == 3.1)
		#expect(FigureFormat.latency.rounded(12.6) == 13)
		#expect(plain(FigureFormat.latency.text(3.14)).contains("3.1"))
	}

	@Test("A percent figure rounds as its text does")
	func percentRounding() {
		#expect(FigureFormat.percent.rounded(2.46) == 2.5)
		#expect(FigureFormat.percent.rounded(12.4) == 12)
	}

	@Test("A count figure is a whole number")
	func countRounding() {
		#expect(FigureFormat.count.rounded(2.6) == 3)
		#expect(FigureFormat.count.rounded(2.4) == 2)
	}
}
