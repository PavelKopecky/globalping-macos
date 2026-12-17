import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// The hourly allowance as the service keeps it: from `GET /v1/limits` and from the rate limit headers of every
/// measurement created, refused ones included.
@Suite("Service allowance")
@MainActor
struct GlobalpingServiceAllowanceTests {
	private typealias Allowance = GlobalpingService.Allowance

	private func limits(_ name: String) throws -> Limits {
		try JSONDecoder.globalping().decode(Limits.self, from: TestFixtures.data(name))
	}

	private func limits(limit: Int, remaining: Int, reset: Int, credits: Int? = nil) throws -> Limits {
		let creditsJSON = credits.map { #","credits":{"remaining":\#($0)}"# } ?? ""
		let json = """
		{"rateLimit":{"measurements":{"create":{"type":"\(credits == nil ? "ip" : "user")","limit":\(limit),\
		"remaining":\(remaining),"reset":\(reset)}}}\(creditsJSON)}
		"""

		return try JSONDecoder.globalping().decode(Limits.self, from: Data(json.utf8))
	}

	private func pingRequests() throws -> [MeasurementRequest] {
		try MeasurementDraft(target: "example.com", location: "Europe", limit: 3).requests(maximumLimit: 50)
	}

	// MARK: - From the limits

	@Test("There is no allowance until the API reported one")
	func noAllowanceAtFirst() {
		let app = TestApp()

		#expect(app.service.allowance == nil)
	}

	@Test("The anonymous limits set what is left, the limit and when the window resets, without credits")
	func anonymousLimits() throws {
		let app = TestApp()
		let now = app.clock.now

		app.service.update(from: try limits("spec/limits-anonymous"), now: now)

		#expect(app.service.allowance == Allowance(remaining: 95, limit: 100, resetsAt: now.addingTimeInterval(3599), credits: nil))
	}

	@Test("A signed-in user's limits include the credits")
	func authenticatedLimits() throws {
		let app = TestApp(credential: .apiToken("token"))
		let now = app.clock.now

		app.service.update(from: try limits("spec/limits-authenticated"), now: now)

		#expect(app.service.allowance == Allowance(remaining: 240, limit: 250, resetsAt: now.addingTimeInterval(3599), credits: 1000))
	}

	@Test("A reset of 0 in the limits means no window is running")
	func limitsWithoutWindow() throws {
		let app = TestApp()

		app.service.update(from: try limits(limit: 250, remaining: 250, reset: 0), now: app.clock.now)

		#expect(app.service.allowance == Allowance(remaining: 250, limit: 250, resetsAt: nil, credits: nil))
	}

	@Test("New limits replace the allowance")
	func limitsReplaceTheAllowance() throws {
		let app = TestApp()
		let now = app.clock.now

		app.service.update(from: try limits(limit: 250, remaining: 10, reset: 600), now: now)
		app.service.update(from: try limits(limit: 500, remaining: 480, reset: 1200, credits: 30), now: now)

		#expect(app.service.allowance == Allowance(remaining: 480, limit: 500, resetsAt: now.addingTimeInterval(1200), credits: 30))
	}

	@Test("Refreshing fetches the limits")
	func refreshFetchesLimits() async throws {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.json(try TestFixtures.data("spec/limits-authenticated")))
		let now = app.clock.now

		await app.service.refreshAllowance(now: now)

		#expect(app.api.limitFetches == 1)
		#expect(app.service.allowance == Allowance(remaining: 240, limit: 250, resetsAt: now.addingTimeInterval(3599), credits: 1000))
	}

	@Test("A failed refresh keeps the last allowance", arguments: [
		FakeAPI.Reply.failure(.notConnectedToInternet),
		FakeAPI.Reply.serverError(500),
	])
	func failedRefreshKeepsTheAllowance(failure: FakeAPI.Reply) async throws {
		let app = TestApp()
		app.api.enqueueLimits(.json(try TestFixtures.data("spec/limits-anonymous")), failure)

		await app.service.refreshAllowance(now: app.clock.now)
		let known = try #require(app.service.allowance)

		app.clock.advance(minutes: 5)
		await app.service.refreshAllowance(now: app.clock.now)

		#expect(app.api.limitFetches == 2)
		#expect(app.service.allowance == known)
	}

	// MARK: - From rate limit headers

	@Test("Rate limit headers set what is left, the limit and when the window resets")
	func rateLimitHeaders() {
		let app = TestApp()
		let now = app.clock.now

		app.service.update(from: RateLimitInfo(limit: 250, consumed: 3, remaining: 247, reset: 3600, requestCost: 3), now: now)

		#expect(app.service.allowance == Allowance(remaining: 247, limit: 250, resetsAt: now.addingTimeInterval(3600), credits: nil))
	}

	@Test("A reset of 0 in the headers means no window is running")
	func rateLimitHeadersWithoutWindow() {
		let app = TestApp()

		app.service.update(from: RateLimitInfo(limit: 250, remaining: 250, reset: 0), now: app.clock.now)

		#expect(app.service.allowance?.resetsAt == nil)
		#expect(app.service.allowance?.remaining == 250)
	}

	@Test("Headers with the credits left update the credits")
	func rateLimitHeadersWithCredits() throws {
		let app = TestApp(credential: .apiToken("token"))
		let now = app.clock.now
		app.service.update(from: try limits("spec/limits-authenticated"), now: now)

		app.service.update(from: RateLimitInfo(limit: 250, remaining: 0, reset: 900, creditsConsumed: 40, creditsRemaining: 960), now: now)

		#expect(app.service.allowance == Allowance(remaining: 0, limit: 250, resetsAt: now.addingTimeInterval(900), credits: 960))
	}

	@Test("Headers without credits keep the last figure of the credits the API sent")
	func rateLimitHeadersWithoutCreditsKeepThem() throws {
		let app = TestApp(credential: .apiToken("token"))
		let now = app.clock.now
		app.service.update(from: try limits("spec/limits-authenticated"), now: now)

		app.service.update(from: RateLimitInfo(limit: 250, remaining: 237, reset: 3500), now: now)

		#expect(app.service.allowance?.credits == 1000)
		#expect(app.service.allowance?.remaining == 237)
	}

	@Test("A request without rate limit headers changes nothing")
	func missingHeadersChangeNothing() throws {
		let app = TestApp()
		let now = app.clock.now
		app.service.update(from: try limits("spec/limits-anonymous"), now: now)
		let known = app.service.allowance

		app.clock.advance(minutes: 10)
		app.service.update(from: RateLimitInfo?.none, now: app.clock.now)

		#expect(app.service.allowance == known)
	}

	@Test("No headers before any allowance leave it unknown")
	func missingHeadersLeaveNoAllowance() {
		let app = TestApp()

		app.service.update(from: RateLimitInfo?.none, now: app.clock.now)

		#expect(app.service.allowance == nil)
	}

	// MARK: - From creating measurements

	@Test("Creating a measurement updates the allowance from its headers")
	func createdMeasurementUpdatesAllowance() async throws {
		let app = TestApp()
		let now = app.clock.now
		app.api.enqueueCreate(.created(id: "m1", probesCount: 3, headers: [
			"X-RateLimit-Limit": "250",
			"X-RateLimit-Consumed": "3",
			"X-RateLimit-Remaining": "247",
			"X-RateLimit-Reset": "3600",
		]))

		_ = try await app.service.createRun(try pingRequests(), startedAt: now)

		#expect(app.service.allowance == Allowance(remaining: 247, limit: 250, resetsAt: now.addingTimeInterval(3600), credits: nil))
	}

	@Test("A measurement refused over the hourly limit reports what is left")
	func refusedCreateReportsRemaining() async throws {
		let app = TestApp()
		let now = app.clock.now
		app.api.enqueueCreate(.rateLimited(remaining: 2, reset: 600))

		await #expect(throws: GlobalpingAPIError.self) {
			_ = try await app.service.createRun(try pingRequests(), startedAt: now)
		}

		#expect(app.service.allowance == Allowance(remaining: 2, limit: 250, resetsAt: now.addingTimeInterval(600), credits: nil))
	}

	@Test("A measurement refused for lack of credits reports the tests and credits left")
	func refusedForCreditsReportsCredits() async throws {
		let app = TestApp(credential: .apiToken("token"))
		let now = app.clock.now
		app.api.enqueueCreate(.insufficientCredits(remaining: 0, credits: 1, reset: 1200))

		await #expect(throws: GlobalpingAPIError.self) {
			_ = try await app.service.createRun(try pingRequests(), startedAt: now)
		}

		#expect(app.service.allowance == Allowance(remaining: 0, limit: 500, resetsAt: now.addingTimeInterval(1200), credits: 1))
	}

	// MARK: - Allowance figures

	@Test("Coverage takes this hour's tests first")
	func coverageWithinTheHour() {
		let allowance = Allowance(remaining: 10, limit: 250, resetsAt: nil, credits: 5)

		#expect(allowance.coverage(of: 8) == .init(hourly: 8, credits: 0, shortfall: 0))
		#expect(allowance.coverage(of: 10) == .init(hourly: 10, credits: 0, shortfall: 0))
		#expect(allowance.coverage(of: 0) == .init(hourly: 0, credits: 0, shortfall: 0))
	}

	@Test("Coverage pays the tests over this hour's with credits, and the rest falls short")
	func coverageWithCredits() {
		let allowance = Allowance(remaining: 10, limit: 500, resetsAt: nil, credits: 5)

		#expect(allowance.coverage(of: 12) == .init(hourly: 10, credits: 2, shortfall: 0))
		#expect(allowance.coverage(of: 15) == .init(hourly: 10, credits: 5, shortfall: 0))
		#expect(allowance.coverage(of: 20) == .init(hourly: 10, credits: 5, shortfall: 5))
	}

	@Test("Without credits, the tests over this hour's fall short")
	func coverageWithoutCredits() {
		let allowance = Allowance(remaining: 10, limit: 250, resetsAt: nil, credits: nil)

		#expect(allowance.coverage(of: 12) == .init(hourly: 10, credits: 0, shortfall: 2))
		#expect(Allowance(remaining: 0, limit: 250, credits: nil).coverage(of: 3) == .init(hourly: 0, credits: 0, shortfall: 3))
	}

	@Test("With the hour used up, credits pay for everything they cover")
	func coverageWithTheHourUsedUp() {
		let allowance = Allowance(remaining: 0, limit: 500, resetsAt: nil, credits: 100)

		#expect(allowance.coverage(of: 30) == .init(hourly: 0, credits: 30, shortfall: 0))
	}

	@Test("The share left is what remains of the limit, from 0 to 1")
	func remainingFraction() {
		#expect(Allowance(remaining: 125, limit: 250).remainingFraction == 0.5)
		#expect(Allowance(remaining: 250, limit: 250).remainingFraction == 1)
		#expect(Allowance(remaining: 0, limit: 250).remainingFraction == 0)
	}

	@Test("The share left is clamped to 0 through 1")
	func remainingFractionIsClamped() {
		#expect(Allowance(remaining: 600, limit: 500).remainingFraction == 1)
		#expect(Allowance(remaining: -5, limit: 500).remainingFraction == 0)
	}

	@Test("Minutes until a reset are whole minutes rounded up", arguments: [
		(60.0, 1), (61, 2), (119, 2), (120, 2), (3599, 60), (3600, 60), (3601, 61),
	])
	func resetMinutesRoundUp(seconds: TimeInterval, minutes: Int) {
		#expect(Allowance.resetMinutes(in: seconds) == minutes)
	}

	@Test("Minutes until a reset are at least 1", arguments: [0.0, 0.5, 1, 59, -30])
	func resetMinutesAreAtLeastOne(seconds: TimeInterval) {
		#expect(Allowance.resetMinutes(in: seconds) == 1)
	}

	@Test("Minutes until the window resets count from now as resetMinutes does")
	func minutesUntilReset() {
		let now = TestClock.start
		let allowance = Allowance(remaining: 0, limit: 250, resetsAt: now.addingTimeInterval(90))

		#expect(allowance.minutesUntilReset(now: now) == 2)
		#expect(allowance.minutesUntilReset(now: now.addingTimeInterval(30)) == 1)
		#expect(allowance.minutesUntilReset(now: now.addingTimeInterval(-3600)) == 62)
	}

	@Test("There are no minutes until a reset while no window runs")
	func noMinutesWithoutWindow() {
		#expect(Allowance(remaining: 250, limit: 250, resetsAt: nil).minutesUntilReset(now: TestClock.start) == nil)
	}

	// MARK: - Plan limits

	@Test("Anonymous measurements may request up to 50 probes")
	func anonymousProbeLimit() {
		#expect(TestApp().service.maximumProbeLimit == 50)
	}

	@Test("Signed-in measurements may request up to 500 probes")
	func signedInProbeLimit() {
		#expect(TestApp(credential: .apiToken("token")).service.maximumProbeLimit == 500)
	}

	@Test("A saved sign-in the keychain won't give leaves measurements anonymous, at 50 probes")
	func unreadableSignInProbeLimit() {
		#expect(TestApp(storage: UnreadableCredentialStorage()).service.maximumProbeLimit == 50)
	}

	@Test("The hourly limit is the plan's until the API reports one")
	func planHourlyLimit() {
		#expect(TestApp().service.hourlyTestLimit == 250)
		#expect(TestApp(credential: .apiToken("token")).service.hourlyTestLimit == 500)
	}

	@Test("The hourly limit is the allowance's once the API reported one")
	func reportedHourlyLimit() throws {
		let anonymous = TestApp()
		anonymous.service.update(from: try limits("spec/limits-anonymous"), now: anonymous.clock.now)

		let signedIn = TestApp(credential: .apiToken("token"))
		signedIn.service.update(from: RateLimitInfo(limit: 750, remaining: 700, reset: 3600), now: signedIn.clock.now)

		#expect(anonymous.service.hourlyTestLimit == 100)
		#expect(signedIn.service.hourlyTestLimit == 750)
	}
}
