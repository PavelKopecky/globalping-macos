import Foundation

/// What the user filled in to run a measurement: the type, one target or two to compare, the location field, the
/// probe limit and each type's options. Options of every type are kept, so switching the type back and forth does
/// not lose them. `requests()` turns the draft into API requests.
public struct MeasurementDraft: Sendable, Hashable, Codable {
	/// The fields of the draft, for showing errors next to the control they belong to.
	public enum Field: Sendable, Hashable, CaseIterable {
		case target
		case location
		case limit
		case packets
		case `protocol`
		case port
		case ipVersion
		case queryType
		case resolver
		case trace
		case method
		case host
		case path
		case query
		case headers
	}

	/// A problem with the draft found before sending it.
	public struct Issue: Error, Sendable, Hashable {
		public let field: Field
		public let message: String

		public init(field: Field, message: String) {
			self.field = field
			self.message = message
		}
	}

	/// The most targets a draft can compare.
	public static let maximumTargets = 2
	/// The most `+`-combined filters the API accepts in one location.
	public static let maximumLocationFilters = 4
	/// The default probe limit, as on the website.
	public static let defaultLimit = 10

	public var type: MeasurementType
	/// One target, or two separated by a comma to compare them on the same probes.
	public var target: String
	/// Comma-separated magic locations; empty means anywhere.
	public var location: String
	/// The number of probes. Each probe runs one test per target.
	public var limit: Int
	/// `nil` leaves the IP version to the API (IPv4). Only sent when it applies (`usesIPVersion`).
	public var ipVersion: IPVersion?

	public var ping: PingOptions
	public var traceroute: TracerouteOptions
	public var dns: DnsOptions
	public var mtr: MtrOptions
	public var http: HttpOptions
	/// Extra HTTP request headers, one `Name: value` per line.
	public var httpHeaders: String

	/// A draft with the website's defaults: ping with 3 packets, ICMP for ping, traceroute and MTR, an `A` query
	/// over UDP for DNS, and an HTTPS `GET` for HTTP (the API itself defaults to `HEAD`).
	public init(type: MeasurementType = .ping, target: String = "", location: String = "", limit: Int = MeasurementDraft.defaultLimit) {
		self.type = type
		self.target = target
		self.location = location
		self.limit = limit
		self.ipVersion = nil
		self.ping = PingOptions(packets: 3, protocol: .icmp, port: 80)
		self.traceroute = TracerouteOptions(protocol: .icmp, port: 80)
		self.dns = DnsOptions(query: .init(type: .a), resolver: nil, protocol: .udp, port: 53, trace: false)
		self.mtr = MtrOptions(packets: 3, protocol: .icmp, port: 80)
		self.http = HttpOptions(request: .init(path: "/", method: .get), protocol: .https)
		self.httpHeaders = ""
	}

	/// The trimmed, non-empty comma-separated targets.
	public var targets: [String] {
		target.split(separator: ",")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
	}

	/// Whether the draft compares two targets.
	public var isComparison: Bool {
		targets.count > 1
	}

	/// The most tests the draft can use: one per probe and target. A count that would overflow saturates instead,
	/// since a typed limit's count is shown before `requests(maximumLimit:)` refuses the limit.
	public var maximumTestCount: Int {
		let (count, overflow) = limit.multipliedReportingOverflow(by: max(targets.count, 1))

		return overflow ? (limit < 0 ? .min : .max) : count
	}

	/// Whether the port applies to the chosen protocol; the API ignores it otherwise.
	public var usesPort: Bool {
		switch type {
			case .ping: ping.protocol == .tcp
			case .traceroute: traceroute.protocol == .tcp
			case .mtr: mtr.protocol != .icmp
			case .dns, .http: true
		}
	}

	/// Whether the IP version applies, so it is sent; the API rejects it otherwise. For DNS it applies to a resolver
	/// given by hostname. For the other types every target must be a hostname: comparison targets run on the first
	/// target's probes, which an IP target picks without regard to the IP version.
	public var usesIPVersion: Bool {
		switch type {
			case .dns:
				let resolver = dns.resolver?.trimmingCharacters(in: .whitespaces) ?? ""

				return !resolver.isEmpty && TargetKind(resolver) == .hostname
			case .ping, .traceroute, .mtr:
				return targets.allSatisfy { TargetKind($0) == .hostname }
			case .http:
				// A URL target sends its host.
				return targets.allSatisfy { TargetKind(Self.httpURL(from: $0)?.host ?? $0) == .hostname }
		}
	}

	/// The requests to send, one per target. The caller sends the first and runs the second on the first
	/// measurement's probes, by setting its `locations` to `.previousMeasurement(id:)`.
	///
	/// - Parameter maximumLimit: The most probes the caller may request: 50 anonymously.
	public func requests(maximumLimit: Int) throws(Issue) -> [MeasurementRequest] {
		let targets = targets

		guard !targets.isEmpty else {
			throw Issue(field: .target, message: "Enter a hostname or IP address.")
		}

		guard targets.count <= Self.maximumTargets else {
			throw Issue(field: .target, message: "Compare at most two targets.")
		}

		guard (1...maximumLimit).contains(limit) else {
			throw Issue(field: .limit, message: "Choose between 1 and \(maximumLimit) probes.")
		}

		let locations = LocationQuery.locations(from: location)

		if locations.contains(where: { ($0.magic?.split(separator: "+", omittingEmptySubsequences: false).count ?? 0) > Self.maximumLocationFilters }) {
			throw Issue(field: .location, message: "Combine at most \(Self.maximumLocationFilters) filters with “+” in one location.")
		}

		let headers = try parsedHeaders()

		return try targets.map { (target) throws(Issue) in
			try request(target: target, locations: locations, headers: headers)
		}
	}

	private func request(target rawTarget: String, locations: [MeasurementLocation], headers: [String: String]?) throws(Issue) -> MeasurementRequest {
		var target = rawTarget
		let options: MeasurementOptions

		switch type {
			case .ping:
				var ping = ping
				try Self.validatePackets(ping.packets)
				ping.port = usesPort ? try Self.validatedPort(ping.port) : nil
				ping.ipVersion = allowedIPVersion
				options = .ping(ping)
			case .traceroute:
				var traceroute = traceroute
				traceroute.port = usesPort ? try Self.validatedPort(traceroute.port) : nil
				traceroute.ipVersion = allowedIPVersion
				options = .traceroute(traceroute)
			case .dns:
				var dns = dns
				let resolver = dns.resolver?.trimmingCharacters(in: .whitespaces) ?? ""
				dns.resolver = resolver.isEmpty ? nil : resolver
				dns.port = try Self.validatedPort(dns.port)
				dns.ipVersion = allowedIPVersion
				options = .dns(dns)
			case .mtr:
				var mtr = mtr
				try Self.validatePackets(mtr.packets)
				mtr.port = usesPort ? try Self.validatedPort(mtr.port) : nil
				mtr.ipVersion = allowedIPVersion
				options = .mtr(mtr)
			case .http:
				var http = http
				var request = http.request ?? .init()

				// A pasted URL fills in the protocol, port, path and query.
				if let url = Self.httpURL(from: rawTarget) {
					target = url.host
					http.protocol = url.protocol
					http.port = url.port ?? http.port
					request.path = url.path
					request.query = url.query
				}

				request.host = Self.nonEmpty(request.host)
				request.path = Self.nonEmpty(request.path)
				request.query = Self.nonEmpty(request.query)
				request.headers = headers
				http.request = request

				let resolver = http.resolver?.trimmingCharacters(in: .whitespaces) ?? ""
				http.resolver = resolver.isEmpty ? nil : resolver
				http.port = try Self.validatedPort(http.port)
				http.ipVersion = allowedIPVersion
				options = .http(http)
		}

		return MeasurementRequest(target: target, options: options, locations: .list(locations), limit: limit, inProgressUpdates: true)
	}

	private var allowedIPVersion: IPVersion? {
		usesIPVersion ? ipVersion : nil
	}

	private func parsedHeaders() throws(Issue) -> [String: String]? {
		guard type == .http else {
			return nil
		}

		var headers: [String: String] = [:]

		for line in httpHeaders.split(whereSeparator: \.isNewline) {
			let trimmed = line.trimmingCharacters(in: .whitespaces)

			if trimmed.isEmpty {
				continue
			}

			guard let colon = trimmed.firstIndex(of: ":"), colon != trimmed.startIndex else {
				throw Issue(field: .headers, message: "Write each header as “Name: value”.")
			}

			let name = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
			let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
			headers[name] = value
		}

		return headers.isEmpty ? nil : headers
	}

	private static func validatePackets(_ packets: Int?) throws(Issue) {
		if let packets, !(1...16).contains(packets) {
			throw Issue(field: .packets, message: "Send between 1 and 16 packets.")
		}
	}

	private static func validatedPort(_ port: Int?) throws(Issue) -> Int? {
		if let port, !(0...65535).contains(port) {
			throw Issue(field: .port, message: "Use a port between 0 and 65535.")
		}

		return port
	}

	private static func nonEmpty(_ value: String?) -> String? {
		guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
			return nil
		}

		return value
	}

	/// The parts of an `http://` or `https://` URL that map to HTTP options.
	struct HTTPURL: Hashable {
		var host: String
		var `protocol`: HttpProtocol
		var port: Int?
		var path: String?
		var query: String?
	}

	static func httpURL(from target: String) -> HTTPURL? {
		guard
			let components = URLComponents(string: target),
			let scheme = components.scheme?.lowercased(),
			scheme == "http" || scheme == "https",
			let host = components.host, !host.isEmpty
		else {
			return nil
		}

		return HTTPURL(
			// The target is the address itself, without the URL's brackets, so it is recognised as one.
			host: host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host,
			protocol: scheme == "http" ? .http : .https,
			port: components.port,
			path: components.percentEncodedPath.isEmpty ? nil : components.percentEncodedPath,
			query: components.percentEncodedQuery
		)
	}
}

extension MeasurementDraft.HTTPURL {
	/// The URL `target` is requested at with `options`; `nil` over HTTP/2, which has no URL scheme.
	init?(target: String, options: HttpOptions) {
		let `protocol` = options.protocol ?? .https

		guard `protocol` != .http2 else {
			return nil
		}

		self.init(host: target, protocol: `protocol`, port: options.port, path: options.request?.path, query: options.request?.query)
	}

	/// The URL as the target field takes it, which `MeasurementDraft.httpURL(from:)` reads back to a request the
	/// probe sends to the same URL, except that commas are encoded so they don't separate targets. The path and query
	/// are joined as the probe joins them.
	var text: String {
		let scheme = `protocol` == .http ? "http" : "https"
		let host = TargetKind(host) == .ipv6 ? "[\(host)]" : host
		let port = port.map { ":\($0)" } ?? ""
		let path = path.map { $0.hasPrefix("/") ? $0 : "/\($0)" } ?? ""
		let query = query.map { $0.hasPrefix("?") ? $0 : "?\($0)" } ?? ""

		return "\(scheme)://\(host)\(port)\(path)\(query)".replacing(",", with: "%2C")
	}
}

extension MeasurementDraft.Field {
	/// The field a parameter of an API `validation_error` belongs to, such as `target`, `locations.0.magic` or
	/// `measurementOptions.request.headers.accept`; `nil` for parameters without a field of their own.
	public init?(apiParameter parameter: String) {
		let path = parameter.split(separator: ".").map(String.init)

		switch path.first {
			case "target": self = .target
			case "locations": self = .location
			case "limit": self = .limit
			case "measurementOptions":
				let option = Array(path.dropFirst())

				switch option.first {
					case "packets": self = .packets
					case "protocol": self = .protocol
					case "port": self = .port
					case "ipVersion": self = .ipVersion
					case "resolver": self = .resolver
					case "trace": self = .trace
					case "query": self = .queryType
					case "request":
						switch option.dropFirst().first {
							case "method": self = .method
							case "host": self = .host
							case "path": self = .path
							case "query": self = .query
							case "headers": self = .headers
							default: return nil
						}
					default: return nil
				}
			default: return nil
		}
	}

	/// Groups the parameters of an API `validation_error` by field. Messages of parameters without a field are
	/// returned separately.
	public static func issues(fromValidationParameters parameters: [String: String]) -> (byField: [Self: String], other: [String]) {
		var byField: [Self: String] = [:]
		var other: [String] = []

		for (parameter, message) in parameters.sorted(by: { $0.key < $1.key }) {
			let message = Self.readableMessage(message)

			if let field = Self(apiParameter: parameter) {
				byField[field] = byField[field].map { "\($0) \(message)" } ?? message
			} else {
				other.append(message)
			}
		}

		return (byField, other)
	}

	/// Joi messages quote the parameter path, as in `"target" does not match any of the allowed types`; the
	/// field shows next to its control, so the quotes are dropped and the message is capitalised.
	static func readableMessage(_ message: String) -> String {
		var text = message.replacing(/\\?"([^"\\]+)\\?"/) { match in String(match.1.split(separator: ".").last ?? "") }
		text = text.trimmingCharacters(in: .whitespaces)

		if let first = text.first {
			text = first.uppercased() + text.dropFirst()
		}

		return text.hasSuffix(".") ? text : text + "."
	}
}

/// Whether a target is an IP address or a hostname, which decides whether an IP version may be sent.
public enum TargetKind: Sendable, Equatable {
	case ipv4
	case ipv6
	case hostname

	public init(_ target: String) {
		var ipv4 = in_addr()
		var ipv6 = in6_addr()

		if inet_pton(AF_INET, target, &ipv4) == 1 {
			self = .ipv4
		} else if inet_pton(AF_INET6, target, &ipv6) == 1 {
			self = .ipv6
		} else {
			self = .hostname
		}
	}
}
