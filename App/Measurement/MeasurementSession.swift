import Foundation
import GlobalpingKit

/// Where a run was started: the composer of New Measurement, or the quick measure of the menu bar panel. Each
/// shows its own failures; both share the latest run.
enum RunOrigin: Hashable {
	case composer
	case quickMeasure
}

/// The measurements of the app: the composer's draft, the menu bar's quick-measure draft and the latest run, from
/// either. It creates measurements (the comparison target on the first target's probes), polls them until they
/// finish and keeps the run in memory, so both survive switching screens and closing the panel.
@MainActor
@Observable
final class MeasurementSession {
	var draft = MeasurementDraft()
	var quickDraft: MeasurementDraft
	/// The latest run. It stays, and goes on filling in, while a new one is being created, so a start that fails
	/// leaves the previous results as they were. It changes with every snapshot, so only views that show its results
	/// read it; the others go by `runID`, `probeSourceID` and `isRunning`, which change only when the run starts or
	/// ends.
	private(set) var run: MeasurementRun? {
		didSet {
			updateRunState()
		}
	}
	/// The ID of `run`.
	private(set) var runID: UUID?
	/// The measurement whose probes "Run on the Same Probes" and the comparison target reuse.
	private(set) var probeSourceID: String?
	/// Whether results of `run` are still coming in.
	private(set) var isRunning = false
	/// Where the run being created was started; `nil` while none is. Until the API accepts it, `run` is still the
	/// previous one.
	private(set) var startingOrigin: RunOrigin?
	/// Why the last start from each origin failed.
	private(set) var failures: [RunOrigin: RunFailure] = [:]
	/// The latest run started from the quick measure.
	private var quickRunID: UUID?
	/// Whether the panel took that run off.
	private var isQuickRunDismissed = false
	/// Why the comparison target of the current run could not be measured; the first target's results stay.
	private(set) var comparisonFailure: RunFailure?
	/// Why polling the current run stopped early.
	private(set) var pollingFailure: RunFailure? {
		didSet {
			updateRunState()
		}
	}

	private let service: GlobalpingService
	/// Where runs are recorded; `nil` keeps them in memory only, as in previews.
	private let history: MeasurementHistory?
	/// Where the quick measure's choices are remembered (`QuickMeasureDefaults`).
	private let quickMeasureDefaults: UserDefaults
	private let now: () -> Date
	/// How polling waits between requests (`MeasurementPoller`).
	private let sleep: MeasurementPoller.Sleep
	/// Creates the comparison measurement of `run` and polls its targets.
	@ObservationIgnored private var pollingTask: Task<Void, Never>? {
		didSet {
			updateRunState()
		}
	}

	init(
		service: GlobalpingService,
		history: MeasurementHistory? = nil,
		quickDraft: MeasurementDraft = MeasurementDraft(limit: QuickMeasureDefaults.limit),
		quickMeasureDefaults: UserDefaults = .standard,
		now: @escaping () -> Date = { .now },
		sleep: @escaping MeasurementPoller.Sleep = { try await Task.sleep(for: $0) }
	) {
		self.service = service
		self.history = history
		self.quickDraft = quickDraft
		self.quickMeasureDefaults = quickMeasureDefaults
		self.now = now
		self.sleep = sleep
	}

	/// The latest run, while it was started from the quick measure and the panel has not dismissed it. Reads `run`
	/// only then, so the panel doesn't redraw for a run it doesn't show.
	var quickRun: MeasurementRun? {
		hasQuickRun ? run : nil
	}

	/// Whether `quickRun` is there.
	var hasQuickRun: Bool {
		runID != nil && runID == quickRunID && !isQuickRunDismissed
	}

	/// Whether a measurement from the quick measure is being created or running, shown or dismissed.
	var isQuickMeasuring: Bool {
		startingOrigin == .quickMeasure || (runID == quickRunID && isRunning)
	}

	func isStarting(from origin: RunOrigin) -> Bool {
		startingOrigin == origin
	}

	func failure(from origin: RunOrigin) -> RunFailure? {
		failures[origin]
	}

	/// Runs the origin's draft. The quick measure's type, location and probe count are remembered once the API
	/// accepts them.
	func start(from origin: RunOrigin) {
		do {
			let draft = origin == .composer ? draft : quickDraft

			start(try draft.requests(maximumLimit: service.maximumProbeLimit), groupID: nil, origin: origin) { [quickMeasureDefaults] in
				if origin == .quickMeasure {
					QuickMeasureDefaults.remember(draft, in: quickMeasureDefaults)
				}
			}
		} catch {
			failures[origin] = RunFailure(error, accountKind: service.account.kind)
		}
	}

	/// Runs the origin's draft, whatever its targets, type and options, on the probes of the current run, as the
	/// website's "Re-use probes" does; the draft's location and probe count give way to those probes'.
	func startOnSameProbes(from origin: RunOrigin) {
		guard let probeSourceID else {
			return
		}

		do {
			let draft = origin == .composer ? draft : quickDraft
			let requests = try draft.requests(maximumLimit: service.maximumProbeLimit).map { $0.onProbes(of: probeSourceID) }

			start(requests, groupID: nil, origin: origin)
		} catch {
			failures[origin] = RunFailure(error, accountKind: service.account.kind)
		}
	}

	/// The Run button's phase for an origin: starting while its measurement is being created, running while the
	/// latest run is still coming in where the origin shows it. New Measurement shows every run; the panel only its
	/// own.
	func runPhase(for origin: RunOrigin) -> RunButton.Phase {
		if isStarting(from: origin) {
			return .starting
		}

		return isRunning && (origin == .composer || runID == quickRunID) ? .running : .idle
	}

	/// Runs a recorded run's targets again, on the same probes or from the same locations, in the same Run Again
	/// chain.
	func rerun(_ record: MeasurementRecord, onSameProbes: Bool, from origin: RunOrigin) {
		guard let requests = record.rerunRequests(onSameProbes: onSameProbes) else {
			return
		}

		start(requests, groupID: record.groupID, origin: origin)
	}

	func clearFailure(from origin: RunOrigin) {
		failures[origin] = nil
	}

	/// Takes the quick run off the panel. It goes on as the latest run, in New Measurement and the history.
	func dismissQuickRun() {
		isQuickRunDismissed = true
	}

	/// After signing in or out, failures that came from the previous account no longer apply, and a run whose
	/// polling stopped because the credential stopped working is polled again.
	func accountChanged() {
		failures = [:]

		guard case .signInRequired = pollingFailure, let run, !run.isFinished else {
			return
		}

		stopPolling()

		// Unless the history is finishing it meanwhile.
		guard history?.startFollowing(run.id) ?? true else {
			return
		}

		pollingFailure = nil
		pollingTask = Task {
			await self.follow(runID: run.id, now: self.now())
		}
	}

	/// Stops waiting for the remaining results of `run`, which history keeps as they are.
	func stop() {
		guard pollingTask != nil else {
			return
		}

		stopPolling()

		if let run {
			history?.recordEnded(run, status: .stopped)
		}
	}

	/// Fetches the rest of a recorded run that ended before all its results were in, which the API went on measuring,
	/// into its record, and into `run` when it is that one. It only reads the run's measurements, so it uses no tests.
	///
	/// - Returns: The run with its results; `nil` when there was nothing to finish (`MeasurementHistory.canFinish(_:)`),
	///   or it is being finished already. A failure, such as the API no longer having the run, leaves the record as it
	///   was.
	func finish(_ record: MeasurementRecord) async -> Result<MeasurementRun?, RunFailure> {
		guard let history, history.canFinish(record) else {
			return .success(nil)
		}

		do {
			let finished = try await history.finish(record.id)

			if let finished, run?.id == finished.id {
				pollingFailure = nil
				run = finished
			}

			return .success(finished)
		} catch {
			return .failure(RunFailure(error, accountKind: service.account.kind))
		}
	}

	/// Stops following `run`, leaving it to the history.
	private func stopPolling() {
		guard let pollingTask else {
			return
		}

		pollingTask.cancel()
		self.pollingTask = nil

		if let run {
			history?.stopFollowing(run.id)
		}
	}

	/// Keeps the run's ID, probe source and running state in step with the run, setting each only when it changes, so
	/// views that read them redraw when the run starts or ends rather than on every snapshot.
	private func updateRunState() {
		let isRunning = (run.map { !$0.isFinished } ?? false) && pollingFailure == nil && pollingTask != nil

		if runID != run?.id {
			runID = run?.id
		}

		if probeSourceID != run?.probeSourceID {
			probeSourceID = run?.probeSourceID
		}

		if self.isRunning != isRunning {
			self.isRunning = isRunning
		}
	}

	/// Creates the first target's measurement and, once the API accepts it, replaces `run` with the new run. A
	/// start while another is being created, from either origin, is ignored.
	///
	/// - Parameters:
	///   - groupID: The Run Again chain the run continues; `nil` starts a new one.
	///   - onAccepted: Called once the API has accepted the first measurement.
	private func start(_ requests: [MeasurementRequest], groupID: UUID?, origin: RunOrigin, onAccepted: @escaping () -> Void = {}) {
		guard startingOrigin == nil else {
			return
		}

		failures[origin] = nil
		startingOrigin = origin

		Task { [service] in
			let now = self.now()
			let run: MeasurementRun

			defer { startingOrigin = nil }

			do {
				run = try await service.createRun(requests, startedAt: now)
			} catch {
				failures[origin] = Self.failure(for: error, reusing: requests[0].locations, accountKind: service.account.kind)

				return
			}

			onAccepted()

			// Only now does the previous run give way. History goes on polling it if it had not finished.
			stopPolling()

			if let previous = self.run {
				history?.resume(previous.id)
			}

			comparisonFailure = nil
			pollingFailure = nil
			self.run = run

			if origin == .quickMeasure {
				quickRunID = run.id
				isQuickRunDismissed = false
			}

			history?.recordStarted(run, groupID: groupID ?? run.id)

			pollingTask = Task {
				await self.follow(runID: run.id, now: now)
			}
		}
	}

	/// Creates the run's comparison measurement, if it awaits one, and polls the run until it finishes. Once `stop()`
	/// or a newer run cancels it, it must not touch the session; a cancelled request can throw a `URLError` rather
	/// than `CancellationError`, so every step checks `Task.isCancelled`.
	private func follow(runID: UUID, now: Date) async {
		if var created = run, created.id == runID, created.awaitsComparison {
			let error = await service.createComparison(of: &created, now: now)

			guard !Task.isCancelled else {
				return
			}

			run = created
			comparisonFailure = error.map { RunFailure($0, accountKind: service.account.kind) }
			history?.recordTargetsChanged(created)
		}

		await poll(runID: runID)

		guard !Task.isCancelled else {
			return
		}

		pollingTask = nil

		// A run whose polling failed stays in progress, so history polls it again on the next launch.
		if let run {
			history?.recordEnded(run, status: run.isFinished ? .finished : .inProgress)
		}
	}

	/// The failure for a measurement that could not be created. On the probes of an expired measurement it is that
	/// those probes are gone, whatever the API calls it.
	private static func failure(for error: any Error, reusing locations: MeasurementLocations?, accountKind: Account.Kind?) -> RunFailure {
		if case .previousMeasurement = locations, GlobalpingAPIError.isExpiredProbeSource(error) {
			return .notFound
		}

		return RunFailure(error, accountKind: accountKind)
	}

	/// Polls every target of the run until all have finished, updating the run as snapshots arrive.
	private func poll(runID: UUID) async {
		let poller = MeasurementPoller(fetcher: service.client, sleep: sleep)
		let ids = run?.targets.map(\.id) ?? []

		await withTaskGroup(of: Void.self) { group in
			for (index, id) in ids.enumerated() {
				guard let id else {
					continue
				}

				group.addTask {
					await self.poll(measurementID: id, targetIndex: index, runID: runID, poller: poller)
				}
			}
		}
	}

	private func poll(measurementID: String, targetIndex: Int, runID: UUID, poller: MeasurementPoller) async {
		do {
			for try await snapshot in poller.snapshots(of: measurementID) {
				guard run?.id == runID, targetIndex < run?.targets.count ?? 0 else {
					return
				}

				run?.targets[targetIndex].snapshot = snapshot
			}
		} catch {
			if !Task.isCancelled, !(error is CancellationError), run?.id == runID {
				pollingFailure = RunFailure(error, accountKind: service.account.kind)
			}
		}
	}
}
