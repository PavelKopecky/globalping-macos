import Foundation

/// The body of a `202 Accepted` response to `POST /v1/measurements`.
public struct CreateMeasurementResponse: Decodable, Sendable, Hashable {
	public let id: String
	/// The number of probes that run the measurement; at most the requested limit.
	public let probesCount: Int
}

public enum MeasurementStatus: String, Decodable, Sendable {
	case inProgress = "in-progress"
	case finished
}

/// A measurement from `GET /v1/measurements/:id`.
public struct MeasurementResponse: Sendable, Equatable, Identifiable {
	public let id: String
	public let type: MeasurementType
	public let target: String
	public let status: MeasurementStatus
	public let createdAt: Date
	public let updatedAt: Date
	public let probesCount: Int
	/// The requested locations. When the request reused a previous measurement, its locations are filled in.
	public let locations: [MeasurementLocation]?
	public let limit: Int?
	public let timeout: Int?
	/// The requested options that differ from the API defaults.
	public let options: MeasurementOptions?
	public let results: [ProbeResult]
}

extension MeasurementResponse: Decodable {
	private enum CodingKeys: String, CodingKey {
		case id
		case type
		case target
		case status
		case createdAt
		case updatedAt
		case probesCount
		case locations
		case limit
		case timeout
		case measurementOptions
		case results
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(String.self, forKey: .id)
		type = try container.decode(MeasurementType.self, forKey: .type)
		target = try container.decode(String.self, forKey: .target)
		status = try container.decode(MeasurementStatus.self, forKey: .status)
		createdAt = try container.decode(Date.self, forKey: .createdAt)
		updatedAt = try container.decode(Date.self, forKey: .updatedAt)
		probesCount = try container.decode(Int.self, forKey: .probesCount)
		locations = try container.decodeIfPresent([MeasurementLocation].self, forKey: .locations)
		limit = try container.decodeIfPresent(Int.self, forKey: .limit)
		timeout = try container.decodeIfPresent(Int.self, forKey: .timeout)
		options = try MeasurementOptions.decodeIfPresent(for: type, from: container, forKey: .measurementOptions)

		var resultsContainer = try container.nestedUnkeyedContainer(forKey: .results)
		var results: [ProbeResult] = []

		while !resultsContainer.isAtEnd {
			results.append(try ProbeResult(from: try resultsContainer.superDecoder(), type: type))
		}

		self.results = results
	}
}

/// One probe's test within a measurement.
public struct ProbeResult: Sendable, Equatable {
	public let probe: MeasurementProbe
	public let result: TestResult

	public init(probe: MeasurementProbe, result: TestResult) {
		self.probe = probe
		self.result = result
	}

	private enum CodingKeys: String, CodingKey {
		case probe
		case result
	}

	init(from decoder: any Decoder, type: MeasurementType) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		probe = try container.decode(MeasurementProbe.self, forKey: .probe)
		result = try TestResult(from: try container.superDecoder(forKey: .result), type: type)
	}
}

extension JSONDecoder {
	/// A decoder for Globalping API responses, which use ISO 8601 dates with optional fractional seconds.
	public static func globalping() -> JSONDecoder {
		let decoder = JSONDecoder()

		decoder.dateDecodingStrategy = .custom { decoder in
			let container = try decoder.singleValueContainer()
			let string = try container.decode(String.self)

			if let date = try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
				return date
			}

			if let date = try? Date(string, strategy: .iso8601) {
				return date
			}

			throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date: \(string)")
		}

		return decoder
	}
}
