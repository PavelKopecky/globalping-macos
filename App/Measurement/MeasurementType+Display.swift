import GlobalpingKit

extension MeasurementType: @retroactive Identifiable {
	public var id: Self { self }

	var title: String {
		switch self {
			case .ping: "Ping"
			case .traceroute: "Traceroute"
			case .dns: "DNS"
			case .mtr: "MTR"
			case .http: "HTTP"
		}
	}

	/// What the type measures, for tooltips.
	var summary: String {
		switch self {
			case .ping: "Round-trip time and packet loss to the target"
			case .traceroute: "The route to the target, hop by hop"
			case .dns: "Resolve a name from each probe, optionally tracing the delegation"
			case .mtr: "The route to the target with loss and latency statistics for every hop"
			case .http: "Request a URL and time each phase of the response"
		}
	}

	var systemImage: String {
		switch self {
			case .ping: "dot.radiowaves.left.and.right"
			case .traceroute: "point.topleft.down.to.point.bottomright.curvepath"
			case .dns: "text.magnifyingglass"
			case .mtr: "chart.line.uptrend.xyaxis"
			case .http: "globe"
		}
	}

	/// What a probe's headline figure measures (see `ResultSummary`): the latency, or for DNS and HTTP the total
	/// query or request time.
	var headlineTitle: String {
		switch self {
			case .ping, .traceroute, .mtr: "Latency"
			case .dns, .http: "Total time"
		}
	}

	/// What the headline latency measures, in lowercase: `latency`, `query time`, `total time`.
	var latencyName: String {
		switch self {
			case .ping: "latency"
			case .traceroute, .mtr: "last-hop latency"
			case .dns: "query time"
			case .http: "total time"
		}
	}
}
