import Foundation
import GlobalpingKit
import Synchronization
import Testing
@testable import Globalping

/// The drafts the schedule tests run.
enum ScheduleDrafts {
	static func ping(_ target: String = "example.com", location: String = "Europe", limit: Int = 3) -> MeasurementDraft {
		MeasurementDraft(type: .ping, target: target, location: location, limit: limit)
	}

	static func mtr(_ target: String = "example.com", limit: Int = 3) -> MeasurementDraft {
		MeasurementDraft(type: .mtr, target: target, location: "Europe", limit: limit)
	}

	static func http(_ target: String = "example.com", limit: Int = 3) -> MeasurementDraft {
		MeasurementDraft(type: .http, target: target, location: "Europe", limit: limit)
	}

	static func dns(_ target: String = "example.com", limit: Int = 2) -> MeasurementDraft {
		MeasurementDraft(type: .dns, target: target, location: "Europe", limit: limit)
	}
}

/// DNS answers as `MeasurementJSON.Result.dns` takes them.
typealias DNSAnswers = [(type: String, value: String, ttl: Int)]

extension MeasurementJSON.Result {
	/// A finished ping of four packets at `avg` ms that lost `drop` of them.
	static func ping(_ avg: Double, drop: Int = 0) -> Self {
		.ping(avg: drop == 4 ? nil : avg, drop: drop)
	}

	/// A finished DNS query that got the address `value`.
	static func dnsA(_ value: String, ttl: Int = 300) -> Self {
		.dns([(type: "A", value: value, ttl: ttl)])
	}
}

@MainActor
extension TestApp {
	/// Scripts one measurement: the API accepts its creation as `id`, then its polls answer in progress
	/// `inProgressPolls` times before they answer the finished `results`.
	func script(
		_ id: String,
		type: MeasurementType = .ping,
		target: String = "example.com",
		_ results: [MeasurementJSON.Result],
		inProgressPolls: Int = 0
	) {
		api.enqueueCreate(.created(id: id, probesCount: results.count))
		scriptPolls(id, type: type, target: target, results, inProgressPolls: inProgressPolls)
	}

	/// Scripts the polls of measurement `id` only, for a creation answered otherwise.
	func scriptPolls(
		_ id: String,
		type: MeasurementType = .ping,
		target: String = "example.com",
		_ results: [MeasurementJSON.Result],
		inProgressPolls: Int = 0
	) {
		let running = MeasurementJSON.measurement(
			id: id,
			type: type,
			target: target,
			results: results.map { _ in .inProgress }
		)

		for _ in 0..<inProgressPolls {
			api.enqueuePolls(id, .measurement(running))
		}

		api.enqueuePolls(id, .measurement(MeasurementJSON.measurement(id: id, type: type, target: target, results: results)))
	}

	/// Runs the schedule's next run at its due time, or now when that is past, from measurement `id` with `results`.
	func runNext(
		_ schedule: Schedule,
		_ id: String,
		type: MeasurementType = .ping,
		target: String = "example.com",
		_ results: [MeasurementJSON.Result]
	) async {
		if let due = schedule.nextDueAt, due > clock.now {
			clock.now = due
		}

		script(id, type: type, target: target, results)
		await runDue()
	}

	/// The record of the schedule's latest run the API accepted.
	func lastRun(of schedule: Schedule) -> MeasurementRecord? {
		record(schedule.lastRunID)
	}

	/// The schedule's runs, oldest first.
	func runs(of schedule: Schedule) -> [MeasurementRecord] {
		records.filter { $0.schedule?.id == schedule.id }
	}

	/// The locations each `POST /v1/measurements` asked for, in order.
	var createdLocations: [MeasurementLocations?] {
		api.createdRequests.map(\.locations)
	}

	/// Starts the runner and waits until it follows the run of `schedule`, past creating its first measurement.
	func startRunAndWaitForPolling(of schedule: Schedule, measurementID: String) async {
		runner.update()
		await waitUntil("The run of the schedule is polled") {
			runner.runningID == schedule.id && api.polledIDs.contains(measurementID)
		}
	}
}

extension MeasurementLocations {
	/// Whether these are the probes of an earlier measurement rather than locations to select probes from.
	var reusedMeasurementID: String? {
		if case .previousMeasurement(let id) = self {
			return id
		}

		return nil
	}
}

/// A `sleep` for a runner of a test's own, which keeps every duration it was asked to wait.
final class RecordingSleep: Sendable {
	private let durations = Mutex<[Duration]>([])

	var recorded: [Duration] {
		durations.withLock { $0 }
	}

	var sleep: MeasurementPoller.Sleep {
		{ [self] duration in
			durations.withLock { $0.append(duration) }
			try await Task.sleep(for: .milliseconds(2))
		}
	}
}
