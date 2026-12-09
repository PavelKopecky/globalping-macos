import Foundation

/// An sRGB colour with 8-bit channels.
public struct SRGBColor: Sendable, Hashable, CustomStringConvertible {
	public let red: UInt8
	public let green: UInt8
	public let blue: UInt8

	public init(red: UInt8, green: UInt8, blue: UInt8) {
		self.red = red
		self.green = green
		self.blue = blue
	}

	/// Creates a colour from a literal `#rrggbb` string.
	public init(hex: StaticString) {
		let string = hex.description
		precondition(string.count == 7 && string.hasPrefix("#"), "Expected #rrggbb, got \(string)")

		let value = UInt32(string.dropFirst(), radix: 16)!
		self.init(red: UInt8(value >> 16 & 0xff), green: UInt8(value >> 8 & 0xff), blue: UInt8(value & 0xff))
	}

	/// Lowercase `#rrggbb`.
	public var description: String {
		String(format: "#%02x%02x%02x", red, green, blue)
	}
}

/// The latency colour scale of the globalping.io map and tables, ported from `getGpProbeStatusColor`
/// and `getGpTargetStatusColor`.
public enum LatencyScale {
	public static let fast = SRGBColor(hex: "#17d4a7")
	public static let medium = SRGBColor(hex: "#ffb800")
	public static let slow = SRGBColor(hex: "#e64e3d")

	/// The website's colours for results without a latency value.
	public static let pendingColor = SRGBColor(hex: "#c0c0c0")
	public static let unavailableColor = SRGBColor(hex: "#17233a")
	public static let errorColor = SRGBColor(hex: "#9b51e0")

	/// Latencies at or below this many milliseconds get the fastest colour.
	public static let minimumLatency = 5.0

	/// Latencies at or above this many milliseconds get the slowest colour: 1000 ms for HTTP, 200 ms otherwise.
	public static func maximumLatency(for type: MeasurementType) -> Double {
		type == .http ? 1000 : 200
	}

	/// How a result should be coloured. Views map the non-latency tones to their own adaptive colours.
	public enum Tone: Sendable, Hashable {
		/// The test is still running.
		case pending
		/// The test failed, went offline, or finished without a timing.
		case unavailable
		/// The test finished with a DNS or HTTP error status.
		case error
		case latency(SRGBColor)

		/// The colour the website uses for this tone.
		public var websiteColor: SRGBColor {
			switch self {
				case .pending: LatencyScale.pendingColor
				case .unavailable: LatencyScale.unavailableColor
				case .error: LatencyScale.errorColor
				case .latency(let color): color
			}
		}
	}

	public static func tone(for summary: ResultSummary, type: MeasurementType) -> Tone {
		if summary.errorStatus != nil {
			return .error
		}

		return switch summary.headline {
			case .inProgress: .pending
			case .noTiming, .failed, .offline: .unavailable
			case .latency(let value, _): .latency(color(forLatency: value, maximum: maximumLatency(for: type)))
		}
	}

	/// Interpolates fast → medium → slow. The website truncates the latency to whole milliseconds first.
	public static func color(forLatency latency: Double, maximum: Double = 200) -> SRGBColor {
		let milliseconds = latency.rounded(.towardZero)

		if milliseconds <= minimumLatency {
			return fast
		}

		if milliseconds >= maximum {
			return slow
		}

		let quotient = milliseconds / maximum

		return quotient >= 0.5
			? interpolate(medium, slow, (quotient - 0.5) * 2)
			: interpolate(fast, medium, quotient * 2)
	}

	private static func interpolate(_ start: SRGBColor, _ end: SRGBColor, _ quotient: Double) -> SRGBColor {
		func channel(_ start: UInt8, _ end: UInt8) -> UInt8 {
			UInt8((Double(start) * (1 - quotient) + Double(end) * quotient).rounded(.down))
		}

		return SRGBColor(
			red: channel(start.red, end.red),
			green: channel(start.green, end.green),
			blue: channel(start.blue, end.blue)
		)
	}
}
