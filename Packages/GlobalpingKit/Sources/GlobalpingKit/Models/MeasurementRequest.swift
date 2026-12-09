import Foundation

public enum ContinentCode: String, Codable, Sendable, CaseIterable {
	case africa = "AF"
	case antarctica = "AN"
	case asia = "AS"
	case europe = "EU"
	case northAmerica = "NA"
	case oceania = "OC"
	case southAmerica = "SA"
}

/// One location from which the API selects probes. Set one or more fields, or use `magic` for fuzzy matching.
public struct MeasurementLocation: Codable, Sendable, Hashable {
	public var continent: ContinentCode?
	public var region: String?
	public var country: String?
	public var state: String?
	public var city: String?
	public var asn: Int?
	public var network: String?
	public var tags: [String]?
	/// A free-form filter matched against all location fields, such as `Berlin+Germany` or `AS13335`.
	public var magic: String?
	/// The maximum number of probes for this location. Mutually exclusive with the request-wide limit.
	public var limit: Int?

	public init(
		continent: ContinentCode? = nil,
		region: String? = nil,
		country: String? = nil,
		state: String? = nil,
		city: String? = nil,
		asn: Int? = nil,
		network: String? = nil,
		tags: [String]? = nil,
		magic: String? = nil,
		limit: Int? = nil
	) {
		self.continent = continent
		self.region = region
		self.country = country
		self.state = state
		self.city = city
		self.asn = asn
		self.network = network
		self.tags = tags
		self.magic = magic
		self.limit = limit
	}

	public static func magic(_ value: String, limit: Int? = nil) -> MeasurementLocation {
		MeasurementLocation(magic: value, limit: limit)
	}
}

public enum MeasurementLocations: Sendable, Hashable {
	case list([MeasurementLocation])
	/// Reuses the probes of a previous measurement, in the same order.
	case previousMeasurement(id: String)
}

extension MeasurementLocations: Codable {
	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()

		if let id = try? container.decode(String.self) {
			self = .previousMeasurement(id: id)
		} else {
			self = .list(try container.decode([MeasurementLocation].self))
		}
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.singleValueContainer()

		switch self {
			case .list(let locations): try container.encode(locations)
			case .previousMeasurement(let id): try container.encode(id)
		}
	}
}

/// The body of `POST /v1/measurements`.
public struct MeasurementRequest: Sendable, Hashable {
	public var target: String
	/// The measurement type is derived from the options case.
	public var options: MeasurementOptions
	public var locations: MeasurementLocations?
	/// The total number of probes. Mutually exclusive with per-location limits.
	public var limit: Int?
	/// The probe-side timeout for each test in seconds (5–30).
	public var timeout: Int?
	/// Returns partial results while tests are running. Use it in interactive views.
	public var inProgressUpdates: Bool?

	public init(
		target: String,
		options: MeasurementOptions,
		locations: MeasurementLocations? = nil,
		limit: Int? = nil,
		timeout: Int? = nil,
		inProgressUpdates: Bool? = nil
	) {
		self.target = target
		self.options = options
		self.locations = locations
		self.limit = limit
		self.timeout = timeout
		self.inProgressUpdates = inProgressUpdates
	}

	public var type: MeasurementType {
		options.type
	}

	/// The request run on the probes of an earlier measurement, in the same order, as comparison targets and runs
	/// again are; the probe count is theirs.
	public func onProbes(of measurementID: String) -> MeasurementRequest {
		var request = self
		request.locations = .previousMeasurement(id: measurementID)
		request.limit = nil

		return request
	}
}

extension MeasurementRequest: Encodable {
	private enum CodingKeys: String, CodingKey {
		case type
		case target
		case locations
		case limit
		case timeout
		case inProgressUpdates
		case measurementOptions
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(type, forKey: .type)
		try container.encode(target, forKey: .target)
		try container.encodeIfPresent(locations, forKey: .locations)
		try container.encodeIfPresent(limit, forKey: .limit)
		try container.encodeIfPresent(timeout, forKey: .timeout)
		try container.encodeIfPresent(inProgressUpdates, forKey: .inProgressUpdates)

		if options != .empty(for: type) {
			try options.encodeOptions(to: &container, forKey: .measurementOptions)
		}
	}
}

extension MeasurementRequest: Decodable {
	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let type = try container.decode(MeasurementType.self, forKey: .type)

		self.init(
			target: try container.decode(String.self, forKey: .target),
			options: try MeasurementOptions.decodeIfPresent(for: type, from: container, forKey: .measurementOptions)
				?? MeasurementOptions.empty(for: type),
			locations: try container.decodeIfPresent(MeasurementLocations.self, forKey: .locations),
			limit: try container.decodeIfPresent(Int.self, forKey: .limit),
			timeout: try container.decodeIfPresent(Int.self, forKey: .timeout),
			inProgressUpdates: try container.decodeIfPresent(Bool.self, forKey: .inProgressUpdates)
		)
	}
}

extension MeasurementOptions {
	/// Options with every value unset, so the API applies its defaults.
	public static func empty(for type: MeasurementType) -> MeasurementOptions {
		switch type {
			case .ping: .ping(PingOptions())
			case .traceroute: .traceroute(TracerouteOptions())
			case .dns: .dns(DnsOptions())
			case .mtr: .mtr(MtrOptions())
			case .http: .http(HttpOptions())
		}
	}
}
