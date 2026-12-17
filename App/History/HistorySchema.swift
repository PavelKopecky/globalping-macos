import Foundation
import SwiftData

typealias MeasurementRecord = HistorySchemaV5.MeasurementRecord
typealias RecordResults = HistorySchemaV5.RecordResults
typealias Schedule = HistorySchemaV5.Schedule
typealias RecordTag = HistorySchemaV5.RecordTag

/// The first version of the history store, with a stub `Schedule`. Versions are never changed once written: a later
/// version is a new `VersionedSchema` with a stage in `HistoryMigrationPlan`, so stores written with this one can be
/// migrated.
enum HistorySchemaV1: VersionedSchema {
	static let versionIdentifier = Schema.Version(1, 0, 0)

	static var models: [any PersistentModel.Type] {
		[MeasurementRecord.self, RecordResults.self, Schedule.self]
	}

	/// One run from the composer, or of a schedule: the requests as sent, the measurements' final JSON, and the
	/// figures the history list shows, so the list never decodes results. A comparison is one record with a request
	/// and a measurement per target. Runs started with Run Again share the `groupID` of the run they repeat.
	@Model
	final class MeasurementRecord {
		/// The run's ID (`MeasurementRun.id`).
		@Attribute(.unique) var id: UUID
		/// The ID of the first run of a Run Again chain; its own ID for a new run.
		var groupID: UUID
		var createdAt: Date
		/// `MeasurementType.rawValue`.
		var typeRawValue: String
		/// `HistoryStatus.rawValue`.
		var statusRawValue: String
		/// The `[MeasurementRequest]` of the run as sent, JSON-encoded, one per target.
		var requestsJSON: Data
		/// The measurement of each target, once the API accepted it, in target order.
		var measurementIDs: [String]

		// The list's figures, from the first target.
		var targets: [String]
		var locationText: String
		var probeCount: Int?
		var fastest: Double?
		var median: Double?
		var slowest: Double?
		/// Ping and MTR: the mean packet loss in percent.
		var packetLoss: Double?
		/// Probes that failed, timed out or got an error status, across targets.
		var failureCount: Int
		/// The targets, location, notes and tags in one string, for search.
		var searchText: String

		/// The measurements' results; `nil` until the first are saved. A model of their own, so fetching records for
		/// the list does not load them.
		@Relationship(deleteRule: .cascade, inverse: \RecordResults.record) var results: RecordResults?

		var isPinned: Bool
		var notes: String
		var tags: [String]

		/// The schedule that ran it; `nil` for a run from the composer.
		var schedule: Schedule?

		init(id: UUID, groupID: UUID, createdAt: Date, type: String, requestsJSON: Data) {
			self.id = id
			self.groupID = groupID
			self.createdAt = createdAt
			self.typeRawValue = type
			self.statusRawValue = HistoryStatus.inProgress.rawValue
			self.requestsJSON = requestsJSON
			self.measurementIDs = []
			self.targets = []
			self.locationText = ""
			self.failureCount = 0
			self.searchText = ""
			self.isPinned = false
			self.notes = ""
			self.tags = []
		}
	}

	/// The results of a record's measurements.
	@Model
	final class RecordResults {
		/// The measurements' response bodies as a JSON array, one per target, each exactly as the API sent it
		/// (`JSONValue.elements(ofArray:)` splits it). A target without results yet is `null`.
		@Attribute(.externalStorage) var json: Data
		var record: MeasurementRecord?

		init(json: Data) {
			self.json = json
		}
	}

	/// A measurement that runs repeatedly. Only its identity exists so far; its settings come with the schedules.
	@Model
	final class Schedule {
		@Attribute(.unique) var id: UUID
		var createdAt: Date
		@Relationship(deleteRule: .nullify, inverse: \MeasurementRecord.schedule) var runs: [MeasurementRecord]

		init(id: UUID = UUID(), createdAt: Date) {
			self.id = id
			self.createdAt = createdAt
			self.runs = []
		}
	}
}

/// The second version: schedules with their settings, and a schedule run's probe renewal and whether only its
/// figures are kept. Every attribute added since version 1 has a default, so version 1 stores migrate lightly.
enum HistorySchemaV2: VersionedSchema {
	static let versionIdentifier = Schema.Version(2, 0, 0)

	static var models: [any PersistentModel.Type] {
		[MeasurementRecord.self, RecordResults.self, Schedule.self]
	}

	/// One run from the composer, or of a schedule: the requests as sent, the measurements' final JSON, and the
	/// figures the history list shows, so the list never decodes results. A comparison is one record with a request
	/// and a measurement per target. Runs started with Run Again share the `groupID` of the run they repeat.
	@Model
	final class MeasurementRecord {
		/// The run's ID (`MeasurementRun.id`).
		@Attribute(.unique) var id: UUID
		/// The ID of the first run of a Run Again chain; its own ID for a new run.
		var groupID: UUID
		var createdAt: Date
		/// `MeasurementType.rawValue`.
		var typeRawValue: String
		/// `HistoryStatus.rawValue`.
		var statusRawValue: String
		/// The `[MeasurementRequest]` of the run as sent, JSON-encoded, one per target.
		var requestsJSON: Data
		/// The measurement of each target, once the API accepted it, in target order.
		var measurementIDs: [String]

		// The list's figures, from the first target.
		var targets: [String]
		var locationText: String
		var probeCount: Int?
		var fastest: Double?
		var median: Double?
		var slowest: Double?
		/// Ping and MTR: the mean packet loss in percent.
		var packetLoss: Double?
		/// Probes that failed, timed out or got an error status, across targets.
		var failureCount: Int
		/// The targets, location, notes and tags in one string, for search.
		var searchText: String

		/// The measurements' results; `nil` until the first are saved. A model of their own, so fetching records for
		/// the list does not load them.
		@Relationship(deleteRule: .cascade, inverse: \RecordResults.record) var results: RecordResults?

		var isPinned: Bool
		var notes: String
		var tags: [String]

		/// The schedule that ran it; `nil` for a run from the composer or the menu bar.
		var schedule: Schedule?
		/// A schedule run's `ScheduleProbeRenewal.rawValue`, when it measured from new probes instead of reusing earlier
		/// ones.
		var probeRenewalRawValue: String? = nil
		/// Whether the full results were deleted to save space, leaving the list's figures (`ScheduleRetention`).
		var isSummaryOnly: Bool = false

		init(id: UUID, groupID: UUID, createdAt: Date, type: String, requestsJSON: Data) {
			self.id = id
			self.groupID = groupID
			self.createdAt = createdAt
			self.typeRawValue = type
			self.statusRawValue = HistoryStatus.inProgress.rawValue
			self.requestsJSON = requestsJSON
			self.measurementIDs = []
			self.targets = []
			self.locationText = ""
			self.failureCount = 0
			self.searchText = ""
			self.isPinned = false
			self.notes = ""
			self.tags = []
		}
	}

	/// The results of a record's measurements.
	@Model
	final class RecordResults {
		/// The measurements' response bodies as a JSON array, one per target, each exactly as the API sent it
		/// (`JSONValue.elements(ofArray:)` splits it). A target without results yet is `null`.
		@Attribute(.externalStorage) var json: Data
		var record: MeasurementRecord?

		init(json: Data) {
			self.json = json
		}
	}

	/// A measurement the app runs every `intervalMinutes` while it is running and the Mac is awake
	/// (`ScheduleRunner`). Its runs are history records.
	@Model
	final class Schedule {
		@Attribute(.unique) var id: UUID
		var createdAt: Date
		var name: String = ""
		/// The `MeasurementDraft` the runs are made from, JSON-encoded.
		var templateJSON: Data = Data()
		var intervalMinutes: Int = 60
		/// Off while the user paused it, or the app did (`pausedReason`).
		var isEnabled: Bool = true
		/// Why the app paused the schedule, such as the hourly limit; `nil` when the user paused it or it runs.
		var pausedReason: String? = nil
		/// When the latest run started, by the schedule or by hand.
		var lastRunAt: Date? = nil
		/// When the next run is due; `nil` while paused.
		var nextDueAt: Date? = nil
		/// Whether runs reuse the probes of `anchorMeasurementID`.
		var reusesProbes: Bool = false
		/// The measurement whose probes the runs reuse; `nil` until a run selected them.
		var anchorMeasurementID: String? = nil
		/// The `ScheduleAlertRules`, JSON-encoded; empty for none.
		var alertRulesJSON: Data = Data()
		/// The `ScheduleAlertCondition`s the latest run met, by raw value; empty while fine.
		var alertingConditions: [String] = []
		/// The latest run's DNS answers (`ScheduleAlertRules.dnsAnswers(of:targetCount:)`), to tell when they change.
		var lastDnsAnswers: [String]? = nil
		/// The record of the latest run that the API accepted.
		var lastRunID: UUID? = nil
		/// Why the latest run could not be created or followed to its end; `nil` once one is.
		var lastFailure: String? = nil
		@Relationship(deleteRule: .nullify, inverse: \MeasurementRecord.schedule) var runs: [MeasurementRecord]

		init(id: UUID = UUID(), createdAt: Date) {
			self.id = id
			self.createdAt = createdAt
			self.runs = []
		}
	}
}

/// The third version: whether a record is a schedule's run is stored on the record, so runs kept after their schedule
/// was deleted stay out of the Recent lists, and the queries of the History screen and the Recent lists are indexed, so
/// they stay fast with a large history. Migrating from version 2 marks the runs of existing schedules
/// (`HistoryMigrationPlan`).
enum HistorySchemaV3: VersionedSchema {
	static let versionIdentifier = Schema.Version(3, 0, 0)

	static var models: [any PersistentModel.Type] {
		[MeasurementRecord.self, RecordResults.self, Schedule.self]
	}

	/// One run from the composer, or of a schedule: the requests as sent, the measurements' final JSON, and the
	/// figures the history list shows, so the list never decodes results. A comparison is one record with a request
	/// and a measurement per target. Runs started with Run Again share the `groupID` of the run they repeat.
	///
	/// Undoing a deletion inserts a copy (`RecordCopy` in `MeasurementHistory.swift`), so a new field must be copied
	/// there too, or undo drops it.
	@Model
	final class MeasurementRecord {
		#Index<MeasurementRecord>([\.createdAt], [\.isScheduled, \.createdAt], [\.groupID], [\.statusRawValue])

		/// The run's ID (`MeasurementRun.id`).
		@Attribute(.unique) var id: UUID
		/// The ID of the first run of a Run Again chain; its own ID for a new run.
		var groupID: UUID
		var createdAt: Date
		/// `MeasurementType.rawValue`.
		var typeRawValue: String
		/// `HistoryStatus.rawValue`.
		var statusRawValue: String
		/// The `[MeasurementRequest]` of the run as sent, JSON-encoded, one per target.
		var requestsJSON: Data
		/// The measurement of each target, once the API accepted it, in target order.
		var measurementIDs: [String]

		// The list's figures, from the first target.
		var targets: [String]
		var locationText: String
		var probeCount: Int?
		var fastest: Double?
		var median: Double?
		var slowest: Double?
		/// Ping and MTR: the mean packet loss in percent.
		var packetLoss: Double?
		/// Probes that failed, timed out or got an error status, across targets.
		var failureCount: Int
		/// The targets, location, notes and tags in one string, for search.
		var searchText: String

		/// The measurements' results; `nil` until the first are saved. A model of their own, so fetching records for
		/// the list does not load them.
		@Relationship(deleteRule: .cascade, inverse: \RecordResults.record) var results: RecordResults?

		var isPinned: Bool
		var notes: String
		var tags: [String]

		/// The schedule that ran it; `nil` for a run from the composer or the menu bar, and once its schedule was
		/// deleted with the runs kept.
		var schedule: Schedule?
		/// Whether a schedule ran it, including one deleted since. The Recent lists leave these out.
		var isScheduled: Bool = false
		/// A schedule run's `ScheduleProbeRenewal.rawValue`, when it measured from new probes instead of reusing earlier
		/// ones.
		var probeRenewalRawValue: String? = nil
		/// Whether the full results were deleted to save space, leaving the list's figures (`ScheduleRetention`).
		var isSummaryOnly: Bool = false

		init(id: UUID, groupID: UUID, createdAt: Date, type: String, requestsJSON: Data) {
			self.id = id
			self.groupID = groupID
			self.createdAt = createdAt
			self.typeRawValue = type
			self.statusRawValue = HistoryStatus.inProgress.rawValue
			self.requestsJSON = requestsJSON
			self.measurementIDs = []
			self.targets = []
			self.locationText = ""
			self.failureCount = 0
			self.searchText = ""
			self.isPinned = false
			self.notes = ""
			self.tags = []
		}
	}

	/// The results of a record's measurements.
	@Model
	final class RecordResults {
		/// The measurements' response bodies as a JSON array, one per target, each exactly as the API sent it
		/// (`JSONValue.elements(ofArray:)` splits it). A target without results yet is `null`.
		@Attribute(.externalStorage) var json: Data
		var record: MeasurementRecord?

		init(json: Data) {
			self.json = json
		}
	}

	/// A measurement the app runs every `intervalMinutes` while it is running and the Mac is awake
	/// (`ScheduleRunner`). Its runs are history records.
	@Model
	final class Schedule {
		@Attribute(.unique) var id: UUID
		var createdAt: Date
		var name: String = ""
		/// The `MeasurementDraft` the runs are made from, JSON-encoded.
		var templateJSON: Data = Data()
		var intervalMinutes: Int = 60
		/// Off while the user paused it, or the app did (`pausedReason`).
		var isEnabled: Bool = true
		/// Why the app paused the schedule, such as the hourly limit; `nil` when the user paused it or it runs.
		var pausedReason: String? = nil
		/// When the latest run started, by the schedule or by hand.
		var lastRunAt: Date? = nil
		/// When the next run is due; `nil` while paused.
		var nextDueAt: Date? = nil
		/// Whether runs reuse the probes of `anchorMeasurementID`.
		var reusesProbes: Bool = false
		/// The measurement whose probes the runs reuse; `nil` until a run selected them.
		var anchorMeasurementID: String? = nil
		/// The `ScheduleAlertRules`, JSON-encoded; empty for none.
		var alertRulesJSON: Data = Data()
		/// The `ScheduleAlertCondition`s the latest run met, by raw value; empty while fine.
		var alertingConditions: [String] = []
		/// The latest run's DNS answers (`ScheduleAlertRules.dnsAnswers(of:targetCount:)`), to tell when they change.
		var lastDnsAnswers: [String]? = nil
		/// The record of the latest run that the API accepted.
		var lastRunID: UUID? = nil
		/// Why the latest run could not be created or followed to its end; `nil` once one is.
		var lastFailure: String? = nil
		@Relationship(deleteRule: .nullify, inverse: \MeasurementRecord.schedule) var runs: [MeasurementRecord]

		init(id: UUID = UUID(), createdAt: Date) {
			self.id = id
			self.createdAt = createdAt
			self.runs = []
		}
	}
}

/// The fourth version: tags are kept with a colour (`RecordTag`), so they can be picked from those in use, renamed and
/// deleted. Migrating from version 3 makes one for every tag the records carry (`HistoryMigrationPlan`).
enum HistorySchemaV4: VersionedSchema {
	static let versionIdentifier = Schema.Version(4, 0, 0)

	static var models: [any PersistentModel.Type] {
		[MeasurementRecord.self, RecordResults.self, Schedule.self, RecordTag.self]
	}

	/// One run from the composer, or of a schedule: the requests as sent, the measurements' final JSON, and the
	/// figures the history list shows, so the list never decodes results. A comparison is one record with a request
	/// and a measurement per target. Runs started with Run Again share the `groupID` of the run they repeat.
	///
	/// Undoing a deletion inserts a copy (`RecordCopy` in `MeasurementHistory.swift`), so a new field must be copied
	/// there too, or undo drops it.
	@Model
	final class MeasurementRecord {
		#Index<MeasurementRecord>([\.createdAt], [\.isScheduled, \.createdAt], [\.groupID], [\.statusRawValue])

		/// The run's ID (`MeasurementRun.id`).
		@Attribute(.unique) var id: UUID
		/// The ID of the first run of a Run Again chain; its own ID for a new run.
		var groupID: UUID
		var createdAt: Date
		/// `MeasurementType.rawValue`.
		var typeRawValue: String
		/// `HistoryStatus.rawValue`.
		var statusRawValue: String
		/// The `[MeasurementRequest]` of the run as sent, JSON-encoded, one per target.
		var requestsJSON: Data
		/// The measurement of each target, once the API accepted it, in target order.
		var measurementIDs: [String]

		// The list's figures, from the first target.
		var targets: [String]
		var locationText: String
		var probeCount: Int?
		var fastest: Double?
		var median: Double?
		var slowest: Double?
		/// Ping and MTR: the mean packet loss in percent.
		var packetLoss: Double?
		/// Probes that failed, timed out or got an error status, across targets.
		var failureCount: Int
		/// The targets, location, notes and tags in one string, for search.
		var searchText: String

		/// The measurements' results; `nil` until the first are saved. A model of their own, so fetching records for
		/// the list does not load them.
		@Relationship(deleteRule: .cascade, inverse: \RecordResults.record) var results: RecordResults?

		var isPinned: Bool
		var notes: String
		/// The names of the record's tags (`RecordTag.name`), in the order they were added.
		var tags: [String]

		/// The schedule that ran it; `nil` for a run from the composer or the menu bar, and once its schedule was
		/// deleted with the runs kept.
		var schedule: Schedule?
		/// Whether a schedule ran it, including one deleted since. The Recent lists leave these out.
		var isScheduled: Bool = false
		/// A schedule run's `ScheduleProbeRenewal.rawValue`, when it measured from new probes instead of reusing earlier
		/// ones.
		var probeRenewalRawValue: String? = nil
		/// Whether the full results were deleted to save space, leaving the list's figures (`ScheduleRetention`).
		var isSummaryOnly: Bool = false

		init(id: UUID, groupID: UUID, createdAt: Date, type: String, requestsJSON: Data) {
			self.id = id
			self.groupID = groupID
			self.createdAt = createdAt
			self.typeRawValue = type
			self.statusRawValue = HistoryStatus.inProgress.rawValue
			self.requestsJSON = requestsJSON
			self.measurementIDs = []
			self.targets = []
			self.locationText = ""
			self.failureCount = 0
			self.searchText = ""
			self.isPinned = false
			self.notes = ""
			self.tags = []
		}
	}

	/// The results of a record's measurements.
	@Model
	final class RecordResults {
		/// The measurements' response bodies as a JSON array, one per target, each exactly as the API sent it
		/// (`JSONValue.elements(ofArray:)` splits it). A target without results yet is `null`.
		@Attribute(.externalStorage) var json: Data
		var record: MeasurementRecord?

		init(json: Data) {
			self.json = json
		}
	}

	/// A measurement the app runs every `intervalMinutes` while it is running and the Mac is awake
	/// (`ScheduleRunner`). Its runs are history records.
	@Model
	final class Schedule {
		@Attribute(.unique) var id: UUID
		var createdAt: Date
		var name: String = ""
		/// The `MeasurementDraft` the runs are made from, JSON-encoded.
		var templateJSON: Data = Data()
		var intervalMinutes: Int = 60
		/// Off while the user paused it, or the app did (`pausedReason`).
		var isEnabled: Bool = true
		/// Why the app paused the schedule, such as the hourly limit; `nil` when the user paused it or it runs.
		var pausedReason: String? = nil
		/// When the latest run started, by the schedule or by hand.
		var lastRunAt: Date? = nil
		/// When the next run is due; `nil` while paused.
		var nextDueAt: Date? = nil
		/// Whether runs reuse the probes of `anchorMeasurementID`.
		var reusesProbes: Bool = false
		/// The measurement whose probes the runs reuse; `nil` until a run selected them.
		var anchorMeasurementID: String? = nil
		/// The `ScheduleAlertRules`, JSON-encoded; empty for none.
		var alertRulesJSON: Data = Data()
		/// The `ScheduleAlertCondition`s the latest run met, by raw value; empty while fine.
		var alertingConditions: [String] = []
		/// The latest run's DNS answers (`ScheduleAlertRules.dnsAnswers(of:targetCount:)`), to tell when they change.
		var lastDnsAnswers: [String]? = nil
		/// The record of the latest run that the API accepted.
		var lastRunID: UUID? = nil
		/// Why the latest run could not be created or followed to its end; `nil` once one is.
		var lastFailure: String? = nil
		@Relationship(deleteRule: .nullify, inverse: \MeasurementRecord.schedule) var runs: [MeasurementRecord]

		init(id: UUID = UUID(), createdAt: Date) {
			self.id = id
			self.createdAt = createdAt
			self.runs = []
		}
	}

	/// A tag the user made for their runs, with the colour of its dot. Records carry tags by name
	/// (`MeasurementRecord.tags`), so renaming or deleting one goes through `MeasurementHistory`, which updates them.
	@Model
	final class RecordTag {
		@Attribute(.unique) var name: String
		/// `TagColor.rawValue`.
		var colorRawValue: String
		var createdAt: Date

		init(name: String, color: String, createdAt: Date) {
			self.name = name
			self.colorRawValue = color
			self.createdAt = createdAt
		}
	}
}

/// The fifth version: a schedule carries a note and tags of its own. Both have defaults, so version 4 stores migrate
/// lightly.
enum HistorySchemaV5: VersionedSchema {
	static let versionIdentifier = Schema.Version(5, 0, 0)

	static var models: [any PersistentModel.Type] {
		[MeasurementRecord.self, RecordResults.self, Schedule.self, RecordTag.self]
	}

	/// One run from the composer, or of a schedule: the requests as sent, the measurements' final JSON, and the
	/// figures the history list shows, so the list never decodes results. A comparison is one record with a request
	/// and a measurement per target. Runs started with Run Again share the `groupID` of the run they repeat.
	///
	/// Undoing a deletion inserts a copy (`RecordCopy` in `MeasurementHistory.swift`), so a new field must be copied
	/// there too, or undo drops it.
	@Model
	final class MeasurementRecord {
		#Index<MeasurementRecord>([\.createdAt], [\.isScheduled, \.createdAt], [\.groupID], [\.statusRawValue])

		/// The run's ID (`MeasurementRun.id`).
		@Attribute(.unique) var id: UUID
		/// The ID of the first run of a Run Again chain; its own ID for a new run.
		var groupID: UUID
		var createdAt: Date
		/// `MeasurementType.rawValue`.
		var typeRawValue: String
		/// `HistoryStatus.rawValue`.
		var statusRawValue: String
		/// The `[MeasurementRequest]` of the run as sent, JSON-encoded, one per target.
		var requestsJSON: Data
		/// The measurement of each target, once the API accepted it, in target order.
		var measurementIDs: [String]

		// The list's figures, from the first target.
		var targets: [String]
		var locationText: String
		var probeCount: Int?
		var fastest: Double?
		var median: Double?
		var slowest: Double?
		/// Ping and MTR: the mean packet loss in percent.
		var packetLoss: Double?
		/// Probes that failed, timed out or got an error status, across targets.
		var failureCount: Int
		/// The targets, location, notes and tags in one string, for search.
		var searchText: String

		/// The measurements' results; `nil` until the first are saved. A model of their own, so fetching records for
		/// the list does not load them.
		@Relationship(deleteRule: .cascade, inverse: \RecordResults.record) var results: RecordResults?

		var isPinned: Bool
		var notes: String
		/// The names of the record's tags (`RecordTag.name`), in the order they were added.
		var tags: [String]

		/// The schedule that ran it; `nil` for a run from the composer or the menu bar, and once its schedule was
		/// deleted with the runs kept.
		var schedule: Schedule?
		/// Whether a schedule ran it, including one deleted since. The Recent lists leave these out.
		var isScheduled: Bool = false
		/// A schedule run's `ScheduleProbeRenewal.rawValue`, when it measured from new probes instead of reusing earlier
		/// ones.
		var probeRenewalRawValue: String? = nil
		/// Whether the full results were deleted to save space, leaving the list's figures (`ScheduleRetention`).
		var isSummaryOnly: Bool = false

		init(id: UUID, groupID: UUID, createdAt: Date, type: String, requestsJSON: Data) {
			self.id = id
			self.groupID = groupID
			self.createdAt = createdAt
			self.typeRawValue = type
			self.statusRawValue = HistoryStatus.inProgress.rawValue
			self.requestsJSON = requestsJSON
			self.measurementIDs = []
			self.targets = []
			self.locationText = ""
			self.failureCount = 0
			self.searchText = ""
			self.isPinned = false
			self.notes = ""
			self.tags = []
		}
	}

	/// The results of a record's measurements.
	@Model
	final class RecordResults {
		/// The measurements' response bodies as a JSON array, one per target, each exactly as the API sent it
		/// (`JSONValue.elements(ofArray:)` splits it). A target without results yet is `null`.
		@Attribute(.externalStorage) var json: Data
		var record: MeasurementRecord?

		init(json: Data) {
			self.json = json
		}
	}

	/// A measurement the app runs every `intervalMinutes` while it is running and the Mac is awake
	/// (`ScheduleRunner`). Its runs are history records.
	@Model
	final class Schedule {
		@Attribute(.unique) var id: UUID
		var createdAt: Date
		var name: String = ""
		/// The `MeasurementDraft` the runs are made from, JSON-encoded.
		var templateJSON: Data = Data()
		var intervalMinutes: Int = 60
		/// Off while the user paused it, or the app did (`pausedReason`).
		var isEnabled: Bool = true
		/// Why the app paused the schedule, such as the hourly limit; `nil` when the user paused it or it runs.
		var pausedReason: String? = nil
		/// When the latest run started, by the schedule or by hand.
		var lastRunAt: Date? = nil
		/// When the next run is due; `nil` while paused.
		var nextDueAt: Date? = nil
		/// Whether runs reuse the probes of `anchorMeasurementID`.
		var reusesProbes: Bool = false
		/// The measurement whose probes the runs reuse; `nil` until a run selected them.
		var anchorMeasurementID: String? = nil
		/// The `ScheduleAlertRules`, JSON-encoded; empty for none.
		var alertRulesJSON: Data = Data()
		/// The `ScheduleAlertCondition`s the latest run met, by raw value; empty while fine.
		var alertingConditions: [String] = []
		/// The latest run's DNS answers (`ScheduleAlertRules.dnsAnswers(of:targetCount:)`), to tell when they change.
		var lastDnsAnswers: [String]? = nil
		/// The record of the latest run that the API accepted.
		var lastRunID: UUID? = nil
		/// Why the latest run could not be created or followed to its end; `nil` once one is.
		var lastFailure: String? = nil
		/// The user's note on the schedule.
		var notes: String = ""
		/// The names of the user's tags on the schedule (`RecordTag`). Its runs don't take them over.
		var tags: [String] = []
		@Relationship(deleteRule: .nullify, inverse: \MeasurementRecord.schedule) var runs: [MeasurementRecord]

		init(id: UUID = UUID(), createdAt: Date) {
			self.id = id
			self.createdAt = createdAt
			self.runs = []
		}
	}

	/// A tag the user made for their runs, with the colour of its dot. Records carry tags by name
	/// (`MeasurementRecord.tags`), so renaming or deleting one goes through `MeasurementHistory`, which updates them.
	@Model
	final class RecordTag {
		@Attribute(.unique) var name: String
		/// `TagColor.rawValue`.
		var colorRawValue: String
		var createdAt: Date

		init(name: String, color: String, createdAt: Date) {
			self.name = name
			self.colorRawValue = color
			self.createdAt = createdAt
		}
	}
}

enum HistoryMigrationPlan: SchemaMigrationPlan {
	static var schemas: [any VersionedSchema.Type] {
		[HistorySchemaV1.self, HistorySchemaV2.self, HistorySchemaV3.self, HistorySchemaV4.self, HistorySchemaV5.self]
	}

	static var stages: [MigrationStage] {
		[
			.lightweight(fromVersion: HistorySchemaV1.self, toVersion: HistorySchemaV2.self),
			// Adds `isScheduled`, false at first, and the indexes, then marks the runs that have a schedule. Runs kept
			// from a schedule deleted before this version cannot be told apart from runs by hand and stay unmarked.
			.custom(fromVersion: HistorySchemaV2.self, toVersion: HistorySchemaV3.self, willMigrate: nil) { context in
				let runs = try context.fetch(FetchDescriptor<HistorySchemaV3.MeasurementRecord>(predicate: #Predicate { $0.schedule != nil }))

				for run in runs {
					run.isScheduled = true
				}

				try context.save()
			},
			// Adds the tags, then makes one for every name the records carry, in the colours' order.
			.custom(fromVersion: HistorySchemaV3.self, toVersion: HistorySchemaV4.self, willMigrate: nil) { context in
				let records = try context.fetch(FetchDescriptor<HistorySchemaV4.MeasurementRecord>())
				let names = Set(records.flatMap(\.tags)).sorted()

				for (index, name) in names.enumerated() {
					let color = TagColor.allCases[index % TagColor.allCases.count]
					context.insert(HistorySchemaV4.RecordTag(name: name, color: color.rawValue, createdAt: .now))
				}

				try context.save()
			},
			.lightweight(fromVersion: HistorySchemaV4.self, toVersion: HistorySchemaV5.self),
		]
	}
}

/// Where a record's run stands.
enum HistoryStatus: String, CaseIterable {
	/// Results are still coming in, or the app quit before they all did; it is polled again.
	case inProgress = "in-progress"
	/// Every target's measurement finished.
	case finished
	/// The user stopped waiting; the results are those received until then.
	case stopped
	/// Some results never came in: the API no longer had a measurement when the app came back to it, or a compared
	/// target's measurement was never created.
	case incomplete

	/// Where a run ended before all its results were in, while the API may still have the rest, which Finish fetches:
	/// stopped by the user, or left in progress when polling failed.
	static let finishable: Set<Self> = [.stopped, .inProgress]
}
