import AppKit
import GlobalpingKit
import OSLog
import SwiftData

/// Runs the schedules while the app runs and the Mac is awake. It waits for the next due schedule with one timer,
/// runs due schedules one after another, each followed to its end and recorded in the history like any other run,
/// and then evaluates the schedule's alert rules. After sleep or a late launch, every overdue schedule runs once;
/// missed runs are never made up (`ScheduleTiming`).
///
/// - While any schedule is enabled, the app holds a process activity that allows idle system sleep but keeps App Nap
///   from throttling the timer and the polling. `NSBackgroundActivityScheduler` was not used: it is meant for
///   deferrable maintenance, and the system may postpone it far beyond a five-minute interval.
/// - No schedule runs while the Mac is offline, for a few seconds after it wakes while the network comes back, or while
///   the account needs signing in again: its credential stopped working, so every request would fail, or the saved one
///   could not be read, so runs would go out without it (`Account.schedulesSignInProblem`). A run that cannot
///   reach the API is tried again a minute later, and every other run waits with it; a run the API answers with a
///   server error is tried again a minute later on its own, so the other schedules keep their turn. Neither alerts:
///   an outage says nothing about the schedule's target, and neither does one on a compared second target.
/// - A refused run pauses the schedule when retrying cannot help: the hourly limit or the credits ran out, or its
///   settings stopped being valid, such as a probe count over the limit after signing out.
@MainActor
@Observable
final class ScheduleRunner {
	/// What holds every schedule.
	enum Hold {
		/// The account needs signing in again.
		case signIn
		/// The Mac is offline.
		case network
	}

	/// The schedule whose run is being created or followed.
	private(set) var runningID: UUID?

	private let history: MeasurementHistory
	private let service: GlobalpingService
	let notifier: ScheduleNotifier
	private let now: () -> Date
	/// How polling, and a poll that lost the connection, wait (`MeasurementPoller`).
	private let sleep: MeasurementPoller.Sleep

	@ObservationIgnored private var timer: Task<Void, Never>?
	@ObservationIgnored private var runTask: Task<Void, Never>?
	/// Schedules to run as soon as possible, from Run Now.
	@ObservationIgnored private var manualQueue: [UUID] = []
	@ObservationIgnored private var activity: (any NSObjectProtocol)?
	@ObservationIgnored private var observers: [any NSObjectProtocol] = []
	/// Until when runs wait after the Mac woke, for the network to come back.
	@ObservationIgnored private var settlesAt: Date?
	@ObservationIgnored private var lastMaintenance: Date?
	@ObservationIgnored private var hasNotifiedSignIn = false

	/// How long runs wait after the Mac wakes.
	private static let wakeSettleTime: TimeInterval = 10
	/// How long a run waits to be tried again after it could not reach the API or met a server error.
	private static let createRetryDelay: TimeInterval = 60
	/// How often a poll that lost the connection, such as when the Mac slept, tries again before the run counts as failed.
	private static let pollRetries = 4
	private static let pollRetryDelay = Duration.seconds(15)
	private static let logger = Logger(subsystem: "io.globalping.mac", category: "Schedules")

	init(
		history: MeasurementHistory,
		service: GlobalpingService,
		notifier: ScheduleNotifier,
		now: @escaping () -> Date = { .now },
		sleep: @escaping MeasurementPoller.Sleep = { try await Task.sleep(for: $0) }
	) {
		self.history = history
		self.service = service
		self.notifier = notifier
		self.now = now
		self.sleep = sleep
	}

	private var context: ModelContext {
		history.container.mainContext
	}

	// MARK: - Lifecycle

	func start() {
		let workspace = NSWorkspace.shared.notificationCenter

		observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else {
					return
				}

				self.didWake(now: self.now())
			}
		})

		observers.append(NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.update()
			}
		})

		observeAccountAndNetwork()
		update()
	}

	/// Called after the Mac woke, or as a simulated wake from the debug menu: runs wait a moment for the network,
	/// then every overdue schedule runs once.
	func didWake(now: Date) {
		settlesAt = now.addingTimeInterval(Self.wakeSettleTime)
		update()
	}

	/// Runs a schedule as soon as the run in progress, if any, has ended. The interval starts over from the run.
	func runNow(_ schedule: Schedule) {
		if !manualQueue.contains(schedule.id) && runningID != schedule.id {
			manualQueue.append(schedule.id)
		}

		update()
	}

	/// Pauses or resumes a schedule for the user, and waits for its next run accordingly.
	func setEnabled(_ isEnabled: Bool, for schedule: Schedule) {
		if isEnabled {
			schedule.resume(now: now())
		} else {
			schedule.pause()
		}

		history.save()
		update()
	}

	/// Deletes a schedule, and its runs unless `keepingRuns`, and stops waiting for it.
	func delete(_ schedule: Schedule, keepingRuns: Bool) {
		history.delete(schedule, keepingRuns: keepingRuns)
		update()
	}

	/// The run in progress, from creating its measurements to evaluating its alerts, for tests to wait for.
	var runInProgress: Task<Void, Never>? {
		runTask
	}

	/// Whether `schedule`'s run is being created or followed.
	func isRunning(_ schedule: Schedule) -> Bool {
		runningID == schedule.id
	}

	/// What holds every schedule, if anything. The network counts only once it is known to be down, so a launch does
	/// not show the schedules held while it waits for the first word on the network.
	var hold: Hold? {
		if service.account.schedulesSignInProblem != nil {
			.signIn
		} else if service.isOnline == false {
			.network
		} else {
			nil
		}
	}

	// MARK: - Waiting

	/// Reads the schedules and runs the next due one, or waits for it. Call it after schedules changed, such as after
	/// an edit; while a run is in progress it only updates the process activity, and runs again when the run ends.
	func update() {
		timer?.cancel()
		timer = nil

		let now = self.now()
		let schedules = (try? context.fetch(FetchDescriptor<Schedule>.allSchedules)) ?? []

		setKeepsTimersPrecise(schedules.contains(where: \.isEnabled))
		maintainHistoryIfDue(now: now)

		if service.account.schedulesSignInProblem == nil {
			hasNotifiedSignIn = false
		}

		guard runTask == nil else {
			return
		}

		// A due time further out than one interval only comes from the clock being set back.
		for schedule in schedules where schedule.isEnabled {
			let due = schedule.nextDueAt.map { ScheduleTiming.clampedDue($0, interval: schedule.interval, now: now) }
				?? ScheduleTiming.dueWhenStarted(lastRunAt: schedule.lastRunAt, interval: schedule.interval, now: now)

			if due != schedule.nextDueAt {
				schedule.nextDueAt = due
			}
		}

		history.save()
		manualQueue.removeAll { id in !schedules.contains { $0.id == id } }

		// The account, the network or a wake holds every run; the account and the network report when they change.
		if let problem = service.account.schedulesSignInProblem {
			if !hasNotifiedSignIn, schedules.contains(where: \.isEnabled) {
				hasNotifiedSignIn = true
				notifier.notifySignInRequired(problem)
			}

			return
		}

		// `nil` until the service hears about the network, so a launch before the network is up waits for it.
		guard service.isOnline == true else {
			return
		}

		if let settlesAt, settlesAt > now {
			wake(at: settlesAt)
			return
		}

		let slots = schedules.map(\.slot)
		let manual = manualQueue.first

		if let id = manual ?? ScheduleTiming.due(slots, now: now).first {
			manualQueue.removeAll { $0 == id }

			runTask = Task {
				await self.run(id, isManual: id == manual, now: now)
				self.runTask = nil
				self.update()
			}
		} else if let next = ScheduleTiming.nextWake(slots, now: now) {
			wake(at: next)
		}
	}

	private func wake(at date: Date) {
		timer = Task {
			do {
				// The continuous clock keeps counting while the Mac sleeps, so an elapsed deadline fires on wake.
				try await Task.sleep(for: .seconds(max(date.timeIntervalSince(self.now()), 0)), tolerance: .seconds(1))
			} catch {
				return
			}

			self.update()
		}
	}

	private func observeAccountAndNetwork() {
		withObservationTracking {
			_ = service.account.schedulesSignInProblem
			_ = service.isOnline
		} onChange: { [weak self] in
			Task { @MainActor in
				self?.update()
				self?.observeAccountAndNetwork()
			}
		}
	}

	/// Holds or ends the activity that keeps App Nap from delaying the timer and the polling.
	private func setKeepsTimersPrecise(_ isNeeded: Bool) {
		if isNeeded, activity == nil {
			activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Running scheduled measurements")
		} else if !isNeeded, let activity {
			ProcessInfo.processInfo.endActivity(activity)
			self.activity = nil
		}
	}

	/// The app may run for weeks from login, so retention is applied once a day as well as at launch.
	private func maintainHistoryIfDue(now: Date) {
		guard let lastMaintenance else {
			// Launching applied it just now.
			self.lastMaintenance = now
			return
		}

		if now.timeIntervalSince(lastMaintenance) > 24 * 3600 {
			self.lastMaintenance = now
			history.maintain(now: now)
		}
	}

	// MARK: - Running

	private func schedule(_ id: UUID) -> Schedule? {
		var descriptor = FetchDescriptor<Schedule>(predicate: #Predicate { $0.id == id })
		descriptor.fetchLimit = 1

		return try? context.fetch(descriptor).first
	}

	/// Creates the schedule's measurements, on its reused probes when it has them, follows them to their end, records
	/// the run and evaluates the alert rules.
	private func run(_ id: UUID, isManual: Bool, now: Date) async {
		guard let schedule = schedule(id) else {
			return
		}

		guard let draft = schedule.template else {
			pause(schedule, reason: "The schedule’s measurement could not be read. Edit the schedule to set it again.")
			return
		}

		runningID = id
		defer { runningID = nil }

		let due = schedule.nextDueAt ?? now
		let type = draft.type
		let setup = RunSetup(schedule)

		schedule.lastRunAt = now

		if schedule.isEnabled {
			schedule.nextDueAt = isManual
				? ScheduleTiming.dueAfterManualRun(interval: schedule.interval, now: now)
				: ScheduleTiming.nextDue(after: due, interval: schedule.interval, now: now)
		}

		history.save()

		let fresh: [MeasurementRequest]

		do {
			fresh = try draft.requests(maximumLimit: service.maximumProbeLimit)
		} catch {
			pause(schedule, reason: "The schedule’s settings no longer work: \(error.message) Edit the schedule to run it again.")
			return
		}

		let anchor = schedule.reusesProbes ? schedule.anchorMeasurementID : nil
		var renewal: ScheduleProbeRenewal?
		var run: MeasurementRun

		do {
			do {
				run = try await service.createRun(anchor.map { anchor in fresh.map { $0.onProbes(of: anchor) } } ?? fresh, startedAt: now)
			} catch let error where anchor != nil && GlobalpingAPIError.isExpiredProbeSource(error) {
				renewal = .anchorExpired
				run = try await service.createRun(fresh, startedAt: now)
			}
		} catch {
			createFailed(id, error: error, type: type, due: due, setup: setup, now: now)
			return
		}

		// Deleted while its measurement was being created.
		guard let schedule = self.schedule(id) else {
			return
		}

		let isOnNewProbes = anchor == nil || renewal != nil

		if setup.matches(schedule), schedule.reusesProbes, isOnNewProbes {
			schedule.anchorMeasurementID = run.probeSourceID
		}

		history.recordStarted(run, groupID: run.id, schedule: schedule, probeRenewal: renewal)
		schedule.lastRunID = run.id
		history.save()

		var comparisonError: (any Error)?

		if run.awaitsComparison {
			comparisonError = await service.createComparison(of: &run, now: now)
			history.recordTargetsChanged(run)
		}

		let comparisonFailure = comparisonError.map { RunFailure($0, accountKind: service.account.kind) }

		let pollingFailure = await poll(&run)

		// A run whose polling failed stays in progress, so the history polls it again on the next launch.
		history.recordEnded(run, status: run.isFinished ? .finished : .inProgress)

		// Edited while it ran: this run's figures say nothing about the schedule's new measurement or probes.
		guard let schedule = self.schedule(id), setup.matches(schedule) else {
			return
		}

		let rules = schedule.alertRules
		let hasOfflineProbes = run.targets.indices.contains { index in
			run.results(forTarget: index).contains { $0.result.status == .offline }
		}

		if let pollingFailure {
			schedule.lastFailure = pollingFailure.sentences(after: RunFailure.pollingTitle)
			applyFailedRun(of: type, to: schedule, recordID: run.id)

			// The old probes' DNS answers say nothing about the new ones, which the next run reuses.
			if isOnNewProbes {
				schedule.lastDnsAnswers = nil
			}
		} else {
			var conditions = rules.conditions(
				for: run,
				targetCount: fresh.count,
				previousConditions: schedule.alerting,
				previousDnsAnswers: isOnNewProbes ? nil : schedule.lastDnsAnswers
			)

			// New probes start a new baseline; on the same probes only a run that observed everything replaces it.
			if type == .dns {
				let answers = ScheduleAlertRules.dnsAnswers(of: run, targetCount: fresh.count)

				if isOnNewProbes || answers != nil {
					schedule.lastDnsAnswers = answers
				}
			}

			if let comparisonError, let comparisonFailure {
				schedule.lastFailure = comparisonFailure.sentences(after: "The second target could not be measured")

				if !GlobalpingClient.isTransient(comparisonError) {
					conditions.formUnion(rules.conditionsForFailedRun(of: type))
				}
			} else {
				schedule.lastFailure = nil
			}

			applyAlerts(conditions, to: schedule, recordID: run.id)
		}

		if schedule.reusesProbes, hasOfflineProbes {
			schedule.anchorMeasurementID = nil

			if let record = history.record(id: run.id), record.probeRenewal == nil {
				record.probeRenewal = .probesOffline
			}
		}

		// Retrying cannot help these: like a refused first target, they pause the schedule.
		if let comparisonFailure, Self.pausesSchedule(comparisonFailure) {
			pause(schedule, reason: comparisonFailure.sentences(after: nil))
		}

		history.save()
	}

	/// What a run was made from, to tell whether the schedule was edited while it ran.
	private struct RunSetup {
		let templateJSON: Data
		let reusesProbes: Bool

		init(_ schedule: Schedule) {
			templateJSON = schedule.templateJSON
			reusesProbes = schedule.reusesProbes
		}

		func matches(_ schedule: Schedule) -> Bool {
			schedule.templateJSON == templateJSON && schedule.reusesProbes == reusesProbes
		}
	}

	/// Polls every target to its end. A lost connection, such as when the Mac went to sleep during the run, or a server
	/// error is retried a few times more than the poller does, since the API keeps the results; other errors end the run.
	private func poll(_ run: inout MeasurementRun) async -> RunFailure? {
		let poller = MeasurementPoller(fetcher: service.client, sleep: sleep)

		for index in run.targets.indices {
			guard let measurementID = run.targets[index].id else {
				continue
			}

			var retries = 0

			while true {
				do {
					for try await snapshot in poller.snapshots(of: measurementID) {
						run.targets[index].snapshot = snapshot
					}

					break
				} catch where GlobalpingClient.isTransient(error) && retries < Self.pollRetries {
					retries += 1
					Self.logger.info("Polling a scheduled run failed, retrying: \(error.localizedDescription, privacy: .public)")
					try? await sleep(Self.pollRetryDelay)
				} catch {
					return RunFailure(error, accountKind: service.account.kind)
				}
			}
		}

		return nil
	}

	/// A run the API did not accept: the schedule tries again shortly after an outage, pauses when retrying cannot
	/// help, waits for a sign-in, or records the failure, which alerts like a failed run. A refusal of the run's settings
	/// is ignored when the schedule was edited meanwhile. `now` is when the run started.
	private func createFailed(_ id: UUID, error: any Error, type: MeasurementType, due: Date, setup: RunSetup, now: Date) {
		guard let schedule = schedule(id) else {
			return
		}

		let failure = RunFailure(error, accountKind: service.account.kind)

		// The API had an outage, or could not be reached, such as right after a wake before the network is back: the run
		// is tried again shortly, and says nothing about the target.
		if GlobalpingClient.isTransient(error) {
			let retryAt = now.addingTimeInterval(Self.createRetryDelay)
			schedule.lastFailure = failure.sentences(after: nil)

			if error is URLError {
				// Every other run would fail the same way.
				if schedule.isEnabled {
					schedule.nextDueAt = due
				}

				settlesAt = retryAt
			} else if schedule.isEnabled {
				// Only this request may be what the API fails on.
				schedule.nextDueAt = retryAt
			}

			history.save()
			return
		}

		// Edited while its measurement was being created: a refusal of the old settings says nothing about the new ones,
		// while one about the account or the service still holds.
		let isOfCurrentSettings = setup.matches(schedule)

		switch failure {
			case .invalidFields where !isOfCurrentSettings:
				break
			case _ where Self.pausesSchedule(failure):
				pause(schedule, reason: failure.sentences(after: nil))
			case .signInRequired:
				// It runs once the account signs in again; until then nothing runs (`update()`).
				schedule.lastFailure = failure.sentences(after: nil)

				if schedule.isEnabled {
					schedule.nextDueAt = due
				}
			default:
				if isOfCurrentSettings {
					schedule.lastFailure = failure.sentences(after: nil)
					applyFailedRun(of: type, to: schedule, recordID: nil)
				}
		}

		history.save()
	}

	/// Refusals that retrying cannot help: the hourly limit or the credits ran out, or the settings stopped working.
	private static func pausesSchedule(_ failure: RunFailure) -> Bool {
		switch failure {
			case .rateLimited, .insufficientCredits, .invalidFields: true
			default: false
		}
	}

	/// A run that measured nothing: it meets the failed-run rule, and the other conditions stay as the last run that
	/// measured left them, so a failure never reads as back to normal.
	private func applyFailedRun(of type: MeasurementType, to schedule: Schedule, recordID: UUID?) {
		let conditions = schedule.alerting.subtracting([.runFailed]).union(schedule.alertRules.conditionsForFailedRun(of: type))
		applyAlerts(conditions, to: schedule, recordID: recordID)
	}

	private func pause(_ schedule: Schedule, reason: String) {
		schedule.pause(reason: reason)
		history.save()
		notifier.notifyPaused(schedule)
	}

	/// Keeps the conditions the run met and notifies when the schedule starts or stops alerting.
	private func applyAlerts(_ conditions: Set<ScheduleAlertCondition>, to schedule: Schedule, recordID: UUID?) {
		let previous = schedule.alerting
		schedule.alerting = conditions

		if let transition = ScheduleAlertTransition(from: previous, to: conditions) {
			notifier.notify(transition, schedule: schedule, recordID: recordID)
		}
	}
}
