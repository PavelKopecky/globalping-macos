import Foundation

public struct ProbeLocation: Decodable, Sendable, Hashable {
	public let continent: ContinentCode
	public let region: String
	public let country: String
	/// The US state code, or `nil` outside the US.
	public let state: String?
	public let city: String
	public let asn: Int
	public let network: String
	public let latitude: Double
	public let longitude: Double

	public init(
		continent: ContinentCode,
		region: String,
		country: String,
		state: String?,
		city: String,
		asn: Int,
		network: String,
		latitude: Double,
		longitude: Double
	) {
		self.continent = continent
		self.region = region
		self.country = country
		self.state = state
		self.city = city
		self.asn = asn
		self.network = network
		self.latitude = latitude
		self.longitude = longitude
	}
}

/// A probe from `GET /v1/probes`.
public struct Probe: Decodable, Sendable, Hashable {
	public let version: String
	public let location: ProbeLocation
	public let tags: [String]
	/// The probe's default resolvers: IP addresses, or `private` for private addresses.
	public let resolvers: [String]
}

/// The probe that ran one test of a measurement. The API flattens the location fields into this object.
public struct MeasurementProbe: Sendable, Hashable {
	public let location: ProbeLocation
	public let tags: [String]
	public let resolvers: [String]

	public init(location: ProbeLocation, tags: [String], resolvers: [String]) {
		self.location = location
		self.tags = tags
		self.resolvers = resolvers
	}
}

extension MeasurementProbe: Decodable {
	private enum CodingKeys: String, CodingKey {
		case tags
		case resolvers
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		location = try ProbeLocation(from: decoder)
		tags = try container.decode([String].self, forKey: .tags)
		resolvers = try container.decode([String].self, forKey: .resolvers)
	}
}
