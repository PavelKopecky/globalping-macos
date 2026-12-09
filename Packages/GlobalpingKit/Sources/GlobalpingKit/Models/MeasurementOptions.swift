import Foundation

public enum MeasurementType: String, Codable, Sendable, CaseIterable {
	case ping
	case traceroute
	case dns
	case mtr
	case http

	/// Whether its tests send a number of packets and report how many were lost: ping and MTR.
	public var measuresPacketLoss: Bool {
		self == .ping || self == .mtr
	}
}

public enum IPVersion: Int, Codable, Sendable, CaseIterable {
	case v4 = 4
	case v6 = 6
}

public enum PingProtocol: String, Codable, Sendable, CaseIterable {
	case icmp = "ICMP"
	case tcp = "TCP"
}

/// The transport protocol for traceroute and MTR tests.
public enum TraceProtocol: String, Codable, Sendable, CaseIterable {
	case icmp = "ICMP"
	case tcp = "TCP"
	case udp = "UDP"
}

public enum DnsProtocol: String, Codable, Sendable, CaseIterable {
	case tcp = "TCP"
	case udp = "UDP"
}

public enum DnsQueryType: String, Codable, Sendable, CaseIterable {
	case a = "A"
	case aaaa = "AAAA"
	case any = "ANY"
	case cname = "CNAME"
	case dnskey = "DNSKEY"
	case ds = "DS"
	case https = "HTTPS"
	case mx = "MX"
	case ns = "NS"
	case nsec = "NSEC"
	case ptr = "PTR"
	case rrsig = "RRSIG"
	case soa = "SOA"
	case txt = "TXT"
	case srv = "SRV"
	case svcb = "SVCB"
}

public enum HttpProtocol: String, Codable, Sendable, CaseIterable {
	case http = "HTTP"
	case https = "HTTPS"
	case http2 = "HTTP2"
}

public enum HttpMethod: String, Codable, Sendable, CaseIterable {
	case head = "HEAD"
	case get = "GET"
	case options = "OPTIONS"
}

/// Options for a ping test. Unset values are omitted so the API applies its defaults.
public struct PingOptions: Codable, Sendable, Hashable {
	public var packets: Int?
	public var `protocol`: PingProtocol?
	public var port: Int?
	public var ipVersion: IPVersion?

	public init(packets: Int? = nil, protocol: PingProtocol? = nil, port: Int? = nil, ipVersion: IPVersion? = nil) {
		self.packets = packets
		self.protocol = `protocol`
		self.port = port
		self.ipVersion = ipVersion
	}
}

public struct TracerouteOptions: Codable, Sendable, Hashable {
	public var `protocol`: TraceProtocol?
	public var port: Int?
	public var ipVersion: IPVersion?

	public init(protocol: TraceProtocol? = nil, port: Int? = nil, ipVersion: IPVersion? = nil) {
		self.protocol = `protocol`
		self.port = port
		self.ipVersion = ipVersion
	}
}

public struct DnsOptions: Codable, Sendable, Hashable {
	public struct Query: Codable, Sendable, Hashable {
		public var type: DnsQueryType?

		public init(type: DnsQueryType? = nil) {
			self.type = type
		}
	}

	public var query: Query?
	/// An IPv4 or IPv6 address or a hostname of the resolver. Defaults to the probe's system resolver.
	public var resolver: String?
	public var `protocol`: DnsProtocol?
	public var port: Int?
	public var ipVersion: IPVersion?
	public var trace: Bool?

	public init(
		query: Query? = nil,
		resolver: String? = nil,
		protocol: DnsProtocol? = nil,
		port: Int? = nil,
		ipVersion: IPVersion? = nil,
		trace: Bool? = nil
	) {
		self.query = query
		self.resolver = resolver
		self.protocol = `protocol`
		self.port = port
		self.ipVersion = ipVersion
		self.trace = trace
	}
}

public struct MtrOptions: Codable, Sendable, Hashable {
	public var packets: Int?
	public var `protocol`: TraceProtocol?
	public var port: Int?
	public var ipVersion: IPVersion?

	public init(packets: Int? = nil, protocol: TraceProtocol? = nil, port: Int? = nil, ipVersion: IPVersion? = nil) {
		self.packets = packets
		self.protocol = `protocol`
		self.port = port
		self.ipVersion = ipVersion
	}
}

public struct HttpOptions: Codable, Sendable, Hashable {
	public struct Request: Codable, Sendable, Hashable {
		/// Overrides the `Host` header. Defaults to the target.
		public var host: String?
		public var path: String?
		public var query: String?
		public var method: HttpMethod?
		/// Additional request headers. `Host` and `User-Agent` are reserved by the API.
		public var headers: [String: String]?

		public init(
			host: String? = nil,
			path: String? = nil,
			query: String? = nil,
			method: HttpMethod? = nil,
			headers: [String: String]? = nil
		) {
			self.host = host
			self.path = path
			self.query = query
			self.method = method
			self.headers = headers
		}
	}

	public var request: Request?
	/// An IPv4 or IPv6 address of the resolver. Defaults to the probe's system resolver.
	public var resolver: String?
	public var `protocol`: HttpProtocol?
	public var port: Int?
	public var ipVersion: IPVersion?

	public init(
		request: Request? = nil,
		resolver: String? = nil,
		protocol: HttpProtocol? = nil,
		port: Int? = nil,
		ipVersion: IPVersion? = nil
	) {
		self.request = request
		self.resolver = resolver
		self.protocol = `protocol`
		self.port = port
		self.ipVersion = ipVersion
	}
}

/// The measurement type together with its type-specific options.
public enum MeasurementOptions: Sendable, Hashable {
	case ping(PingOptions)
	case traceroute(TracerouteOptions)
	case dns(DnsOptions)
	case mtr(MtrOptions)
	case http(HttpOptions)

	public var type: MeasurementType {
		switch self {
			case .ping: .ping
			case .traceroute: .traceroute
			case .dns: .dns
			case .mtr: .mtr
			case .http: .http
		}
	}

	/// Whether a DNS measurement traces the delegation path, which changes the result shape.
	public var isDnsTrace: Bool {
		if case .dns(let options) = self {
			return options.trace == true
		}

		return false
	}

	func encodeOptions<Key: CodingKey>(to container: inout KeyedEncodingContainer<Key>, forKey key: Key) throws {
		switch self {
			case .ping(let options): try container.encode(options, forKey: key)
			case .traceroute(let options): try container.encode(options, forKey: key)
			case .dns(let options): try container.encode(options, forKey: key)
			case .mtr(let options): try container.encode(options, forKey: key)
			case .http(let options): try container.encode(options, forKey: key)
		}
	}

	static func decodeIfPresent<Key: CodingKey>(
		for type: MeasurementType,
		from container: KeyedDecodingContainer<Key>,
		forKey key: Key
	) throws -> MeasurementOptions? {
		guard container.contains(key) else {
			return nil
		}

		return switch type {
			case .ping: .ping(try container.decode(PingOptions.self, forKey: key))
			case .traceroute: .traceroute(try container.decode(TracerouteOptions.self, forKey: key))
			case .dns: .dns(try container.decode(DnsOptions.self, forKey: key))
			case .mtr: .mtr(try container.decode(MtrOptions.self, forKey: key))
			case .http: .http(try container.decode(HttpOptions.self, forKey: key))
		}
	}
}
