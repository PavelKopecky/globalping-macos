import Foundation
import Synchronization
import Testing
@testable import GlobalpingKit

/// Replays scripted fetch outcomes and records the ETags it was asked with.
private final class ScriptedFetcher: MeasurementFetching {
	enum Step {
		case snapshot(status: String, etag: String)
		case notModified
		case error(GlobalpingAPIError)
	}

	private let state: Mutex<(steps: [Step], etags: [String?])>

	init(_ steps: [Step]) {
		state = Mutex((steps, []))
	}

	var requestedETags: [String?] {
		state.withLock { $0.etags }
	}

	func measurement(id: String, ifNoneMatch etag: String?) async throws -> MeasurementFetchResult {
		let step = state.withLock { state in
			state.etags.append(etag)

			return state.steps.removeFirst()
		}

		switch step {
			case .snapshot(let status, let etag):
				let json = pingMeasurementJSON(status: status, results: [#"{"status":"in-progress","rawOutput":""}"#])

				return .updated(try MeasurementSnapshot(rawJSON: Data(json.utf8), etag: etag))
			case .notModified:
				return .notModified
			case .error(let error):
				throw error
		}
	}
}

private final class SleepRecorder: Sendable {
	private let storage = Mutex<[Duration]>([])

	var durations: [Duration] {
		storage.withLock { $0 }
	}

	func sleep(_ duration: Duration) {
		storage.withLock { $0.append(duration) }
	}
}

@Suite("Poller")
struct PollerTests {
	@Test func pollsUntilFinishedWithETagsAndRetryAfter() async throws {
		let fetcher = ScriptedFetcher([
			.snapshot(status: "in-progress", etag: "e1"),
			.notModified,
			.error(.tooManyRequests(message: "Too many requests.", retryAfter: 3)),
			.snapshot(status: "in-progress", etag: "e2"),
			.snapshot(status: "finished", etag: "e3"),
		])
		let sleeps = SleepRecorder()
		let poller = MeasurementPoller(fetcher: fetcher, sleep: { sleeps.sleep($0) })

		var statuses: [MeasurementStatus] = []

		for try await snapshot in poller.snapshots(of: "test") {
			statuses.append(snapshot.measurement.status)
		}

		#expect(statuses == [.inProgress, .inProgress, .finished])
		#expect(fetcher.requestedETags == [nil, "e1", "e1", "e1", "e2"])
		#expect(sleeps.durations == [.milliseconds(500), .milliseconds(500), .seconds(3), .milliseconds(500)])
	}

	@Test func missingRetryAfterFallsBackToOneSecond() async throws {
		let fetcher = ScriptedFetcher([
			.error(.tooManyRequests(message: "Too many requests.", retryAfter: nil)),
			.snapshot(status: "finished", etag: "e1"),
		])
		let sleeps = SleepRecorder()
		let poller = MeasurementPoller(fetcher: fetcher, sleep: { sleeps.sleep($0) })

		for try await _ in poller.snapshots(of: "test") {}

		#expect(sleeps.durations == [.seconds(1)])
	}

	@Test func otherErrorsEndTheStream() async throws {
		let fetcher = ScriptedFetcher([
			.snapshot(status: "in-progress", etag: "e1"),
			.error(.notFound(message: "Couldn't find the requested measurement.")),
		])
		let poller = MeasurementPoller(fetcher: fetcher, sleep: { _ in })
		var count = 0

		await #expect(throws: GlobalpingAPIError.notFound(message: "Couldn't find the requested measurement.")) {
			for try await _ in poller.snapshots(of: "test") {
				count += 1
			}
		}

		#expect(count == 1)
	}

	@Test func cancellingTheConsumerStopsPolling() async throws {
		let fetcher = ScriptedFetcher(Array(repeating: .snapshot(status: "in-progress", etag: "e"), count: 1000))
		let poller = MeasurementPoller(fetcher: fetcher, interval: .milliseconds(10))

		for try await _ in poller.snapshots(of: "test") {
			break
		}

		let countAfterBreak = fetcher.requestedETags.count
		try await Task.sleep(for: .milliseconds(100))

		#expect(fetcher.requestedETags.count <= countAfterBreak + 1)
	}
}
