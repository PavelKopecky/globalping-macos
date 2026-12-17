import Foundation
import GlobalpingKit
import SwiftData
import Testing
@testable import Globalping

/// The time as a test sets it, for the types that take a clock.
@MainActor
final class TestClock {
	var now: Date

	init(_ now: Date = TestClock.start) {
		self.now = now
	}

	func advance(by interval: TimeInterval) {
		now = now.addingTimeInterval(interval)
	}

	func advance(minutes: Double) {
		advance(by: minutes * 60)
	}

	/// A fixed start, so tests read the same whatever day they run.
	nonisolated static let start = Date(timeIntervalSince1970: 1_796_040_000) // 2026-12-01 13:20 UTC
}

/// How polling waits in tests: briefly, so a run in progress yields to the test, and cancellably.
let testSleep: MeasurementPoller.Sleep = { _ in try await Task.sleep(for: .milliseconds(2)) }

/// Credential storage whose saved credential cannot be read, as when the user denied the keychain access.
final class UnreadableCredentialStorage: CredentialStorage {
	struct Denied: Error {}

	func load() throws -> Credential? {
		throw Denied()
	}

	func save(_ credential: Credential) throws {}

	func delete() throws {}
}

/// The app's state as `AppDelegate` puts it together, on a fake API, an in-memory history, a test clock and a
/// notifier that keeps what it would have posted.
@MainActor
final class TestApp {
	let api = FakeAPI()
	let clock: TestClock
	let account: Account
	let service: GlobalpingService
	let history: MeasurementHistory
	let session: MeasurementSession
	let runner: ScheduleRunner
	/// Where the quick measure remembers its choices: a suite of its own, removed after the test, never the app's.
	let defaults: UserDefaults
	private nonisolated let defaultsName = "io.globalping.mac.tests.\(UUID().uuidString)"
	private let posted = PostedNotes()

	/// What the notifier posted, in order.
	var notes: [ScheduleNotifier.Note] {
		posted.notes
	}

	/// - Parameters:
	///   - credential: The signed-in credential; `nil` for an anonymous account.
	///   - storage: Where the credential is kept, instead of memory with `credential`.
	///   - isOnline: The network as the service knows it.
	init(
		credential: Credential? = nil,
		storage: (any CredentialStorage)? = nil,
		isOnline: Bool? = true,
		now: Date = TestClock.start
	) {
		clock = TestClock(now)
		account = Account(storage: storage ?? InMemoryCredentialStorage(credential), oauth: nil, appVersion: "1.0.0-test")
		service = GlobalpingService(account: account, session: api.session)
		service.isOnline = isOnline
		history = MeasurementHistory.inMemory(client: service.client, sleep: testSleep)
		defaults = UserDefaults(suiteName: defaultsName)!

		let clock = clock
		let posted = posted
		let notifier = ScheduleNotifier { posted.notes.append($0) }
		session = MeasurementSession(
			service: service,
			history: history,
			quickMeasureDefaults: defaults,
			now: { clock.now },
			sleep: testSleep
		)
		runner = ScheduleRunner(history: history, service: service, notifier: notifier, now: { clock.now }, sleep: testSleep)
	}

	var context: ModelContext {
		history.container.mainContext
	}

	/// Every schedule, oldest first.
	var schedules: [Schedule] {
		(try? context.fetch(FetchDescriptor<Schedule>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
	}

	/// Every record, oldest first.
	var records: [MeasurementRecord] {
		(try? context.fetch(FetchDescriptor<MeasurementRecord>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
	}

	/// Saves a new schedule as the editor does, at the clock's time.
	@discardableResult
	func addSchedule(
		_ draft: MeasurementDraft,
		name: String = "",
		every minutes: Int = 15,
		reusesProbes: Bool = false,
		anchor: String? = nil,
		rules: ScheduleAlertRules = ScheduleAlertRules()
	) -> Schedule {
		let schedule = Schedule(createdAt: clock.now)
		context.insert(schedule)
		schedule.applyEdit(
			name: name,
			template: draft,
			interval: ScheduleInterval(minutes: minutes),
			reusesProbes: reusesProbes,
			anchorMeasurementID: anchor,
			alertRules: rules,
			now: clock.now
		)
		history.save()

		return schedule
	}

	/// Lets the runner run whatever is due at the clock's time, and waits until it has finished every run it started.
	func runDue() async {
		runner.update()
		await runnerIdle()
	}

	/// Waits for the runner's runs, including those it starts after one ends.
	func runnerIdle() async {
		while let run = runner.runInProgress {
			await run.value
		}
	}

	/// The notifications posted since the last call.
	func takeNotes() -> [ScheduleNotifier.Note] {
		defer { posted.notes = [] }

		return posted.notes
	}

	func record(_ id: UUID?) -> MeasurementRecord? {
		id.flatMap { history.record(id: $0) }
	}

	deinit {
		UserDefaults.standard.removePersistentDomain(forName: defaultsName)
	}
}

/// The notifications a `TestApp`'s notifier posted.
@MainActor
private final class PostedNotes {
	var notes: [ScheduleNotifier.Note] = []
}
