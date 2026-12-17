import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// The probe directory behind the location suggestions: one shared `GET /v1/probes`, reloaded once it is three hours
/// old, and kept when a load fails.
@Suite("Service probe directory")
@MainActor
struct GlobalpingServiceProbesTests {
	private let probes: FakeAPI.Reply

	init() throws {
		probes = .json(try TestFixtures.data("live/probes"))
	}

	@Test("Suggestions are missing until the probes have loaded, and there once they have")
	func loadingProbesMakesSuggestions() async {
		let app = TestApp()
		app.api.enqueueProbes(probes)

		#expect(app.service.suggestionIndex == nil)

		await app.service.loadProbes(now: app.clock.now)

		#expect(app.service.suggestionIndex != nil)
		#expect(app.service.suggestionIndex?.probeCount ?? 0 > 0)
		#expect(app.api.probeFetches == 1)
	}

	@Test("Concurrent loads share one request for the probe list")
	func concurrentLoadsShareOneFetch() async {
		let app = TestApp()
		app.api.enqueueProbes(probes)
		let service = app.service
		let now = app.clock.now

		let loads = (0..<4).map { _ in
			Task { await service.loadProbes(now: now) }
		}

		for load in loads {
			await load.value
		}

		#expect(app.api.probeFetches == 1)
		#expect(service.suggestionIndex != nil)
	}

	@Test("A load that joins the one running returns only once the probes have loaded")
	func joiningLoadWaitsForTheResult() async {
		let app = TestApp()
		app.api.enqueueProbes(probes)
		let service = app.service
		let now = app.clock.now

		let loads = (0..<3).map { _ in
			Task {
				await service.loadProbes(now: now)

				return service.suggestionIndex != nil
			}
		}
		var loadedAfterEachCall: [Bool] = []

		for load in loads {
			loadedAfterEachCall.append(await load.value)
		}

		#expect(loadedAfterEachCall == [true, true, true])
		#expect(app.api.probeFetches == 1)
	}

	@Test("A directory younger than three hours is not loaded again")
	func youngDirectoryIsKept() async throws {
		let app = TestApp()
		app.api.enqueueProbes(probes)

		await app.service.loadProbes(now: app.clock.now)
		let first = try #require(app.service.suggestionIndex?.id)

		app.clock.advance(minutes: 60)
		await app.service.loadProbes(now: app.clock.now)
		app.clock.advance(minutes: 119)
		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 1)
		#expect(app.service.suggestionIndex?.id == first)
	}

	@Test("A directory older than three hours is loaded again and replaced")
	func oldDirectoryIsReloaded() async throws {
		let app = TestApp()
		app.api.enqueueProbes(probes)

		await app.service.loadProbes(now: app.clock.now)
		let first = try #require(app.service.suggestionIndex?.id)

		app.clock.advance(minutes: 3 * 60 + 1)
		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 2)
		#expect(app.service.suggestionIndex != nil)
		#expect(app.service.suggestionIndex?.id != first)
	}

	@Test("A directory loaded again stays in use for another three hours")
	func reloadedDirectoryStartsItsOwnAge() async {
		let app = TestApp()
		app.api.enqueueProbes(probes)

		await app.service.loadProbes(now: app.clock.now)
		app.clock.advance(minutes: 4 * 60)
		await app.service.loadProbes(now: app.clock.now)
		app.clock.advance(minutes: 60)
		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 2)
	}

	@Test("A failed reload keeps the last good directory", arguments: [
		FakeAPI.Reply.failure(.notConnectedToInternet),
		FakeAPI.Reply.serverError(503),
	])
	func failedReloadKeepsTheDirectory(failure: FakeAPI.Reply) async throws {
		let app = TestApp()
		app.api.enqueueProbes(probes, failure)

		await app.service.loadProbes(now: app.clock.now)
		let first = try #require(app.service.suggestionIndex?.id)

		app.clock.advance(minutes: 4 * 60)
		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 2)
		#expect(app.service.suggestionIndex?.id == first)
	}

	@Test("After a failed reload the next load tries again rather than waiting three hours")
	func failedReloadIsRetried() async throws {
		let app = TestApp()
		app.api.enqueueProbes(probes, .failure(.notConnectedToInternet), probes)

		await app.service.loadProbes(now: app.clock.now)
		let first = try #require(app.service.suggestionIndex?.id)

		app.clock.advance(minutes: 4 * 60)
		await app.service.loadProbes(now: app.clock.now)
		app.clock.advance(minutes: 1)
		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 3)
		#expect(app.service.suggestionIndex != nil)
		#expect(app.service.suggestionIndex?.id != first)
	}

	@Test("A first load that fails leaves no suggestions, and the next load tries again")
	func failedFirstLoadIsRetried() async {
		let app = TestApp()
		app.api.enqueueProbes(.failure(.notConnectedToInternet), probes)

		await app.service.loadProbes(now: app.clock.now)

		#expect(app.service.suggestionIndex == nil)

		await app.service.loadProbes(now: app.clock.now)

		#expect(app.api.probeFetches == 2)
		#expect(app.service.suggestionIndex != nil)
	}
}
