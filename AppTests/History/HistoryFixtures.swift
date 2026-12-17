import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// Runs built by hand for the history's tests, as the session or the schedule runner would record them.
enum HistoryFixtures {
	/// The draft's requests: one per target, from `location` on `limit` probes.
	static func requests(
		target: String = "example.com",
		type: MeasurementType = .ping,
		location: String = "Europe",
		limit: Int = 3
	) throws -> [MeasurementRequest] {
		try MeasurementDraft(type: type, target: target, location: location, limit: limit).requests(maximumLimit: 50)
	}

	/// A measurement body as `GET /v1/measurements/:id` returns it, decoded.
	static func snapshot(
		id: String,
		type: MeasurementType = .ping,
		target: String = "example.com",
		results: [MeasurementJSON.Result],
		locations: String? = nil,
		limit: Int? = nil
	) throws -> MeasurementSnapshot {
		try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(
			id: id,
			type: type,
			target: target,
			results: results,
			locations: locations,
			limit: limit
		))
	}

	/// A run started at `startedAt` whose targets have the measurement `ids` and, where given, the `results`.
	static func run(
		target: String = "example.com",
		type: MeasurementType = .ping,
		location: String = "Europe",
		limit: Int = 3,
		startedAt: Date = TestClock.start,
		ids: [String?] = ["m1"],
		results: [[MeasurementJSON.Result]?] = []
	) throws -> MeasurementRun {
		var run = MeasurementRun(startedAt: startedAt, requests: try requests(target: target, type: type, location: location, limit: limit))

		for index in run.targets.indices {
			if index < ids.count {
				run.targets[index].id = ids[index]
			}

			if index < results.count, let targetResults = results[index], let id = run.targets[index].id {
				run.targets[index].snapshot = try snapshot(id: id, type: type, target: run.targets[index].target, results: targetResults)
			}
		}

		return run
	}

	/// A finished ping of three probes at 10, 20 and 30 ms.
	static let threeProbes: [MeasurementJSON.Result] = [.ping(avg: 10), .ping(avg: 20), .ping(avg: 30)]

	/// Records `run` as accepted and, unless `status` is `nil`, as ended with `status`.
	@MainActor
	@discardableResult
	static func record(
		_ run: MeasurementRun,
		in history: MeasurementHistory,
		status: HistoryStatus? = .finished,
		groupID: UUID? = nil,
		schedule: Schedule? = nil,
		probeRenewal: ScheduleProbeRenewal? = nil
	) throws -> MeasurementRecord {
		history.recordStarted(run, groupID: groupID ?? run.id, schedule: schedule, probeRenewal: probeRenewal)

		if let status {
			history.recordEnded(run, status: status)
		}

		return try #require(history.record(id: run.id))
	}

	/// Records a finished run of three probes started `days` before `now`.
	@MainActor
	@discardableResult
	static func recordFinished(
		daysAgo days: Double,
		now: Date = TestClock.start,
		in history: MeasurementHistory,
		schedule: Schedule? = nil,
		pinned: Bool = false,
		id: String = "m1"
	) throws -> MeasurementRecord {
		let run = try Self.run(startedAt: now.addingTimeInterval(-days * 86_400), ids: [id], results: [threeProbes])
		let record = try Self.record(run, in: history, schedule: schedule)

		if pinned {
			record.isPinned = true
			history.save()
		}

		return record
	}

	/// A ping draft of `example.com` from Europe on three probes, for schedules.
	static let scheduleDraft = MeasurementDraft(type: .ping, target: "example.com", location: "Europe", limit: 3)
}
