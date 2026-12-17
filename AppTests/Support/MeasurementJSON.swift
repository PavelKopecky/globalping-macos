import Foundation
import GlobalpingKit

/// Measurement bodies as `GET /v1/measurements/:id` returns them (`MeasurementResponse` in the API spec), written by
/// hand for the figures a test needs.
enum MeasurementJSON {
	/// One probe's result, as a JSON object (`TestResult` in the API spec).
	struct Result: Sendable {
		let json: String

		static let inProgress = Result(json: #"{"status":"in-progress","rawOutput":""}"#)
		static let offline = Result(json: #"{"status":"offline","rawOutput":"This probe is currently offline. Please try again later."}"#)

		static func failed(_ rawOutput: String = "ping: unknown host", source: String = "target") -> Result {
			Result(json: #"{"status":"failed","failureSource":"\#(source)","rawOutput":"\#(rawOutput)"}"#)
		}

		/// A finished ping with `total` packets, `drop` of them lost; `avg` is `nil` when every packet was lost.
		static func ping(avg: Double?, min: Double? = nil, max: Double? = nil, total: Int = 4, drop: Int = 0) -> Result {
			let loss = Double(drop) / Double(total) * 100
			let timings = drop == total ? "" : (0..<(total - drop)).map { _ in #"{"rtt":\#(avg ?? 0),"ttl":55}"# }.joined(separator: ",")

			return Result(json: """
			{"status":"finished","rawOutput":"","resolvedAddress":"192.0.2.1","resolvedHostname":"example.com",\
			"timings":[\(timings)],"stats":{"min":\(number(min ?? avg)),"avg":\(number(avg)),"max":\(number(max ?? avg)),\
			"total":\(total),"rcv":\(total - drop),"drop":\(drop),"loss":\(loss)}}
			""")
		}

		/// A finished HTTP request with `statusCode` that took `total` ms.
		static func http(statusCode: Int, total: Double = 120) -> Result {
			Result(json: """
			{"status":"finished","rawOutput":"HTTP/1.1 \(statusCode)","resolvedAddress":"192.0.2.1","headers":{},\
			"rawHeaders":"","rawBody":"","truncated":false,"statusCode":\(statusCode),"statusCodeName":"Status",\
			"timings":{"total":\(total),"dns":10,"tcp":10,"tls":10,"firstByte":50,"download":5},"tls":null}
			""")
		}

		/// A finished simple DNS query that got `answers` (`TYPE`, value, TTL) in `total` ms.
		static func dns(_ answers: [(type: String, value: String, ttl: Int)], total: Double = 20, statusCode: Int = 0, statusCodeName: String = "NOERROR") -> Result {
			let items = answers.map { answer in
				#"{"name":"example.com.","type":"\#(answer.type)","ttl":\#(answer.ttl),"class":"IN","value":"\#(answer.value)"}"#
			}

			return Result(json: """
			{"status":"finished","rawOutput":"","statusCode":\(statusCode),"statusCodeName":"\(statusCodeName)",\
			"resolver":"192.0.2.53","answers":[\(items.joined(separator: ","))],"timings":{"total":\(total)}}
			""")
		}

		/// A finished MTR whose last hop lost `loss` percent of `total` packets at `avg` ms.
		static func mtr(avg: Double?, loss: Double = 0, total: Int = 3) -> Result {
			let drop = Int((loss / 100 * Double(total)).rounded())

			return Result(json: """
			{"status":"finished","rawOutput":"","resolvedAddress":"192.0.2.1","resolvedHostname":"example.com","hops":[\
			{"resolvedAddress":"192.0.2.1","resolvedHostname":"example.com","asn":[64500],"timings":[{"rtt":\(avg ?? 0)}],\
			"stats":{"min":\(number(avg)),"avg":\(number(avg)),"max":\(number(avg)),"stDev":0,"jMin":0,"jAvg":0,"jMax":0,\
			"total":\(total),"rcv":\(total - drop),"drop":\(drop),"loss":\(loss)}}]}
			""")
		}

		private static func number(_ value: Double?) -> String {
			value.map { "\($0)" } ?? "null"
		}
	}

	/// A probe (`Probe` in the API spec) in `city`.
	static func probe(city: String = "Berlin", country: String = "DE", continent: String = "EU", asn: Int = 64500, network: String = "Example") -> String {
		"""
		{"continent":"\(continent)","region":"Western Europe","country":"\(country)","state":null,"city":"\(city)",\
		"asn":\(asn),"longitude":13.4,"latitude":52.5,"network":"\(network)","tags":[],"resolvers":["private"]}
		"""
	}

	/// A measurement of `type` with one probe per result, each in its own city (`City0`, `City1`, …).
	///
	/// - Parameter locations: The `locations` array as JSON, such as the API fills in for a measurement on earlier probes.
	static func measurement(
		id: String,
		type: MeasurementType = .ping,
		target: String = "example.com",
		status: MeasurementStatus? = nil,
		results: [Result],
		locations: String? = nil,
		limit: Int? = nil
	) -> Data {
		let isFinished = status.map { $0 == .finished } ?? !results.contains { $0.json.contains(#""status":"in-progress""#) }
		let items = results.enumerated().map { index, result in
			#"{"probe":\#(probe(city: "City\(index)")),"result":\#(result.json)}"#
		}
		var extra = ""

		if let locations {
			extra += #","locations":\#(locations)"#
		}

		if let limit {
			extra += #","limit":\#(limit)"#
		}

		return Data("""
		{"id":"\(id)","type":"\(type.rawValue)","status":"\(isFinished ? "finished" : "in-progress")",\
		"createdAt":"2026-12-04T10:00:00.000Z","updatedAt":"2026-12-04T10:00:01.000Z","target":"\(target)",\
		"probesCount":\(results.count)\(extra),"results":[\(items.joined(separator: ","))]}
		""".utf8)
	}
}
