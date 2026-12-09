import Foundation

public enum TestStatus: String, Decodable, Sendable {
	case inProgress = "in-progress"
	case finished
	case failed
	case offline
}

/// The most likely source of a failed test, as classified by the API (experimental).
public enum FailureSource: String, Decodable, Sendable {
	case target
	case resolver
	case `internal`
}

/// The result of one probe's test. Only finished tests carry parsed values.
public enum TestResult: Sendable, Equatable {
	/// A running test. With `inProgressUpdates`, `rawOutput` holds the partial output.
	case inProgress(rawOutput: String)
	case finished(FinishedTestResult)
	case failed(rawOutput: String, failureSource: FailureSource?)
	/// The reused probe from a previous measurement was not available.
	case offline(rawOutput: String)

	public var status: TestStatus {
		switch self {
			case .inProgress: .inProgress
			case .finished: .finished
			case .failed: .failed
			case .offline: .offline
		}
	}

	public var rawOutput: String {
		switch self {
			case .inProgress(let rawOutput), .failed(let rawOutput, _), .offline(let rawOutput):
				rawOutput
			case .finished(let result):
				result.rawOutput
		}
	}

	private enum CodingKeys: String, CodingKey {
		case status
		case rawOutput
		case failureSource
	}

	init(from decoder: any Decoder, type: MeasurementType) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let status = try container.decode(TestStatus.self, forKey: .status)
		let rawOutput = try container.decode(String.self, forKey: .rawOutput)

		switch status {
			case .inProgress:
				self = .inProgress(rawOutput: rawOutput)
			case .failed:
				self = .failed(rawOutput: rawOutput, failureSource: try container.decodeIfPresent(FailureSource.self, forKey: .failureSource))
			case .offline:
				self = .offline(rawOutput: rawOutput)
			case .finished:
				self = .finished(try FinishedTestResult(from: decoder, type: type))
		}
	}
}

/// The parsed result of a finished test, by measurement type.
public enum FinishedTestResult: Sendable, Equatable {
	case ping(PingResult)
	case traceroute(TracerouteResult)
	case dns(DnsResult)
	case mtr(MtrResult)
	case http(HttpResult)

	public var rawOutput: String {
		switch self {
			case .ping(let result): result.rawOutput
			case .traceroute(let result): result.rawOutput
			case .dns(let result): result.rawOutput
			case .mtr(let result): result.rawOutput
			case .http(let result): result.rawOutput
		}
	}

	init(from decoder: any Decoder, type: MeasurementType) throws {
		self = switch type {
			case .ping: .ping(try PingResult(from: decoder))
			case .traceroute: .traceroute(try TracerouteResult(from: decoder))
			case .dns: .dns(try DnsResult(from: decoder))
			case .mtr: .mtr(try MtrResult(from: decoder))
			case .http: .http(try HttpResult(from: decoder))
		}
	}
}

/// The round-trip time of one packet, in milliseconds.
public struct PacketTiming: Decodable, Sendable, Hashable {
	public let rtt: Double
}

// MARK: - Ping

public struct PingResult: Decodable, Sendable, Equatable {
	public struct Stats: Decodable, Sendable, Hashable {
		/// Round-trip times in milliseconds; `nil` when no packet was received.
		public let min: Double?
		public let avg: Double?
		public let max: Double?
		public let total: Int
		public let rcv: Int
		public let drop: Int
		/// The percentage of dropped packets.
		public let loss: Double
	}

	public struct Timing: Decodable, Sendable, Hashable {
		public let rtt: Double
		/// Present for ICMP pings only.
		public let ttl: Int?
	}

	public let rawOutput: String
	public let resolvedAddress: String?
	public let resolvedHostname: String?
	public let stats: Stats
	public let timings: [Timing]
}

// MARK: - Traceroute

public struct TracerouteResult: Decodable, Sendable, Equatable {
	public struct Hop: Decodable, Sendable, Hashable {
		public let resolvedAddress: String?
		public let resolvedHostname: String?
		public let timings: [PacketTiming]
	}

	public let rawOutput: String
	public let resolvedAddress: String?
	public let resolvedHostname: String?
	public let hops: [Hop]
}

// MARK: - DNS

public struct DnsAnswer: Decodable, Sendable, Hashable {
	public let name: String
	public let type: String
	/// Time to live in seconds.
	public let ttl: Int
	public let recordClass: String
	public let value: String

	private enum CodingKeys: String, CodingKey {
		case name
		case type
		case ttl
		case recordClass = "class"
		case value
	}
}

/// One resolver's response: the whole result of a simple query, or one hop of a traced query.
public struct DnsResponse: Decodable, Sendable, Hashable {
	public struct Timings: Decodable, Sendable, Hashable {
		/// The query time in milliseconds.
		public let total: Double
	}

	/// The hostname or IP address of the resolver that answered.
	public let resolver: String
	public let answers: [DnsAnswer]
	public let timings: Timings
	/// The DNS response code. Always present for simple queries; trace hops may include it.
	public let statusCode: Int?
	public let statusCodeName: String?
}

public enum DnsResult: Sendable, Equatable {
	case simple(DnsResponse, rawOutput: String)
	/// The delegation path from the root servers, one hop per resolver.
	case trace(hops: [DnsResponse], rawOutput: String)

	public var rawOutput: String {
		switch self {
			case .simple(_, let rawOutput), .trace(_, let rawOutput): rawOutput
		}
	}

	/// The response that answered the query: the simple response, or the last trace hop.
	public var finalResponse: DnsResponse? {
		switch self {
			case .simple(let response, _): response
			case .trace(let hops, _): hops.last
		}
	}
}

extension DnsResult: Decodable {
	private enum CodingKeys: String, CodingKey {
		case rawOutput
		case hops
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let rawOutput = try container.decode(String.self, forKey: .rawOutput)

		if container.contains(.hops) {
			self = .trace(hops: try container.decode([DnsResponse].self, forKey: .hops), rawOutput: rawOutput)
		} else {
			self = .simple(try DnsResponse(from: decoder), rawOutput: rawOutput)
		}
	}
}

// MARK: - MTR

public struct MtrResult: Decodable, Sendable, Equatable {
	public struct Hop: Decodable, Sendable, Hashable {
		public let resolvedAddress: String?
		public let resolvedHostname: String?
		public let asn: [Int]
		public let stats: Stats
		public let timings: [PacketTiming]
	}

	public struct Stats: Decodable, Sendable, Hashable {
		/// Round-trip times and jitter in milliseconds; `nil` when no packet was received.
		public let min: Double?
		public let avg: Double?
		public let max: Double?
		public let stDev: Double?
		public let jMin: Double?
		public let jAvg: Double?
		public let jMax: Double?
		public let total: Int
		public let rcv: Int
		public let drop: Int
		/// The percentage of dropped packets.
		public let loss: Double
	}

	public let rawOutput: String
	public let resolvedAddress: String?
	public let resolvedHostname: String?
	public let hops: [Hop]
}

// MARK: - HTTP

/// A response header value. Headers with multiple values, such as `Set-Cookie`, are arrays.
public enum HttpHeaderValue: Sendable, Hashable {
	case single(String)
	case multiple([String])

	public var values: [String] {
		switch self {
			case .single(let value): [value]
			case .multiple(let values): values
		}
	}
}

extension HttpHeaderValue: Decodable {
	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()

		if let value = try? container.decode(String.self) {
			self = .single(value)
		} else {
			self = .multiple(try container.decode([String].self))
		}
	}
}

public struct HttpResult: Decodable, Sendable, Equatable {
	/// HTTP phase durations in milliseconds; each is `nil` when the phase did not happen.
	public struct Timings: Decodable, Sendable, Hashable {
		public let total: Int?
		public let dns: Int?
		public let tcp: Int?
		public let tls: Int?
		public let firstByte: Int?
		public let download: Int?

		public init(total: Int?, dns: Int?, tcp: Int?, tls: Int?, firstByte: Int?, download: Int?) {
			self.total = total
			self.dns = dns
			self.tcp = tcp
			self.tls = tls
			self.firstByte = firstByte
			self.download = download
		}
	}

	public let rawOutput: String
	public let rawHeaders: String
	/// The first 10 kB of the body, or `nil` when there was no body.
	public let rawBody: String?
	/// Whether `rawHeaders` or `rawBody` was cut off.
	public let truncated: Bool
	/// Header names are lowercase.
	public let headers: [String: HttpHeaderValue]
	public let statusCode: Int
	public let statusCodeName: String
	public let resolvedAddress: String?
	public let timings: Timings
	/// `nil` when no TLS certificate was available.
	public let tls: TlsCertificate?
}

public enum TlsKeyType: String, Decodable, Sendable {
	case rsa = "RSA"
	case ec = "EC"
}

public struct TlsCertificate: Decodable, Sendable, Hashable {
	/// The negotiated protocol version, such as `TLSv1.3`.
	public let `protocol`: String
	/// The OpenSSL name of the cipher suite.
	public let cipherName: String
	/// Whether a trusted authority signed the certificate.
	public let authorized: Bool
	/// Why the certificate was rejected when `authorized` is `false`.
	public let error: String?
	public let createdAt: Date
	public let expiresAt: Date
	/// Subject fields by their short names, such as `CN` and `alt`.
	public let subject: [String: String]
	/// Issuer fields by their short names, such as `C`, `O` and `CN`.
	public let issuer: [String: String]
	/// `nil` for unrecognized key types.
	public let keyType: TlsKeyType?
	public let keyBits: Int?
	/// Colon-separated hex.
	public let serialNumber: String
	/// SHA-256 of the DER-encoded certificate, colon-separated hex.
	public let fingerprint256: String
	public let publicKey: String?

	public var subjectCommonName: String? {
		subject["CN"]
	}

	/// The subject alternative names without their `DNS:` prefixes.
	public var subjectAlternativeNames: [String] {
		guard let alt = subject["alt"] else {
			return []
		}

		return alt.split(separator: ",").map { name in
			let trimmed = name.trimmingCharacters(in: .whitespaces)

			return trimmed.hasPrefix("DNS:") ? String(trimmed.dropFirst(4)) : trimmed
		}
	}

	public var issuerCommonName: String? {
		issuer["CN"]
	}

	public var issuerOrganization: String? {
		issuer["O"]
	}
}
