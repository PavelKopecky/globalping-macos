import Foundation
import GlobalpingKit
import SwiftData

extension Schedule {
	/// The draft every run is made from; `nil` if it cannot be read.
	var template: MeasurementDraft? {
		get { try? JSONDecoder().decode(MeasurementDraft.self, from: templateJSON) }
		set { templateJSON = newValue.flatMap { try? JSONEncoder().encode($0) } ?? Data() }
	}

	var interval: ScheduleInterval {
		get { ScheduleInterval(minutes: intervalMinutes) }
		set { intervalMinutes = newValue.minutes }
	}

	var alertRules: ScheduleAlertRules {
		get { (try? JSONDecoder().decode(ScheduleAlertRules.self, from: alertRulesJSON)) ?? ScheduleAlertRules() }
		set { alertRulesJSON = (try? JSONEncoder().encode(newValue)) ?? Data() }
	}

	/// The conditions the latest run met.
	var alerting: Set<ScheduleAlertCondition> {
		get { Set(alertingConditions.compactMap(ScheduleAlertCondition.init(rawValue:))) }
		set { alertingConditions = newValue.sorted().map(\.rawValue) }
	}

	var type: MeasurementType? {
		template?.type
	}

	/// The name, or the target when it has none.
	var displayName: String {
		let name = name.trimmingCharacters(in: .whitespaces)

		return name.isEmpty ? template?.targets.joined(separator: " vs ") ?? "Schedule" : name
	}

	/// The schedule as `ScheduleTiming` sees it: not due while paused.
	var slot: ScheduleTiming.Slot {
		ScheduleTiming.Slot(id: id, nextDueAt: isEnabled ? nextDueAt : nil, interval: interval)
	}

	/// The most tests a run uses, and so an hour and a day.
	var cost: ScheduleCost? {
		template.map { ScheduleCost(draft: $0, interval: interval) }
	}

	/// Pauses the schedule: by the user when `reason` is `nil`, otherwise by the app, which says why.
	func pause(reason: String? = nil) {
		isEnabled = false
		pausedReason = reason
		nextDueAt = nil
	}

	/// Runs the schedule again from `now`: right away if a run is due, otherwise one interval after the last.
	func resume(now: Date) {
		isEnabled = true
		pausedReason = nil
		nextDueAt = ScheduleTiming.dueWhenStarted(lastRunAt: lastRunAt, interval: interval, now: now)
	}

	/// Applies the editor's settings to a new or existing schedule at `now`. The probes of `anchor` are kept only while
	/// the schedule reuses probes, and so is the DNS answers rule, since probes selected anew get other answers.
	func applyEdit(
		name newName: String,
		template newTemplate: MeasurementDraft,
		interval newInterval: ScheduleInterval,
		reusesProbes newReusesProbes: Bool,
		anchorMeasurementID anchor: String?,
		alertRules newRules: ScheduleAlertRules,
		now: Date
	) {
		let previousTemplate = template
		let previousInterval = interval
		let previousAnchor = anchorMeasurementID
		var rules = newRules
		rules.dnsAnswersChanged = rules.dnsAnswersChanged && newReusesProbes

		name = newName
		template = newTemplate
		interval = newInterval
		reusesProbes = newReusesProbes
		anchorMeasurementID = newReusesProbes ? anchor : nil
		alertRules = rules

		// The previous runs' alerts and DNS answers say nothing about a different measurement, or other probes.
		if previousTemplate != newTemplate || previousAnchor != anchorMeasurementID {
			alerting = []
			lastDnsAnswers = nil
		} else {
			alerting = alerting.intersection(rules.conditions(applyingTo: newTemplate.type))
		}

		if pausedReason != nil {
			// A schedule the app paused, such as for settings that stopped working, runs again once edited.
			resume(now: now)
		} else if isEnabled, nextDueAt == nil || previousInterval != newInterval {
			// A new schedule has no due time yet, and an earlier one says nothing about another interval.
			nextDueAt = ScheduleTiming.dueWhenStarted(lastRunAt: lastRunAt, interval: newInterval, now: now)
		}
	}
}

/// `Every 15 min`, `Every hour`, `Every 6 hours`, `Every 90 min`.
extension ScheduleInterval {
	var title: String {
		if minutes % 60 == 0 {
			let hours = minutes / 60

			return hours == 1 ? "Every hour" : "Every \(hours) hours"
		}

		return "Every \(minutes) min"
	}
}

/// Why a schedule that reuses probes measured, or will measure, from newly selected ones.
enum ScheduleProbeRenewal: String {
	/// The measurement whose probes the schedule reused had expired, so this run selected new probes.
	case anchorExpired
	/// Probes of this run were offline, so the next run selects new ones.
	case probesOffline

	var message: String {
		switch self {
			case .anchorExpired: "The earlier probes had expired, so this run selected new ones from the schedule’s locations."
			case .probesOffline: "Some reused probes were offline, so the next run selects new ones from the schedule’s locations."
		}
	}
}

/// How long schedule runs keep their full results. A five-minute ping from a few probes stores a few megabytes of
/// JSON a day, so after a week a schedule run keeps only the figures the history list and the schedule's chart use.
/// Pinned runs keep everything; the history's retention setting deletes runs as it does any other.
enum ScheduleRetention {
	static let fullResultsDays = 7
}

extension FetchDescriptor where T == MeasurementRecord {
	/// The runs of a schedule since `start`, oldest first, for its chart; only those of `type` when given, and the
	/// latest `limit` of them when given.
	static func runs(
		of scheduleID: UUID,
		type: MeasurementType? = nil,
		since start: Date? = nil,
		newestFirst: Bool = false,
		limit: Int? = nil
	) -> Self {
		let start = start ?? .distantPast
		let anyType = type == nil
		let typeValue = type?.rawValue ?? ""
		var descriptor = Self(
			predicate: #Predicate {
				$0.schedule?.id == scheduleID && $0.createdAt >= start && (anyType || $0.typeRawValue == typeValue)
			},
			sortBy: [SortDescriptor(\.createdAt, order: newestFirst ? .reverse : .forward)]
		)
		descriptor.fetchLimit = limit

		return descriptor
	}
}

extension FetchDescriptor where T == Schedule {
	/// Every schedule, oldest first.
	static var allSchedules: Self {
		Self(sortBy: [SortDescriptor(\.createdAt)])
	}
}

extension String {
	/// The string with its first letter capitalised, for a phrase that starts a sentence or a label: `Query time`.
	var capitalizedFirst: String {
		prefix(1).uppercased() + dropFirst()
	}
}
