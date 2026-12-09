import Foundation
@testable import GlobalpingKit

/// Loads JSON fixtures: `spec/` holds the API spec examples, `live/` real responses from api.globalping.io.
enum Fixtures {
	static func data(_ name: String, extension fileExtension: String = "json") throws -> Data {
		let url = Bundle.module.resourceURL!
			.appending(path: "Fixtures")
			.appending(path: "\(name).\(fileExtension)")

		return try Data(contentsOf: url)
	}

	static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
		try JSONDecoder.globalping().decode(type, from: data(name))
	}

	static func measurement(_ name: String) throws -> MeasurementResponse {
		try decode(MeasurementResponse.self, name)
	}

	static func measurement(json: String) throws -> MeasurementResponse {
		try JSONDecoder.globalping().decode(MeasurementResponse.self, from: Data(json.utf8))
	}

	static let specMeasurements = [
		"spec/measurement-ping",
		"spec/measurement-traceroute",
		"spec/measurement-dns",
		"spec/measurement-dns-trace",
		"spec/measurement-mtr",
		"spec/measurement-http",
	]

	static let liveMeasurements = [
		"live/ping",
		"live/traceroute",
		"live/dns",
		"live/dns-trace",
		"live/mtr",
		"live/http",
		"live/http-failed",
	]
}

/// A JSON probe object for hand-written measurement fixtures.
func probeJSON(city: String = "Berlin", country: String = "DE", network: String = "Example") -> String {
	"""
	{"continent":"EU","region":"Western Europe","country":"\(country)","state":null,"city":"\(city)","asn":1,\
	"longitude":13.4,"latitude":52.5,"network":"\(network)","tags":[],"resolvers":["private"]}
	"""
}

/// A ping measurement whose results are the given JSON result objects.
func pingMeasurementJSON(status: String = "finished", results: [String]) -> String {
	let items = results.enumerated().map { index, result in
		"{\"probe\":\(probeJSON(city: "City\(index)")),\"result\":\(result)}"
	}

	return """
	{"id":"test","type":"ping","status":"\(status)","createdAt":"2026-12-04T10:00:00.000Z",\
	"updatedAt":"2026-12-04T10:00:01.000Z","target":"example.com","probesCount":\(results.count),\
	"results":[\(items.joined(separator: ","))]}
	"""
}

func finishedPingJSON(avg: Double?, min: Double? = nil, max: Double? = nil, total: Int = 4, drop: Int = 0, rtts: [Double] = []) -> String {
	func number(_ value: Double?) -> String {
		value.map { "\($0)" } ?? "null"
	}

	let timings = rtts.map { "{\"rtt\":\($0),\"ttl\":55}" }.joined(separator: ",")
	let loss = Double(drop) / Double(total) * 100

	return """
	{"status":"finished","rawOutput":"","resolvedAddress":"192.0.2.1","resolvedHostname":"example.com",\
	"timings":[\(timings)],"stats":{"min":\(number(min ?? avg)),"avg":\(number(avg)),"max":\(number(max ?? avg)),\
	"total":\(total),"rcv":\(total - drop),"drop":\(drop),"loss":\(loss)}}
	"""
}
