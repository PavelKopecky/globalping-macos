// A manual check against the live API: runs one small measurement of each type through
// GlobalpingClient and MeasurementPoller and prints the summaries.
//
//   swift run globalping-smoke            # anonymous, one probe per type (6 tests)
//   GLOBALPING_TOKEN=… swift run globalping-smoke

import Foundation
import GlobalpingKit

struct EnvironmentToken: AccessTokenProvider {
	func accessToken() async throws -> String? {
		ProcessInfo.processInfo.environment["GLOBALPING_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
	}
}

let requests: [(String, MeasurementRequest)] = [
	("ping", MeasurementRequest(target: "cdn.jsdelivr.net", options: .ping(PingOptions(packets: 3)), inProgressUpdates: true)),
	("traceroute", MeasurementRequest(target: "cdn.jsdelivr.net", options: .traceroute(TracerouteOptions()))),
	("dns", MeasurementRequest(target: "jsdelivr.com", options: .dns(DnsOptions(query: .init(type: .a))))),
	("dns trace", MeasurementRequest(target: "jsdelivr.com", options: .dns(DnsOptions(trace: true)))),
	("mtr", MeasurementRequest(target: "cdn.jsdelivr.net", options: .mtr(MtrOptions(packets: 3)))),
	("http", MeasurementRequest(
		target: "cdn.jsdelivr.net",
		options: .http(HttpOptions(request: .init(path: "/npm/jquery@3.7.1/package.json", method: .get), protocol: .https))
	)),
]

let client = GlobalpingClient(appVersion: "0.1.0-smoke", tokenProvider: EnvironmentToken())
let poller = MeasurementPoller(fetcher: client)
var failures = 0

do {
	let limits = try await client.limits()
	print("limits: \(limits.measurementsCreate.remaining)/\(limits.measurementsCreate.limit) (\(limits.measurementsCreate.type)), credits: \(limits.creditsRemaining.map(String.init) ?? "–")")
} catch {
	print("limits: FAILED \(error)")
	failures += 1
}

for (label, request) in requests {
	do {
		let started = ContinuousClock.now
		let created = try await client.createMeasurement(request)
		var snapshots = 0
		var last: MeasurementSnapshot?

		for try await snapshot in poller.snapshots(of: created.id) {
			snapshots += 1
			last = snapshot
		}

		guard let last else {
			throw URLError(.zeroByteResource)
		}

		let summaries = last.measurement.results.map { probeResult in
			let summary = ResultSummary(result: probeResult.result)
			let tone = LatencyScale.tone(for: summary, type: last.measurement.type)

			return "\(probeResult.probe.location.city), \(probeResult.probe.location.country): \(summary.fullText) [\(tone.websiteColor)]"
		}

		let elapsed = ContinuousClock.now - started
		let remaining = created.rateLimit?.remaining.map(String.init) ?? "?"

		print("\(label): \(created.id) \(last.measurement.status) after \(snapshots) snapshot(s), \(elapsed.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))), \(last.rawJSON.count) bytes, rate limit remaining \(remaining)")

		for line in summaries {
			print("  \(line)")
		}
	} catch {
		print("\(label): FAILED \(error)")
		failures += 1
	}
}

exit(failures == 0 ? 0 : 1)
