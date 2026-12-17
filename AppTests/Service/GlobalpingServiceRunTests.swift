import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// Creating runs: the first target's measurement, then the comparison target on its probes.
@Suite("Service runs")
@MainActor
struct GlobalpingServiceRunTests {
	private func requests(_ target: String, type: MeasurementType = .ping) throws -> [MeasurementRequest] {
		try MeasurementDraft(type: type, target: target, location: "Europe", limit: 3).requests(maximumLimit: 50)
	}

	// MARK: - createRun

	@Test("A run creates its first measurement with the request as given")
	func createsTheFirstMeasurement() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		let requests = try requests("example.com")

		let run = try await app.service.createRun(requests, startedAt: app.clock.now)

		#expect(app.api.createdRequests == requests)
		#expect(run.targets.count == 1)
		#expect(run.targets[0].id == "m1")
		#expect(run.targets[0].request == requests[0])
		#expect(run.probeSourceID == "m1")
		#expect(run.type == .ping)
		#expect(run.startedAt == app.clock.now)
		#expect(!run.isComparison)
		#expect(!run.awaitsComparison)
	}

	@Test("A comparison creates only its first measurement and awaits the second")
	func comparisonCreatesOnlyTheFirst() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))
		let requests = try requests("example.com, example.org")

		let run = try await app.service.createRun(requests, startedAt: app.clock.now)

		#expect(app.api.createdRequests.count == 1)
		#expect(app.api.createdRequests.first?.target == "example.com")
		#expect(run.isComparison)
		#expect(run.awaitsComparison)
		#expect(run.targets.map(\.target) == ["example.com", "example.org"])
		#expect(run.targets[0].id == "m1")
		#expect(run.targets[1].id == nil)
	}

	@Test("A comparison target is set to measure on the first target's probes")
	func comparisonTargetIsOnTheSameProbes() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3))

		let run = try await app.service.createRun(try requests("example.com, example.org"), startedAt: app.clock.now)

		#expect(run.targets[1].request.locations == .previousMeasurement(id: "m1"))
		#expect(run.targets[1].request.target == "example.org")
	}

	@Test("A refused first measurement throws the API's error and creates nothing more")
	func refusedFirstMeasurementThrows() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.noProbes, .created(id: "m2"))

		await #expect(throws: GlobalpingAPIError.self) {
			_ = try await app.service.createRun(try requests("example.com, example.org"), startedAt: app.clock.now)
		}

		#expect(app.api.createdRequests.count == 1)
		#expect(app.api.pendingCreates == 1)
	}

	@Test("A run that cannot reach the API throws the connection's error")
	func unreachableAPIThrows() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.failure(.notConnectedToInternet))

		await #expect(throws: URLError.self) {
			_ = try await app.service.createRun(try requests("example.com"), startedAt: app.clock.now)
		}
	}

	@Test("A signed-in run is sent with the account's token")
	func signedInRunCarriesTheToken() async throws {
		let app = TestApp(credential: .apiToken("secret-token"))
		app.api.enqueueCreate(.created(id: "m1"))

		_ = try await app.service.createRun(try requests("example.com"), startedAt: app.clock.now)

		#expect(app.api.authorizations == ["Bearer secret-token"])
	}

	// MARK: - createComparison

	@Test("The comparison measurement is created on the first measurement's probes")
	func createsTheComparison() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), .created(id: "m2", probesCount: 3))
		let requests = try requests("example.com, example.org")
		var run = try await app.service.createRun(requests, startedAt: app.clock.now)

		let error = await app.service.createComparison(of: &run, now: app.clock.now)

		#expect(error == nil)
		#expect(app.api.createdRequests.count == 2)
		#expect(app.api.createdRequests[1].target == "example.org")
		#expect(app.api.createdRequests[1].locations == .previousMeasurement(id: "m1"))
		#expect(app.api.createdRequests[1].options == requests[1].options)
		#expect(run.targets.map(\.id) == ["m1", "m2"])
		#expect(run.isComparison)
		#expect(!run.awaitsComparison)
	}

	@Test("A refused comparison target is dropped, so the first target's results stand, and the error says why")
	func refusedComparisonIsDropped() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3), .validation(["target": "\"target\" does not match any of the allowed types"]))
		var run = try await app.service.createRun(try requests("example.com, example.org"), startedAt: app.clock.now)

		let error = await app.service.createComparison(of: &run, now: app.clock.now)

		let apiError = try #require(error as? GlobalpingAPIError)
		guard case .validation = apiError else {
			Issue.record("Expected a validation error, got \(apiError)")
			return
		}

		#expect(run.targets.count == 1)
		#expect(run.targets[0].id == "m1")
		#expect(run.targets[0].target == "example.com")
		#expect(!run.isComparison)
		#expect(!run.awaitsComparison)
		#expect(run.probeSourceID == "m1")
	}

	@Test("A comparison that could not reach the API is dropped with the connection's error")
	func unreachableComparisonIsDropped() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1"), .failure(.networkConnectionLost))
		var run = try await app.service.createRun(try requests("example.com, example.org"), startedAt: app.clock.now)

		let error = await app.service.createComparison(of: &run, now: app.clock.now)

		#expect(error is URLError)
		#expect(run.targets.count == 1)
		#expect(!run.awaitsComparison)
	}

	@Test("A comparison refused over the hourly limit reports the allowance left")
	func refusedComparisonUpdatesAllowance() async throws {
		let app = TestApp()
		let now = app.clock.now
		app.api.enqueueCreate(
			.created(id: "m1", headers: ["X-RateLimit-Limit": "250", "X-RateLimit-Remaining": "3", "X-RateLimit-Reset": "900"]),
			.rateLimited(remaining: 0, reset: 840)
		)
		var run = try await app.service.createRun(try requests("example.com, example.org"), startedAt: now)

		let error = await app.service.createComparison(of: &run, now: now)

		#expect(error != nil)
		#expect(app.service.allowance == GlobalpingService.Allowance(remaining: 0, limit: 250, resetsAt: now.addingTimeInterval(840), credits: nil))
	}

	@Test("A run without a comparison has none to create and sends nothing")
	func noComparisonToCreate() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1"))
		var run = try await app.service.createRun(try requests("example.com"), startedAt: app.clock.now)
		let before = run

		let error = await app.service.createComparison(of: &run, now: app.clock.now)

		#expect(error == nil)
		#expect(app.api.createdRequests.count == 1)
		#expect(run == before)
	}

	@Test("A comparison already created is not created again")
	func comparisonIsCreatedOnce() async throws {
		let app = TestApp()
		app.api.enqueueCreate(.created(id: "m1"), .created(id: "m2"), .created(id: "m3"))
		var run = try await app.service.createRun(try requests("example.com, example.org"), startedAt: app.clock.now)

		_ = await app.service.createComparison(of: &run, now: app.clock.now)
		let error = await app.service.createComparison(of: &run, now: app.clock.now)

		#expect(error == nil)
		#expect(app.api.createdRequests.count == 2)
		#expect(run.targets.map(\.id) == ["m1", "m2"])
	}
}
