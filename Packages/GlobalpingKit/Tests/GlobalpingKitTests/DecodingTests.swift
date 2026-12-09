import Foundation
import Testing
@testable import GlobalpingKit

@Suite("Decoding")
struct DecodingTests {
	@Test("Every fixture measurement decodes", arguments: Fixtures.specMeasurements + Fixtures.liveMeasurements)
	func decodesMeasurement(name: String) throws {
		let measurement = try Fixtures.measurement(name)

		#expect(measurement.status == .finished)
		#expect(measurement.results.count == measurement.probesCount)
	}

	@Test func ping() throws {
		let measurement = try Fixtures.measurement("spec/measurement-ping")
		let first = try #require(measurement.results.first)

		#expect(measurement.id == "nzGzfAGL7sZfUs3c")
		#expect(measurement.type == .ping)
		#expect(measurement.options == .ping(PingOptions(packets: 2)))
		#expect(measurement.createdAt == Date(timeIntervalSince1970: 1_689_359_152.414))
		#expect(first.probe.location.city == "Auckland")
		#expect(first.probe.location.continent == .oceania)
		#expect(first.probe.location.state == nil)
		#expect(first.probe.resolvers == ["1.1.1.1", "8.8.8.8"])

		guard case .finished(.ping(let ping)) = first.result else {
			Issue.record("Expected a finished ping result")
			return
		}

		#expect(ping.resolvedAddress == "151.101.129.229")
		#expect(ping.stats.avg == 24.183)
		#expect(ping.stats.loss == 0)
		#expect(ping.timings.map(\.rtt) == [24.2, 24.2])
		#expect(ping.timings.first?.ttl == 59)
	}

	@Test func traceroute() throws {
		let measurement = try Fixtures.measurement("live/traceroute")

		guard case .finished(.traceroute(let traceroute)) = measurement.results.first?.result else {
			Issue.record("Expected a finished traceroute result")
			return
		}

		#expect(traceroute.hops.count == 8)
		#expect(traceroute.hops.first?.resolvedHostname == "_gateway")
		#expect(traceroute.hops.first?.timings.count == 2)
	}

	@Test func simpleDns() throws {
		let measurement = try Fixtures.measurement("spec/measurement-dns")

		guard case .finished(.dns(.simple(let response, _))) = measurement.results.first?.result else {
			Issue.record("Expected a simple DNS result")
			return
		}

		#expect(response.statusCodeName == "NOERROR")
		#expect(response.statusCode == 0)
		#expect(response.resolver == "8.8.8.8")
		#expect(response.timings.total == 99)
		#expect(response.answers.count == 5)
		#expect(response.answers.first == DnsAnswer(name: "cdn.jsdelivr.net.", type: "CNAME", ttl: 180, recordClass: "IN", value: "jsdelivr.map.fastly.net."))
	}

	@Test("DNS trace from the spec, whose hops have no status code")
	func specDnsTrace() throws {
		let measurement = try Fixtures.measurement("spec/measurement-dns-trace")

		guard case .finished(.dns(.trace(let hops, _))) = measurement.results.first?.result else {
			Issue.record("Expected a DNS trace result")
			return
		}

		#expect(measurement.options?.isDnsTrace == true)
		#expect(hops.map(\.resolver) == ["108.61.10.10", "h.root-servers.net", "d.gtld-servers.net", "ns1.gcorelabs.net"])
		#expect(hops.allSatisfy { $0.statusCodeName == nil })
	}

	@Test("DNS trace from the live API, whose hops include the status code")
	func liveDnsTrace() throws {
		let measurement = try Fixtures.measurement("live/dns-trace")

		guard case .finished(.dns(let dns)) = measurement.results.first?.result, case .trace(let hops, _) = dns else {
			Issue.record("Expected a DNS trace result")
			return
		}

		#expect(hops.count == 4)
		#expect(dns.finalResponse?.statusCodeName == "NOERROR")
	}

	@Test func mtr() throws {
		let measurement = try Fixtures.measurement("spec/measurement-mtr")

		guard case .finished(.mtr(let mtr)) = measurement.results.first?.result else {
			Issue.record("Expected a finished MTR result")
			return
		}

		let last = try #require(mtr.hops.last)

		#expect(last.asn == [54113])
		#expect(last.stats.avg == 178.3)
		#expect(last.stats.jAvg == 0.1)
		#expect(last.timings.map(\.rtt) == [178.403, 178.287])
	}

	@Test func httpWithTls() throws {
		let measurement = try Fixtures.measurement("spec/measurement-http")

		guard case .finished(.http(let http)) = measurement.results.first?.result else {
			Issue.record("Expected a finished HTTP result")
			return
		}

		#expect(measurement.options == .http(HttpOptions(request: .init(path: "/npm/jquery", method: .get))))
		#expect(http.statusCode == 200)
		#expect(http.statusCodeName == "OK")
		#expect(http.truncated)
		#expect(http.headers["cf-cache-status"] == .single("HIT"))
		#expect(http.timings == HttpResult.Timings(total: 325, dns: 37, tcp: 32, tls: 36, firstByte: 219, download: 1))

		let tls = try #require(http.tls)

		#expect(tls.authorized)
		#expect(tls.protocol == "TLSv1.3")
		#expect(tls.keyType == .ec)
		#expect(tls.keyBits == 256)
		#expect(tls.subjectCommonName == "sni.cloudflaressl.com")
		#expect(tls.subjectAlternativeNames == ["cdn.jsdelivr.net", "sni.cloudflaressl.com"])
		#expect(tls.issuerOrganization == "Cloudflare, Inc.")
		#expect(tls.expiresAt == Date(timeIntervalSince1970: 1_714_607_999))
	}

	@Test func httpHeaderWithMultipleValues() throws {
		let value = try JSONDecoder().decode([String: HttpHeaderValue].self, from: Data(#"{"set-cookie":["a=1","b=2"]}"#.utf8))

		#expect(value["set-cookie"] == .multiple(["a=1", "b=2"]))
		#expect(value["set-cookie"]?.values == ["a=1", "b=2"])
	}

	@Test func failedResult() throws {
		let measurement = try Fixtures.measurement("live/http-failed")
		let result = try #require(measurement.results.first?.result)

		#expect(result.status == .failed)
		#expect(result.rawOutput == "queryA ENOTFOUND does-not-exist-gp-macos.jsdelivr.net")

		guard case .failed(_, let failureSource) = result else {
			Issue.record("Expected a failed result")
			return
		}

		#expect(failureSource == .target)
	}

	@Test func inProgressAndOfflineResults() throws {
		let measurement = try Fixtures.measurement(json: pingMeasurementJSON(status: "in-progress", results: [
			#"{"status":"in-progress","rawOutput":"PING example.com"}"#,
			#"{"status":"offline","rawOutput":"This probe is currently offline. Please try again later."}"#,
		]))

		#expect(measurement.status == .inProgress)
		#expect(measurement.results.map(\.result.status) == [.inProgress, .offline])
		#expect(measurement.results.first?.result.rawOutput == "PING example.com")
	}

	@Test func unknownTestStatusIsRejected() {
		#expect(throws: DecodingError.self) {
			try Fixtures.measurement(json: pingMeasurementJSON(results: [#"{"status":"queued","rawOutput":""}"#]))
		}
	}

	@Test func createResponse() throws {
		let response = try Fixtures.decode(CreateMeasurementResponse.self, "spec/create-response")

		#expect(response == CreateMeasurementResponse(id: "PY5fMsREMmIq45VR", probesCount: 1))
	}

	@Test func probes() throws {
		let probes = try Fixtures.decode([Probe].self, "spec/probes")
		let probe = try #require(probes.first)

		#expect(probe.version == "0.20.0")
		#expect(probe.location.state == "VA")
		#expect(probe.location.asn == 14618)
		#expect(probe.tags == ["aws-us-east-1", "datacenter-network"])
	}

	@Test func anonymousLimits() throws {
		let limits = try Fixtures.decode(Limits.self, "spec/limits-anonymous")

		#expect(limits.measurementsCreate == Limits.RateLimit(type: .ip, limit: 100, remaining: 95, reset: 3599))
		#expect(limits.creditsRemaining == nil)
	}

	@Test func authenticatedLimits() throws {
		let limits = try Fixtures.decode(Limits.self, "spec/limits-authenticated")

		#expect(limits.measurementsCreate.type == .user)
		#expect(limits.creditsRemaining == 1000)
	}
}

@Suite("Request encoding")
struct RequestEncodingTests {
	@Test("Spec request examples survive a decode-encode round trip", arguments: [
		"spec/request-ping-locations",
		"spec/request-ping-locations-limit",
		"spec/request-ping-locations-magic",
		"spec/request-ping-custom",
		"spec/request-ping-measurement-id",
	])
	func roundTrip(name: String) throws {
		let original = try Fixtures.data(name)
		let request = try JSONDecoder().decode(MeasurementRequest.self, from: original)
		let encoded = try JSONEncoder().encode(request)

		#expect(try jsonObject(encoded) == jsonObject(original))
	}

	@Test func previousMeasurementLocations() throws {
		let request = try Fixtures.decode(MeasurementRequest.self, "spec/request-ping-measurement-id")

		#expect(request.locations == .previousMeasurement(id: "1wzMrzLBZfaPoT1c"))
	}

	@Test func encodesTypeAndOnlySetOptions() throws {
		let request = MeasurementRequest(
			target: "jsdelivr.com",
			options: .dns(DnsOptions(query: .init(type: .aaaa), trace: true)),
			locations: .list([.magic("Europe", limit: 2), MeasurementLocation(continent: .northAmerica)]),
			inProgressUpdates: true
		)

		let object = try jsonObject(JSONEncoder().encode(request))

		#expect(object == [
			"type": "dns",
			"target": "jsdelivr.com",
			"inProgressUpdates": true,
			"locations": [["magic": "Europe", "limit": 2], ["continent": "NA"]],
			"measurementOptions": ["query": ["type": "AAAA"], "trace": true],
		] as NSDictionary)
	}

	private func jsonObject(_ data: Data) throws -> NSDictionary {
		try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
	}
}
