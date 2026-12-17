import Foundation
import GlobalpingKit
import Network

/// The app's connection to the Globalping API: the client, signed in through `account`, whether the Mac is online,
/// the probes currently online (for location suggestions) and the hourly allowance. One instance is shared through the
/// environment.
@MainActor
@Observable
final class GlobalpingService {
	/// The probes online when the directory was last loaded, indexed for location suggestions.
	private struct ProbeDirectory {
		let index: LocationSuggestionIndex
		let loadedAt: Date
	}

	/// Where loading the probe directory stands.
	private enum ProbeLoad {
		case idle
		case running(Task<Void, Never>)
		case failed
	}

	/// How many tests can still be run this hour, and with credits after that.
	struct Allowance: Equatable {
		var remaining: Int
		var limit: Int
		/// When the hourly window resets; `nil` before the first test of the window, which starts it.
		var resetsAt: Date?
		/// The credits left when signed in. The API reports them with the limits, and with a measurement only when it
		/// used or needed credits, so this is the last figure it sent.
		var credits: Int?

		/// How a measurement of up to `cost` tests would be paid: tests from this hour first, then a credit for each
		/// test over the limit.
		func coverage(of cost: Int) -> Coverage {
			let hourly = min(cost, max(remaining, 0))
			let overflow = cost - hourly

			return Coverage(hourly: hourly, credits: min(overflow, max(credits ?? 0, 0)), shortfall: max(overflow - max(credits ?? 0, 0), 0))
		}

		/// The share of the hour's tests left, from 0 to 1, for the meters.
		var remainingFraction: Double {
			min(max(Double(remaining) / Double(max(limit, 1)), 0), 1)
		}

		/// The minutes until the hourly window resets, as `resetMinutes(in:)` counts them; `nil` while no window runs.
		func minutesUntilReset(now: Date) -> Int? {
			guard let resetsAt, resetsAt > now else {
				return nil
			}

			return Self.resetMinutes(in: resetsAt.timeIntervalSince(now))
		}

		/// Whole minutes until a reset `seconds` away, rounded up so that the count never says the tests are back
		/// before they are, and at least 1.
		static func resetMinutes(in seconds: TimeInterval) -> Int {
			max(1, Int((seconds / 60).rounded(.up)))
		}
	}

	struct Coverage: Equatable {
		/// Tests from this hour's allowance.
		var hourly: Int
		/// Tests paid with credits.
		var credits: Int
		/// Tests that neither covers: the API would refuse the measurement.
		var shortfall: Int
	}

	/// What the API allows without an account and with one: tests an hour, and probes per measurement. The current
	/// figures come from `GET /v1/limits`; these describe the plans.
	nonisolated static let anonymousHourlyTests = 250
	nonisolated static let signedInHourlyTests = 500
	nonisolated static let anonymousProbeLimit = 50
	nonisolated static let signedInProbeLimit = 500
	/// How long a probe directory is used before `loadProbes()` loads it again, so that suggestions follow the probes
	/// that come and go while the app stays open.
	private static let probeDirectoryMaxAge: TimeInterval = 3 * 60 * 60

	let account: Account
	let client: GlobalpingClient
	/// Whether the Mac has a network connection; `nil` until `monitorNetwork()` hears first, and in previews. Tests set
	/// it themselves.
	var isOnline: Bool?
	private var probeDirectory: ProbeDirectory?
	@ObservationIgnored private var probeLoad = ProbeLoad.idle
	private(set) var allowance: Allowance?
	@ObservationIgnored private var pathMonitor: NWPathMonitor?

	/// - Parameter session: Where the client sends its requests, such as a test's canned responses.
	init(account: Account, session: URLSession = .globalping) {
		self.account = account
		self.client = GlobalpingClient(appVersion: Bundle.main.appVersion, tokenProvider: account.tokens, session: session)
	}

	/// The most probes a measurement may request.
	var maximumProbeLimit: Int {
		account.isSignedIn ? Self.signedInProbeLimit : Self.anonymousProbeLimit
	}

	/// The tests an hour: the allowance's limit, or the plan's until the API has reported one.
	var hourlyTestLimit: Int {
		allowance?.limit ?? (account.isSignedIn ? Self.signedInHourlyTests : Self.anonymousHourlyTests)
	}

	/// The location suggestions from the probes online, once they have loaded; `loadProbes()` loads them.
	var suggestionIndex: LocationSuggestionIndex? {
		probeDirectory?.index
	}

	/// Follows the Mac's network connection for `isOnline`. When it comes back after the probe directory failed to
	/// load, it loads again.
	func monitorNetwork() {
		guard pathMonitor == nil else {
			return
		}

		let monitor = NWPathMonitor()

		monitor.pathUpdateHandler = { [weak self] path in
			let isOnline = path.status == .satisfied

			MainActor.assumeIsolated {
				guard let self, self.isOnline != isOnline else {
					return
				}

				self.isOnline = isOnline

				if isOnline, case .failed = self.probeLoad {
					Task {
						await self.loadProbes()
					}
				}
			}
		}

		// On the main queue, so the updates apply in the order they come.
		monitor.start(queue: .main)
		pathMonitor = monitor
	}

	/// Loads the probe directory unless one younger than `probeDirectoryMaxAge` is loaded, or waits for the load
	/// already running. The current directory stays in use until a new one replaces it, and a failed load leaves it as
	/// it was, to be retried.
	func loadProbes(now: Date = .now) async {
		if case .running(let load) = probeLoad {
			await load.value
			return
		}

		if let probeDirectory, now.timeIntervalSince(probeDirectory.loadedAt) < Self.probeDirectoryMaxAge {
			return
		}

		// Not tied to the caller, so a view that goes away does not cancel the load the others wait for.
		let load = Task {
			do {
				let probes = try await client.probes()
				// Indexing thousands of probes takes a moment, so it happens off the main actor.
				let index = await Task.detached(priority: .userInitiated) { LocationSuggestionIndex(probes: probes) }.value
				probeDirectory = ProbeDirectory(index: index, loadedAt: now)
				probeLoad = .idle
			} catch {
				probeLoad = .failed
			}
		}

		probeLoad = .running(load)
		await load.value
	}

	/// Fetches the current allowance. Failures keep the last known one, which is only an estimate anyway; a rejected
	/// credential shows on the account instead.
	func refreshAllowance(now: Date = .now) async {
		guard let limits = try? await client.limits() else {
			return
		}

		update(from: limits, now: now)
	}

	/// Replaces the allowance with the one in a `GET /v1/limits` response, such as after signing in.
	func update(from limits: Limits, now: Date) {
		let create = limits.measurementsCreate

		allowance = Allowance(
			remaining: create.remaining,
			limit: create.limit,
			resetsAt: Self.resetDate(in: create.reset, now: now),
			credits: limits.creditsRemaining
		)
	}

	/// Updates the allowance from the rate limit headers of a request.
	func update(from rateLimit: RateLimitInfo?, now: Date) {
		guard let rateLimit, let remaining = rateLimit.remaining else {
			return
		}

		allowance = Allowance(
			remaining: remaining,
			limit: rateLimit.limit ?? allowance?.limit ?? remaining,
			resetsAt: rateLimit.reset.map { Self.resetDate(in: $0, now: now) } ?? allowance?.resetsAt,
			credits: rateLimit.creditsRemaining ?? allowance?.credits
		)
	}

	/// The API reports a reset of 0 while no window is running.
	private static func resetDate(in seconds: Int, now: Date) -> Date? {
		seconds > 0 ? now.addingTimeInterval(TimeInterval(seconds)) : nil
	}

	/// Forgets the allowance of the previous account and fetches the current one, after signing out.
	func accountChanged() async {
		allowance = nil
		await refreshAllowance()
	}

	// MARK: - Creating runs

	/// Creates a run's first measurement. A comparison target is set to measure on the same probes; create it with
	/// `createComparison(of:now:)` once the run is recorded. New Measurement, the menu bar and the schedules all start
	/// runs this way.
	func createRun(_ requests: [MeasurementRequest], startedAt now: Date) async throws -> MeasurementRun {
		let first = try await createMeasurement(requests[0], now: now)
		let sent = [requests[0]] + requests.dropFirst().map { $0.onProbes(of: first.id) }

		var run = MeasurementRun(startedAt: now, requests: sent)
		run.targets[0].id = first.id

		return run
	}

	/// Creates the comparison measurement of a run from `createRun(_:startedAt:)`, if it awaits one. When the API
	/// refuses it, the target is dropped, so the first target's results stand, and the error says why.
	func createComparison(of run: inout MeasurementRun, now: Date) async -> (any Error)? {
		guard run.awaitsComparison else {
			return nil
		}

		do {
			run.targets[1].id = try await createMeasurement(run.targets[1].request, now: now).id

			return nil
		} catch {
			run.targets.removeLast()

			return error
		}
	}

	/// Creates a measurement. The allowance follows the API's answer either way: a request over the limit reports the
	/// allowance left.
	private func createMeasurement(_ request: MeasurementRequest, now: Date) async throws -> CreatedMeasurement {
		do {
			let created = try await client.createMeasurement(request)
			update(from: created.rateLimit, now: now)

			return created
		} catch {
			update(from: (error as? GlobalpingAPIError)?.rateLimit, now: now)

			throw error
		}
	}
}

extension Bundle {
	/// `CFBundleShortVersionString`, sent in the API's `User-Agent`.
	var appVersion: String {
		object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
	}
}
