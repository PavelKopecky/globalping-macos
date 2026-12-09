import Foundation

/// Per-packet results parsed from ping `rawOutput`, ported from `parseGpRawOutputForTimings`.
/// Use it for in-progress tests, whose parsed `timings` are not available yet.
public struct PingRawOutput: Sendable, Hashable {
	public enum Packet: Sendable, Hashable {
		case reply(rtt: Double)
		case noReply
	}

	/// Indexed by sequence number minus one. `nil` marks a sequence number that has not been reported.
	public let packets: [Packet?]

	/// The highest reported sequence number.
	public var totalCount: Int {
		packets.count
	}

	public init(packets: [Packet?]) {
		self.packets = packets
	}

	// Building a pattern costs far more than matching a few lines with it, and each table row parses its output on
	// every update, so the patterns are built once.
	nonisolated(unsafe) private static let replyPattern = /(?:icmp_seq|tcp_conn)=(\d+).*time=(\d+(?:\.\d+)?)/
	nonisolated(unsafe) private static let sequencePattern = /(?:icmp_seq|tcp_conn)=(\d+)/

	/// Parses the lines between the `PING` header and the `---` statistics line.
	/// A reply line (`icmp_seq=N … time=X`) wins over a no-reply line for the same sequence number.
	public init(parsing rawOutput: String) {
		var packets: [Packet?] = []

		func set(_ packet: Packet, sequence: Int, overwrite: Bool) {
			guard sequence >= 1 else {
				return
			}

			if packets.count < sequence {
				packets.append(contentsOf: Array(repeating: nil, count: sequence - packets.count))
			}

			if overwrite || packets[sequence - 1] == nil {
				packets[sequence - 1] = packet
			}
		}

		for line in rawOutput.split(separator: "\n").dropFirst() {
			if line.contains("---") {
				break
			}

			if let match = line.firstMatch(of: Self.replyPattern), let sequence = Int(match.1), let rtt = Double(match.2) {
				set(.reply(rtt: rtt), sequence: sequence, overwrite: true)
			} else if let match = line.firstMatch(of: Self.sequencePattern), let sequence = Int(match.1) {
				set(.noReply, sequence: sequence, overwrite: false)
			}
		}

		self.packets = packets
	}
}
