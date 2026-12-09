import Foundation

/// One hop of a traceroute or MTR path, with the same fields for both so they share a hop table and chart.
public struct RouteHop: Sendable, Hashable, Identifiable {
	/// The hop's position on the path, from 1.
	public let number: Int
	public let hostname: String?
	public let address: String?
	/// MTR only: the autonomous systems announcing the address. Traceroute results carry no ASN.
	public let asns: [Int]
	/// Round-trip times of the replies, in milliseconds.
	public let rtts: [Double]
	/// Packets sent to the hop and replies received.
	public let sent: Int
	public let received: Int
	public let best: Double?
	public let average: Double?
	public let worst: Double?
	/// MTR only.
	public let standardDeviation: Double?
	/// MTR only: the mean difference between consecutive round-trip times.
	public let jitter: Double?

	public var id: Int {
		number
	}

	/// The share of packets without a reply, in percent; `nil` when nothing was sent.
	public var loss: Double? {
		sent > 0 ? Double(sent - received) / Double(sent) * 100 : nil
	}

	/// Whether no reply came back, which tools print as `*`.
	public var isSilent: Bool {
		received == 0
	}
}

extension TracerouteResult {
	/// The hops with their statistics. A traceroute hop lists only the replies it got, so the packets sent are taken
	/// to be the most replies any hop of the path got (the probe sends the same number to every hop).
	public var routeHops: [RouteHop] {
		let sent = max(hops.map(\.timings.count).max() ?? 0, 1)

		return hops.enumerated().map { index, hop in
			let rtts = hop.timings.map(\.rtt)

			return RouteHop(
				number: index + 1,
				hostname: hop.resolvedHostname,
				address: hop.resolvedAddress,
				asns: [],
				rtts: rtts,
				sent: sent,
				received: rtts.count,
				best: rtts.min(),
				average: rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count),
				worst: rtts.max(),
				standardDeviation: nil,
				jitter: nil
			)
		}
	}
}

extension MtrResult {
	/// The hops with the statistics MTR computed.
	public var routeHops: [RouteHop] {
		hops.enumerated().map { index, hop in
			RouteHop(
				number: index + 1,
				hostname: hop.resolvedHostname,
				address: hop.resolvedAddress,
				asns: hop.asn,
				rtts: hop.timings.map(\.rtt),
				sent: hop.stats.total,
				received: hop.stats.rcv,
				best: hop.stats.min,
				average: hop.stats.avg,
				worst: hop.stats.max,
				standardDeviation: hop.stats.stDev,
				jitter: hop.stats.jAvg
			)
		}
	}
}
