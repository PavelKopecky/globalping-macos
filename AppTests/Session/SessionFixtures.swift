import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// Drafts and API replies for the measurement session's tests.
enum SessionFixtures {
	/// A ping of `target` from Europe on three probes.
	static func draft(_ target: String = "example.com", type: MeasurementType = .ping, location: String = "Europe", limit: Int = 3) -> MeasurementDraft {
		MeasurementDraft(type: type, target: target, location: location, limit: limit)
	}

	/// The measurement `id` with three finished probes.
	static func finished(_ id: String, target: String = "example.com", type: MeasurementType = .ping) -> FakeAPI.Reply {
		let results: [MeasurementJSON.Result] = switch type {
			case .http: [.http(statusCode: 200), .http(statusCode: 200), .http(statusCode: 200)]
			case .dns: [.dns([("A", "192.0.2.1", 60)]), .dns([("A", "192.0.2.1", 60)]), .dns([("A", "192.0.2.1", 60)])]
			default: [.ping(avg: 10), .ping(avg: 20), .ping(avg: 30)]
		}

		return .measurement(MeasurementJSON.measurement(id: id, type: type, target: target, results: results))
	}

	/// The measurement `id` with one of its three probes done.
	static func inProgress(_ id: String, target: String = "example.com") -> FakeAPI.Reply {
		.measurement(MeasurementJSON.measurement(id: id, target: target, results: [.ping(avg: 10), .inProgress, .inProgress]))
	}

	/// Queues `count` in-progress polls of `id` and then, unless `finishing` is false, the finished measurement, so
	/// a run stays in progress for a while but never polls for ever.
	static func enqueueSlowPolls(_ api: FakeAPI, _ id: String, count: Int = 400, target: String = "example.com", finishing: Bool = true) {
		for _ in 0..<count {
			api.enqueuePolls(id, inProgress(id, target: target))
		}

		if finishing {
			api.enqueuePolls(id, finished(id, target: target))
		}
	}

	/// Starts the composer's draft and waits until the run it starts finished.
	@MainActor
	static func runToEnd(_ app: TestApp, draft: MeasurementDraft = draft(), id: String = "m1", from origin: RunOrigin = .composer) async throws -> MeasurementRun {
		app.api.enqueueCreate(.created(id: id, probesCount: 3))
		app.api.enqueuePolls(id, finished(id, target: draft.targets.first ?? "example.com", type: draft.type))

		switch origin {
			case .composer:
				app.session.draft = draft
			case .quickMeasure:
				app.session.quickDraft = draft
		}

		let previous = app.session.runID
		app.session.start(from: origin)

		await waitUntil { app.session.runID != previous && app.session.run?.isFinished == true && !app.session.isRunning }

		return try #require(app.session.run)
	}
}
