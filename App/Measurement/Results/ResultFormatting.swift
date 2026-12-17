import AppKit
import GlobalpingKit
import SwiftUI

extension ProbeLocation {
	/// The country's flag emoji, from its two-letter code.
	var flag: String {
		country.uppercased().unicodeScalars
			.compactMap { Unicode.Scalar(127_397 + $0.value) }
			.map(String.init)
			.joined()
	}

	var countryName: String {
		LocationCatalog.countryName(code: country) ?? country
	}

	/// `City, Country`, or `City, State` in the US.
	var placeName: String {
		if let state, country == "US" {
			return "\(city), \(LocationCatalog.stateName(code: state) ?? state)"
		}

		return "\(city), \(countryName)"
	}

	/// `Network · AS123`.
	var networkName: String {
		"\(network) · AS\(asn)"
	}
}

extension Optional where Wrapped == Double {
	/// A latency without its unit, or an en dash when there is none.
	var latencyText: String {
		map(\.formattedLatency) ?? "–"
	}
}

extension Double {
	/// A latency in milliseconds without the unit: one decimal below 10 ms, whole milliseconds from there.
	var formattedLatency: String {
		FigureFormat.latency.text(self)
	}

	/// A packet's round-trip time without its unit, as ping prints it: three decimals below 1 ms, two below 10 ms, one
	/// below 100 ms and whole milliseconds from there, without grouping.
	var formattedPacketRTT: String {
		let decimals = switch self {
			case ..<1: 3
			case ..<10: 2
			case ..<100: 1
			default: 0
		}

		return formatted(.number.precision(.fractionLength(decimals)).grouping(.never))
	}

	/// A latency difference without its unit, signed with a typographic minus: `+1,8` or `−12`.
	var formattedSignedLatency: String {
		formattedSigned(\.formattedLatency)
	}

	/// A difference in the given format of its magnitude, signed with a typographic minus: `+1,8` or `−12`. One that
	/// shows as zero has no sign.
	func formattedSigned(_ format: (Double) -> String) -> String {
		let magnitude = format(abs(self))

		guard magnitude != format(0) else {
			return magnitude
		}

		return (self > 0 ? "+" : "−") + magnitude
	}

	/// A percentage without its unit: whole percents, one decimal below 10 % when there is a fraction.
	var formattedPercent: String {
		FigureFormat.percent.text(self)
	}
}

extension FailureSource? {
	/// Why a test failed, as the website words it (`getGpFailureStatusText`).
	var failureText: String {
		switch self {
			case .target: "Target error"
			case .resolver: "Resolver error"
			case .internal: "Internal error"
			case nil: "Error"
		}
	}
}

/// Plain-text renderings of results, for copying and for one-line summaries.
enum ResultText {
	/// Why a test failed, in one line: `Internal error`, or for an error of the target or resolver what the probe
	/// printed first. A name that did not resolve reads `Could not resolve example.com`; anything else follows the
	/// source, such as `Target error: ping: unknown host`. `dig` prints its errors as comments after its banner, so
	/// for DNS the first comment that is not the banner counts, without its semicolons:
	/// `Resolver error: connection timed out; no servers could be reached`.
	static func failureDescription(source: FailureSource?, rawOutput: String) -> String {
		let firstLine = rawOutput.split(whereSeparator: \.isNewline).lazy
			.map { line in
				guard line.hasPrefix(";") else {
					return String(line)
				}

				let comment = line.drop { $0 == ";" }.trimmingCharacters(in: .whitespaces)

				return comment.hasPrefix("<<>> DiG") || comment.hasPrefix("global options:") ? "" : comment
			}
			.first { !$0.isEmpty }

		guard source != .internal, let firstLine else {
			return source.failureText
		}

		// `ping: example.com: Name or service not known`; traceroute and MTR print it without their name.
		if let match = firstLine.wholeMatch(of: /(?:\w+: )?(\S+): Name or service not known/) {
			return "Could not resolve \(match.1)"
		}

		// HTTP: Node's `queryA ENOTFOUND example.com`, or `getaddrinfo ENOTFOUND example.com`.
		if let match = firstLine.wholeMatch(of: /\w+ ENOTFOUND (\S+)/) {
			return "Could not resolve \(match.1)"
		}

		return "\(source.failureText): \(firstLine)"
	}

	/// Every probe's raw output under a heading with its location, for each target.
	static func rawOutput(of run: MeasurementRun, rows: [MeasurementRun.ProbeRow]) -> String {
		rows.map { row in
			let heading = "> \(row.probe.location.placeName) · \(row.probe.location.networkName)"
			let outputs = zip(run.targets, row.results).map { target, result in
				let output = result?.rawOutput ?? ""

				return run.isComparison ? "\(target.target):\n\(output)" : output
			}

			return ([heading] + outputs).joined(separator: "\n")
		}
		.joined(separator: "\n\n")
	}

	/// The measurement's link on globalping.io, which shows the same results.
	static func websiteURL(of run: MeasurementRun) -> URL? {
		MeasurementShare.link(measurementIDs: run.targets.compactMap(\.id))
	}

	@MainActor
	static func copy(_ text: String) {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(text, forType: .string)
	}
}

/// How a figure is written, and the value it then shows, which is what two figures side by side are compared by.
enum FigureFormat {
	/// One decimal below 10 ms, whole milliseconds from there.
	case latency
	/// Whole percents, one decimal below 10 % when there is a fraction.
	case percent
	/// A whole number.
	case count
	/// A number with a decimal when it has one, such as a median of counts.
	case decimal

	/// The decimals of a value: the figure is rounded to them.
	private func fractionLength(_ value: Double) -> ClosedRange<Int> {
		switch self {
			case .latency: value < 10 ? 1...1 : 0...0
			case .percent: value < 10 && value > 0 ? 0...1 : 0...0
			case .count: 0...0
			case .decimal: 0...1
		}
	}

	func text(_ value: Double) -> String {
		value.formatted(.number.precision(.fractionLength(fractionLength(value))))
	}

	/// The value as its text shows it. Number formatting rounds a half to the even digit, so this does too.
	func rounded(_ value: Double) -> Double {
		let scale = pow(10, Double(fractionLength(value).upperBound))

		return (value * scale).rounded(.toNearestOrEven) / scale
	}
}
