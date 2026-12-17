import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// How a run went, from its results.
@Suite("Run status")
@MainActor
struct RunStatusTests {
	private typealias Result = MeasurementJSON.Result

	private func run(_ results: [Result]?, status: MeasurementStatus? = nil) throws -> MeasurementRun {
		let requests = try MeasurementDraft(target: "example.com", limit: results?.count ?? 3).requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: TestClock.start, requests: requests)
		run.targets[0].id = "m1"

		if let results {
			run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m1", status: status, results: results))
		}

		return run
	}

	@Test("A running run is in progress with the probes done and the probes in all")
	func inProgress() throws {
		let status = RunStatus(run: try run([.ping(avg: 10), .failed(), .inProgress]), isRunning: true)

		guard case .inProgress(let completed, let total) = status else {
			Issue.record("Expected in progress, got \(status)")
			return
		}

		#expect(completed == 2)
		#expect(total == 3)
	}

	@Test("A running run without results yet is in progress with none done")
	func inProgressWithoutResults() throws {
		let status = RunStatus(run: try run(nil), isRunning: true)

		guard case .inProgress(let completed, _) = status else {
			Issue.record("Expected in progress, got \(status)")
			return
		}

		#expect(completed == 0)
	}

	@Test("A run whose probes all succeeded is finished")
	func finished() throws {
		let status = RunStatus(run: try run([.ping(avg: 10), .ping(avg: 20), .ping(avg: 30)]), isRunning: false)

		guard case .finished = status else {
			Issue.record("Expected finished, got \(status)")
			return
		}
	}

	@Test("A finished run with some failed probes notes how many succeeded")
	func partlyFailed() throws {
		let status = RunStatus(run: try run([.ping(avg: 10), .failed(), .ping(avg: 30)]), isRunning: false)

		guard case .partlyFailed(let succeeded, let total) = status else {
			Issue.record("Expected partly failed, got \(status)")
			return
		}

		#expect(succeeded == 2)
		#expect(total == 3)
	}

	@Test("A run whose every probe failed has all failed")
	func allFailed() throws {
		let status = RunStatus(run: try run([.failed(), .failed(), .failed()]), isRunning: false)

		guard case .allFailed = status else {
			Issue.record("Expected all failed, got \(status)")
			return
		}
	}

	@Test("A run whose every probe was offline has all offline")
	func allOffline() throws {
		let status = RunStatus(run: try run([.offline, .offline]), isRunning: false)

		guard case .allOffline = status else {
			Issue.record("Expected all offline, got \(status)")
			return
		}
	}

	@Test("A run that stopped before its results were in stopped early")
	func stoppedEarly() throws {
		let status = RunStatus(run: try run([.ping(avg: 10), .inProgress, .inProgress]), isRunning: false)

		guard case .stoppedEarly = status else {
			Issue.record("Expected stopped early, got \(status)")
			return
		}
	}

	@Test("A run that stopped before any results came in stopped early")
	func stoppedBeforeAnyResult() throws {
		let status = RunStatus(run: try run(nil), isRunning: false)

		guard case .stoppedEarly = status else {
			Issue.record("Expected stopped early, got \(status)")
			return
		}
	}

	@Test("A comparison whose second target has not finished is still in progress while running")
	func comparisonInProgress() throws {
		let requests = try MeasurementDraft(target: "example.com, example.org", limit: 2).requests(maximumLimit: 50)
		var run = MeasurementRun(startedAt: TestClock.start, requests: [requests[0], requests[1].onProbes(of: "m1")])
		run.targets[0].id = "m1"
		run.targets[0].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m1", results: [.ping(avg: 10), .ping(avg: 20)]))
		run.targets[1].id = "m2"
		run.targets[1].snapshot = try MeasurementSnapshot(rawJSON: MeasurementJSON.measurement(id: "m2", target: "example.org", results: [.ping(avg: 10), .inProgress]))

		let running = RunStatus(run: run, isRunning: true)
		let stopped = RunStatus(run: run, isRunning: false)

		guard case .inProgress = running else {
			Issue.record("Expected in progress, got \(running)")
			return
		}

		guard case .stoppedEarly = stopped else {
			Issue.record("Expected stopped early, got \(stopped)")
			return
		}
	}
}
