import Foundation
import GlobalpingKit
import OSLog
import SwiftData

/// The measurements kept on this Mac. The API keeps results for a limited time and lists none per user, so every
/// run from the composer, the menu bar panel and the schedules is recorded here: when the API accepts it, again when
/// its results are in, and with the results of every target as the API sent them. Runs the app stopped following
/// before they finished, such as when it quit, are polled again until the API has no more results for them; runs that
/// ended before all their results were in, stopped by the user or left when polling failed, are finished the same way
/// on request. It knows who follows each run (`RunFollower`), so no two ever poll and save the same record.
///
/// Deleting records is undoable. The main context has no undo manager: SwiftData's own undo restores nothing once
/// a deletion was saved, and stops the app when the record has results.
@MainActor
@Observable
final class MeasurementHistory {
	let container: ModelContainer
	/// Whether the store in Application Support could not be opened, such as one a newer version of the app changed,
	/// so this history runs on an empty store in memory: nothing recorded meanwhile is kept after quitting, and the
	/// file is left as it was.
	let couldNotOpenStore: Bool
	private let client: any MeasurementFetching
	/// Who follows each recorded run being followed right now, so a run is never polled and saved by two.
	private var followers: [UUID: RunFollower] = [:]
	/// The latest retention pass (`maintain(now:)`, `prune(keeping:now:)`); each waits for the one before it.
	private var maintenance: Task<Void, Never>?
	/// How polling waits between requests (`MeasurementPoller`).
	private let sleep: MeasurementPoller.Sleep

	private static let logger = Logger(subsystem: "io.globalping.mac", category: "History")

	private init(
		container: ModelContainer,
		couldNotOpenStore: Bool,
		client: any MeasurementFetching,
		sleep: @escaping MeasurementPoller.Sleep = { try await Task.sleep(for: $0) }
	) {
		self.container = container
		self.couldNotOpenStore = couldNotOpenStore
		self.client = client
		self.sleep = sleep
	}

	/// The history in the store in Application Support, or in an empty one in memory when it cannot be opened, so the
	/// app still runs.
	///
	/// - Parameter storeURL: The store's file instead of the one in Application Support, for tests.
	static func live(client: any MeasurementFetching, storeURL: URL? = nil) -> MeasurementHistory {
		let schema = Self.schema
		let configuration = storeURL.map { ModelConfiguration("History", schema: schema, url: $0) } ?? ModelConfiguration("History", schema: schema)

		do {
			let container = try ModelContainer(for: schema, migrationPlan: HistoryMigrationPlan.self, configurations: configuration)

			return MeasurementHistory(container: container, couldNotOpenStore: false, client: client)
		} catch {
			logger.error("Could not open the history store: \(error.localizedDescription, privacy: .public)")

			return MeasurementHistory(container: inMemoryContainer(), couldNotOpenStore: true, client: client)
		}
	}

	/// An empty history in memory, for previews and tests.
	///
	/// - Parameter sleep: How polling waits between requests.
	static func inMemory(
		client: any MeasurementFetching,
		sleep: @escaping MeasurementPoller.Sleep = { try await Task.sleep(for: $0) }
	) -> MeasurementHistory {
		MeasurementHistory(container: inMemoryContainer(), couldNotOpenStore: false, client: client, sleep: sleep)
	}

	private static var schema: Schema {
		Schema(versionedSchema: HistorySchemaV5.self)
	}

	private static func inMemoryContainer() -> ModelContainer {
		let schema = Self.schema

		// Opening a store in memory only fails with an invalid schema, which is a programming error.
		// swiftlint:disable:next force_try
		return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
	}

	private var context: ModelContext {
		container.mainContext
	}

	// MARK: - Recording runs

	/// Records a run the API accepted, before its results come in. Its caller follows it (`RunFollower.starter`) until
	/// `recordEnded(_:status:)` or `stopFollowing(_:)`.
	///
	/// - Parameters:
	///   - schedule: The schedule that ran it.
	///   - probeRenewal: Why a schedule run measured from new probes rather than reusing earlier ones.
	func recordStarted(_ run: MeasurementRun, groupID: UUID, schedule: Schedule? = nil, probeRenewal: ScheduleProbeRenewal? = nil) {
		let record = MeasurementRecord(
			id: run.id,
			groupID: groupID,
			createdAt: run.startedAt,
			type: run.type.rawValue,
			requestsJSON: Self.encodedRequests(of: run)
		)

		record.apply(run, includingResults: false)
		context.insert(record)
		record.schedule = schedule
		record.isScheduled = schedule != nil
		record.probeRenewal = probeRenewal
		followers[run.id] = .starter

		save()
	}

	/// Updates a recorded run's targets, for example once its comparison measurement was created or could not be.
	func recordTargetsChanged(_ run: MeasurementRun) {
		guard let record = record(id: run.id) else {
			return
		}

		record.requestsJSON = Self.encodedRequests(of: run)
		record.apply(run, includingResults: false)

		save()
	}

	/// Saves the results of a run whose polling ended, and where it stands: finished, stopped by the user, or still
	/// in progress when polling failed, so it is polled again on the next launch. Its starter no longer follows it.
	func recordEnded(_ run: MeasurementRun, status: HistoryStatus) {
		stopFollowing(run.id)

		guard let record = record(id: run.id) else {
			return
		}

		record.apply(run, includingResults: true)
		record.status = status

		save()
	}

	// MARK: - Following

	/// Who follows a recorded run, `nil` when no one does.
	func follower(of id: UUID) -> RunFollower? {
		followers[id]
	}

	/// Follows a recorded run again for its starter, such as the session after signing in again; `false` when someone
	/// follows it already.
	func startFollowing(_ id: UUID) -> Bool {
		guard followers[id] == nil else {
			return false
		}

		followers[id] = .starter

		return true
	}

	/// Its starter no longer follows a recorded run, such as the session when a newer run replaces it.
	func stopFollowing(_ id: UUID) {
		if followers[id] == .starter {
			followers[id] = nil
		}
	}

	// MARK: - Resuming and finishing

	/// Polls every recorded run that has not finished, at launch.
	func resumeUnfinished() {
		let inProgress = HistoryStatus.inProgress.rawValue

		do {
			for record in try context.fetch(FetchDescriptor<MeasurementRecord>(predicate: #Predicate { $0.statusRawValue == inProgress })) {
				resume(record.id)
			}
		} catch {
			Self.logger.error("Could not find the unfinished runs: \(error.localizedDescription, privacy: .public)")
		}
	}

	/// Polls a recorded run's measurements until they finish and saves them; a measurement the API no longer has
	/// leaves the record incomplete. A connection failure leaves it in progress, for the next launch.
	func resume(_ id: UUID) {
		Task {
			do {
				try await pollToEnd(id, from: [.inProgress], failsWhenExpired: false)
			} catch {
				Self.logger.info("Could not resume run \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	/// Fetches the rest of a run that ended before all its results were in (`HistoryStatus.finishable`), which the API
	/// went on measuring, and saves it in its record. It only reads the run's measurements, so it uses no tests.
	///
	/// - Returns: The run with its results as saved; `nil` when the record is not finishable, someone follows it already,
	///   or it can't be read.
	/// - Throws: `GlobalpingAPIError.notFound` when the API no longer has the run's measurements, or why polling them
	///   failed; the record stays as it was.
	func finish(_ id: UUID) async throws -> MeasurementRun? {
		try await pollToEnd(id, from: HistoryStatus.finishable, failsWhenExpired: true)
	}

	/// Whether Finish is offered for a recorded run: it ended before all its results were in, and its starter no longer
	/// follows it. While this history polls it, finishing it already, Finish waits.
	func canFinish(_ record: MeasurementRecord) -> Bool {
		HistoryStatus.finishable.contains(record.status) && follower(of: record.id) != .starter
	}

	/// Polls the measurements of a recorded run in one of `statuses` until each finishes, and saves the run as finished,
	/// or as incomplete when a target's measurement was never created, such as a comparison the app quit or was stopped
	/// while creating, or the API no longer has it.
	///
	/// - Parameter failsWhenExpired: Whether a measurement the API no longer has throws `GlobalpingAPIError.notFound`
	///   rather than saving the run incomplete.
	/// - Returns: The run as saved; `nil` when the record is not in one of `statuses`, someone follows it already, it
	///   can't be read, or it changed status meanwhile.
	/// - Throws: Why polling failed, leaving the record as it was.
	@discardableResult
	private func pollToEnd(_ id: UUID, from statuses: Set<HistoryStatus>, failsWhenExpired: Bool) async throws -> MeasurementRun? {
		guard followers[id] == nil, let record = record(id: id), statuses.contains(record.status) else {
			return nil
		}

		let status = record.status
		let stored = record.storedRun

		followers[id] = .history
		defer { followers[id] = nil }

		// Off the main actor: it is often the previous run, decoded just as a new run's results open.
		guard var run = await Task.detached(priority: .utility, operation: { stored.run }).value else {
			return nil
		}

		let poller = MeasurementPoller(fetcher: client, sleep: sleep)

		for index in run.targets.indices {
			guard let measurementID = run.targets[index].id else {
				continue
			}

			do {
				for try await snapshot in poller.snapshots(of: measurementID) {
					run.targets[index].snapshot = snapshot
				}
			} catch GlobalpingAPIError.notFound where !failsWhenExpired {
				// The target keeps the results it had.
			}
		}

		guard let record = self.record(id: id), record.status == status else {
			return nil
		}

		record.apply(run, includingResults: true)
		record.status = run.isFinished ? .finished : .incomplete

		save()

		return run
	}

	// MARK: - Retention

	/// Applies the retention setting and trims old schedule runs to their figures (`ScheduleRetention`). Runs at launch
	/// and, while the app keeps running, once a day from the schedule runner.
	///
	/// - Parameter retention: The retention setting, for tests.
	/// - Returns: The pass, which callers may wait for.
	@discardableResult
	func maintain(now: Date, retention: HistoryRetention = .current) -> Task<Void, Never> {
		runMaintenance {
			await self.deleteRecords(beyond: retention, now: now)
			await self.trimScheduleRuns(now: now)
		}
	}

	/// Deletes unpinned records older than `retention` allows, such as right after the user chose a shorter one. Runs
	/// still in progress are kept.
	///
	/// - Returns: The pass, which callers may wait for.
	@discardableResult
	func prune(keeping retention: HistoryRetention, now: Date) -> Task<Void, Never> {
		runMaintenance {
			await self.deleteRecords(beyond: retention, now: now)
		}
	}

	/// Starts `pass` once the passes started before it have finished, so no two change the same records.
	private func runMaintenance(_ pass: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
		let previous = maintenance
		let task = Task {
			await previous?.value
			await pass()
		}

		maintenance = task

		return task
	}

	private func deleteRecords(beyond retention: HistoryRetention, now: Date) async {
		guard let days = retention.days, let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: now) else {
			return
		}

		let inProgress = HistoryStatus.inProgress.rawValue
		let descriptor = FetchDescriptor<MeasurementRecord>(predicate: #Predicate { record in
			!record.isPinned && record.createdAt < cutoff && record.statusRawValue != inProgress
		})

		// Deleted one by one rather than in a batch, so the history's queries and open records see it.
		await changeInChunks(descriptor, failure: "Could not prune the history") { record in
			context.delete(record)
		}
	}

	/// Deletes the full results of unpinned schedule runs older than `ScheduleRetention.fullResultsDays`, keeping their
	/// figures for the list and the schedule's chart.
	private func trimScheduleRuns(now: Date) async {
		guard let cutoff = Calendar.current.date(byAdding: .day, value: -ScheduleRetention.fullResultsDays, to: now) else {
			return
		}

		let inProgress = HistoryStatus.inProgress.rawValue
		let descriptor = FetchDescriptor<MeasurementRecord>(predicate: #Predicate { record in
			record.isScheduled && !record.isPinned && !record.isSummaryOnly && record.createdAt < cutoff && record.statusRawValue != inProgress
		})

		await changeInChunks(descriptor, failure: "Could not trim schedule runs") { record in
			if let results = record.results {
				context.delete(results)
			}

			record.results = nil
			record.isSummaryOnly = true
		}
	}

	/// Applies `change` to the records `descriptor` matches, a chunk at a time on the main context, saving and letting
	/// the app respond between chunks, so a large store does not hold up the interface. `change` must take a record out
	/// of `descriptor`'s matches, as the next chunk is fetched with the same descriptor. Each chunk is matched afresh,
	/// so a record pinned meanwhile is left alone.
	private func changeInChunks(_ descriptor: FetchDescriptor<MeasurementRecord>, failure: String, change: (MeasurementRecord) -> Void) async {
		var descriptor = descriptor
		descriptor.fetchLimit = 500

		do {
			while true {
				let records = try context.fetch(descriptor)

				for record in records {
					change(record)
				}

				try context.save()

				guard records.count == descriptor.fetchLimit else {
					return
				}

				await Task.yield()
			}
		} catch {
			Self.logger.error("\(failure, privacy: .public): \(error.localizedDescription, privacy: .public)")
		}
	}

	// MARK: - Editing

	/// Deletes records, undoably with `undoManager`: undo inserts copies of them again.
	func delete(_ records: [MeasurementRecord], undoManager: UndoManager?) {
		let copies = records.map(RecordCopy.init)

		for record in records {
			context.delete(record)
		}

		save()
		register(undoManager, count: records.count) { history in
			history.restore(copies, undoManager: undoManager)
		}
	}

	/// Deletes a schedule, and its runs unless `keepingRuns`, which then stay in the history as schedule runs without a
	/// schedule. Not undoable.
	func delete(_ schedule: Schedule, keepingRuns: Bool) {
		if !keepingRuns {
			let id = schedule.id

			do {
				for record in try context.fetch(FetchDescriptor<MeasurementRecord>(predicate: #Predicate { $0.schedule?.id == id })) {
					context.delete(record)
				}
			} catch {
				Self.logger.error("Could not delete the runs of a schedule: \(error.localizedDescription, privacy: .public)")
			}
		}

		context.delete(schedule)
		save()
	}

	private func restore(_ copies: [RecordCopy], undoManager: UndoManager?) {
		let records = copies.map { $0.insert(into: context) }

		save()
		register(undoManager, count: records.count) { history in
			history.delete(records, undoManager: undoManager)
		}
	}

	private func register(_ undoManager: UndoManager?, count: Int, action: @escaping @MainActor (MeasurementHistory) -> Void) {
		undoManager?.registerUndo(withTarget: self) { history in
			MainActor.assumeIsolated {
				action(history)
			}
		}
		undoManager?.setActionName(count == 1 ? "Delete Measurement" : "Delete Measurements")
	}

	// MARK: - Tags

	/// The tag with this name, whatever its case.
	func tag(named name: String) -> RecordTag? {
		fetch(FetchDescriptor<RecordTag>()).first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
	}

	/// Makes a tag. `name` is what the user typed; `nil` when nothing is left of it trimmed, or a tag has that name.
	@discardableResult
	func createTag(named name: String, color: TagColor) -> RecordTag? {
		let name = name.trimmingCharacters(in: .whitespaces)

		guard !name.isEmpty, tag(named: name) == nil else {
			return nil
		}

		let tag = RecordTag(name: name, color: color.rawValue, createdAt: .now)
		context.insert(tag)
		save()

		return tag
	}

	/// Renames a tag on every run and schedule that carries it; `false` when nothing is left of `name` trimmed, or another tag
	/// has it.
	@discardableResult
	func rename(_ tag: RecordTag, to name: String) -> Bool {
		let name = name.trimmingCharacters(in: .whitespaces)

		guard name != tag.name else {
			return true
		}

		guard !name.isEmpty, self.tag(named: name).map({ $0 === tag }) ?? true else {
			return false
		}

		for item in annotated(carrying: tag.name) {
			item.tags = item.tags.map { $0 == tag.name ? name : $0 }
			item.annotationsChanged()
		}

		tag.name = name
		save()

		return true
	}

	/// Deletes a tag, taking it off every run and schedule that carries it. Not undoable.
	func delete(_ tag: RecordTag) {
		for item in annotated(carrying: tag.name) {
			item.tags.removeAll { $0 == tag.name }
			item.annotationsChanged()
		}

		context.delete(tag)
		save()
	}

	/// Puts the tag on the run or schedule, or takes it off.
	func toggle(_ tag: RecordTag, on item: some Annotated) {
		if item.tags.contains(tag.name) {
			item.tags.removeAll { $0 == tag.name }
		} else {
			item.tags.append(tag.name)
		}

		item.annotationsChanged()
		save()
	}

	/// How many runs and schedules carry each tag, by name. Of the records it reads only the tags, as the history
	/// can hold a hundred thousand of them.
	func tagUsage() -> [String: Int] {
		var records = FetchDescriptor<MeasurementRecord>()
		records.propertiesToFetch = [\.tags]

		let tags = fetch(records).map(\.tags) + fetch(FetchDescriptor<Schedule>()).map(\.tags)

		return tags.joined().reduce(into: [:]) { usage, tag in
			usage[tag, default: 0] += 1
		}
	}

	/// The runs and schedules that carry the tag. The records are narrowed in the store by their search text, which
	/// holds their tags.
	private func annotated(carrying tag: String) -> [any Annotated] {
		let records = fetch(FetchDescriptor<MeasurementRecord>(predicate: #Predicate { $0.searchText.contains(tag) }))
		let items: [any Annotated] = records + fetch(FetchDescriptor<Schedule>())

		return items.filter { $0.tags.contains(tag) }
	}

	private func fetch<Model: PersistentModel>(_ descriptor: FetchDescriptor<Model>) -> [Model] {
		do {
			return try context.fetch(descriptor)
		} catch {
			Self.logger.error("Could not read the history: \(error.localizedDescription, privacy: .public)")

			return []
		}
	}

	/// Saves the changes to the records and schedules, so they survive quitting.
	func save() {
		do {
			try context.save()
		} catch {
			Self.logger.error("Could not save the history: \(error.localizedDescription, privacy: .public)")
		}
	}

	// MARK: - Helpers

	func record(id: UUID) -> MeasurementRecord? {
		var descriptor = FetchDescriptor<MeasurementRecord>(predicate: #Predicate { $0.id == id })
		descriptor.fetchLimit = 1

		do {
			return try context.fetch(descriptor).first
		} catch {
			Self.logger.error("Could not fetch run \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")

			return nil
		}
	}

	private static func encodedRequests(of run: MeasurementRun) -> Data {
		// Encoding plain request values cannot fail.
		(try? JSONEncoder().encode(run.targets.map(\.request))) ?? Data("[]".utf8)
	}
}

/// Who follows a recorded run: polls it and saves its results when it ends.
enum RunFollower {
	/// The session or the schedule runner that started it.
	case starter
	/// The history, resuming or finishing it.
	case history
}

/// How long unpinned history is kept.
enum HistoryRetention: Int, CaseIterable, Identifiable {
	case forever = 0
	case month = 30
	case quarter = 90
	case year = 365

	static let storageKey = "historyRetentionDays"

	/// The setting as stored.
	static var current: Self {
		Self(rawValue: UserDefaults.standard.integer(forKey: storageKey)) ?? .forever
	}

	var id: Self { self }

	/// `nil` keeps everything.
	var days: Int? {
		self == .forever ? nil : rawValue
	}

	var title: String {
		switch self {
			case .forever: "Forever"
			case .month: "30 Days"
			case .quarter: "90 Days"
			case .year: "One Year"
		}
	}
}

extension MeasurementRecord {
	var status: HistoryStatus {
		get { HistoryStatus(rawValue: statusRawValue) ?? .incomplete }
		set { statusRawValue = newValue.rawValue }
	}

	var type: MeasurementType? {
		MeasurementType(rawValue: typeRawValue)
	}

	var probeRenewal: ScheduleProbeRenewal? {
		get { probeRenewalRawValue.flatMap(ScheduleProbeRenewal.init(rawValue:)) }
		set { probeRenewalRawValue = newValue?.rawValue }
	}

	/// The run as it was sent, with each target's measurement but without results, which it does not load; `nil`
	/// if the record cannot be read.
	var sentRun: MeasurementRun? {
		StoredRun(record: self, includingResults: false).run
	}

	/// The requests that run the record again (`MeasurementRun.rerunRequests`). A run that itself reused probes names
	/// its locations only in its results, which are loaded for it.
	func rerunRequests(onSameProbes: Bool) -> [MeasurementRequest]? {
		sentRun?.rerunRequests(onSameProbes: onSameProbes) ?? (onSameProbes ? nil : run?.rerunRequests(onSameProbes: false))
	}

	/// Whether `rerunRequests(onSameProbes: false)` has what it needs, told without loading the results: the saved
	/// first measurement, which names the locations of a run that reused probes, or the requests, which name them
	/// otherwise. Saving results records the first measurement's probe count with it, and trimming a schedule run
	/// deletes them.
	var canRerunFromSameLocations: Bool {
		(!isSummaryOnly && probeCount != nil) || sentRun?.rerunRequests(onSameProbes: false) != nil
	}

	/// Whether `rerunRequests(onSameProbes: true)` has what it needs: the first target's measurement, whose probes it
	/// reuses. A comparison target's measurement is only created on those probes, so any ID is the first's.
	var canRerunOnSameProbes: Bool {
		!measurementIDs.isEmpty
	}

	/// The run as it was saved, with each target's last results; `nil` if the record cannot be read.
	var run: MeasurementRun? {
		storedRun.run
	}

	/// The saved run as plain data, to decode away from the main actor: decoding the results of hundreds of probes
	/// takes tens of milliseconds.
	var storedRun: StoredRun {
		StoredRun(record: self, includingResults: true)
	}

	/// Updates the list's figures from the run and, with `includingResults`, the saved results.
	fileprivate func apply(_ run: MeasurementRun, includingResults: Bool) {
		targets = run.targets.map(\.target)
		measurementIDs = run.targets.compactMap(\.id)

		let locations = run.locations.map(LocationMatching.label(for:))

		if !locations.isEmpty {
			locationText = ListFormatter.localizedString(byJoining: locations)
		} else if case .previousMeasurement = run.targets.first?.request.locations {
			// Run Again: the API names the locations once it answers.
			locationText = locationText.isEmpty ? "Same probes as an earlier run" : locationText
		} else {
			locationText = "World"
		}

		if includingResults {
			let statistics = ResultStatistics(results: run.results(forTarget: 0))

			probeCount = run.probesCount
			fastest = statistics.fastest
			median = statistics.median
			slowest = statistics.slowest
			packetLoss = statistics.averageLoss
			failureCount = run.targets.indices.reduce(0) { $0 + ResultStatistics(results: run.results(forTarget: $1)).problemCount }

			if let json = run.resultsJSON {
				if let results {
					results.json = json
				} else {
					let results = RecordResults(json: json)
					modelContext?.insert(results)
					self.results = results
				}
			}
		}

		updateSearchText()
	}

	/// Keeps the search text in step with the targets, location, notes and tags.
	func updateSearchText() {
		searchText = (targets + [locationText, notes] + tags).joined(separator: "\n")
	}
}

extension FetchDescriptor where T == MeasurementRecord {
	/// The latest `count` records of runs started by hand, newest first, as New Measurement and the menu bar panel
	/// list them. Schedule runs would crowd them out, including those kept after their schedule was deleted.
	static func latestRecords(_ count: Int) -> Self {
		var descriptor = Self(predicate: #Predicate { !$0.isScheduled }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
		descriptor.fetchLimit = count

		return descriptor
	}

	/// The newest record of any kind, to tell whether the history has any.
	static var latestRecord: Self {
		var descriptor = Self(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
		descriptor.fetchLimit = 1

		return descriptor
	}
}

/// A deleted record's contents, to insert it again on undo.
private struct RecordCopy {
	let id: UUID
	let groupID: UUID
	let createdAt: Date
	let typeRawValue: String
	let statusRawValue: String
	let requestsJSON: Data
	let measurementIDs: [String]
	let targets: [String]
	let locationText: String
	let probeCount: Int?
	let fastest: Double?
	let median: Double?
	let slowest: Double?
	let packetLoss: Double?
	let failureCount: Int
	let resultsJSON: Data?
	let isPinned: Bool
	let notes: String
	let tags: [String]
	let schedule: Schedule?
	let isScheduled: Bool
	let probeRenewalRawValue: String?
	let isSummaryOnly: Bool

	@MainActor
	init(_ record: MeasurementRecord) {
		id = record.id
		groupID = record.groupID
		createdAt = record.createdAt
		typeRawValue = record.typeRawValue
		statusRawValue = record.statusRawValue
		requestsJSON = record.requestsJSON
		measurementIDs = record.measurementIDs
		targets = record.targets
		locationText = record.locationText
		probeCount = record.probeCount
		fastest = record.fastest
		median = record.median
		slowest = record.slowest
		packetLoss = record.packetLoss
		failureCount = record.failureCount
		resultsJSON = record.results?.json
		isPinned = record.isPinned
		notes = record.notes
		tags = record.tags
		schedule = record.schedule
		isScheduled = record.isScheduled
		probeRenewalRawValue = record.probeRenewalRawValue
		isSummaryOnly = record.isSummaryOnly
	}

	@MainActor
	func insert(into context: ModelContext) -> MeasurementRecord {
		let record = MeasurementRecord(id: id, groupID: groupID, createdAt: createdAt, type: typeRawValue, requestsJSON: requestsJSON)
		context.insert(record)

		record.statusRawValue = statusRawValue
		record.measurementIDs = measurementIDs
		record.targets = targets
		record.locationText = locationText
		record.probeCount = probeCount
		record.fastest = fastest
		record.median = median
		record.slowest = slowest
		record.packetLoss = packetLoss
		record.failureCount = failureCount
		record.isPinned = isPinned
		record.notes = notes
		record.tags = tags
		record.schedule = schedule.flatMap { $0.modelContext == nil || $0.isDeleted ? nil : $0 }
		record.isScheduled = isScheduled
		record.probeRenewalRawValue = probeRenewalRawValue
		record.isSummaryOnly = isSummaryOnly
		record.updateSearchText()

		if let resultsJSON {
			let results = RecordResults(json: resultsJSON)
			context.insert(results)
			record.results = results
		}

		return record
	}
}

/// A record's run as it was saved, read from the record but not yet decoded.
struct StoredRun: Sendable {
	let id: UUID
	let startedAt: Date
	let requestsJSON: Data
	let measurementIDs: [String]
	/// Each target's last measurement, as a JSON array; `nil` for the run as it was sent.
	let resultsJSON: Data?

	init(record: MeasurementRecord, includingResults: Bool) {
		id = record.id
		startedAt = record.createdAt
		requestsJSON = record.requestsJSON
		measurementIDs = record.measurementIDs
		resultsJSON = includingResults ? record.results?.json : nil
	}

	/// The decoded run; `nil` if it cannot be read.
	var run: MeasurementRun? {
		guard let requests = try? JSONDecoder.globalping().decode([MeasurementRequest].self, from: requestsJSON), !requests.isEmpty else {
			return nil
		}

		var run = MeasurementRun(id: id, startedAt: startedAt, requests: requests)

		for (index, measurementID) in measurementIDs.enumerated() where index < run.targets.count {
			run.targets[index].id = measurementID
		}

		if let resultsJSON, let bodies = try? JSONValue.elements(ofArray: resultsJSON) {
			for (index, body) in bodies.enumerated() where index < run.targets.count {
				run.targets[index].snapshot = try? MeasurementSnapshot(rawJSON: body)
			}
		}

		return run
	}
}
