import Foundation
import GlobalpingKit

/// How a schedule stands, for its row, its page and the menu bar panel.
enum ScheduleHealth: Equatable {
	/// Its run is being created or followed.
	case running
	/// Enabled and not run yet.
	case starting
	/// The latest run met none of the alert rules.
	case normal
	/// The latest run met these alert rules.
	case alerting(Set<ScheduleAlertCondition>)
	/// The latest run could not be created or followed to its end.
	case failed(String)
	/// Paused by the user, or by the app for `reason`.
	case paused(reason: String?)
	/// Nothing runs until the account signs in again.
	case waitingForSignIn
	/// Nothing runs until the Mac is back online.
	case waitingForNetwork

	init(_ schedule: Schedule, isRunning: Bool, hold: ScheduleRunner.Hold?) {
		if !schedule.isEnabled {
			self = .paused(reason: schedule.pausedReason)
		} else if isRunning {
			self = .running
		} else if hold == .signIn {
			self = .waitingForSignIn
		} else if hold == .network {
			self = .waitingForNetwork
		} else if !schedule.alerting.isEmpty {
			self = .alerting(schedule.alerting)
		} else if let failure = schedule.lastFailure {
			self = .failed(failure)
		} else if schedule.lastRunAt == nil {
			self = .starting
		} else {
			self = .normal
		}
	}

	var title: String {
		switch self {
			case .running: "Running"
			case .starting: "Starting"
			case .normal: "Normal"
			case .alerting(let conditions): conditions.count == 1 ? conditions.first!.alertTitle : "\(conditions.count) alerts"
			case .failed: "Last run failed"
			case .paused: "Paused"
			case .waitingForSignIn: "Waiting for sign-in"
			case .waitingForNetwork: "Offline"
		}
	}

	var kind: StatusChip.Kind {
		switch self {
			case .running, .starting: .live
			case .normal: .done
			case .paused(nil), .waitingForNetwork: .paused
			case .alerting, .failed, .paused, .waitingForSignIn: .problem
		}
	}

	/// Whether the schedule needs the user's attention: alerting, failing or paused by the app.
	var needsAttention: Bool {
		kind == .problem
	}

	/// More on the state, for a tooltip.
	var detail: String? {
		switch self {
			case .running: "A run is in progress."
			case .starting: "The first run starts shortly."
			case .normal: "The latest run met none of the alert rules."
			case .alerting(let conditions): conditions.sorted().map(\.alertTitle).joined(separator: ", ")
			case .failed(let message): message
			case .paused(let reason): reason ?? "Paused. Resume it to run it again."
			case .waitingForSignIn: "Your account needs signing in again before schedules can run."
			case .waitingForNetwork: "Schedules run again once your Mac is back online."
		}
	}
}

extension Schedule {
	/// `in 4 min`, `Due now`; `nil` while paused.
	func nextRunText(now: Date) -> String? {
		guard isEnabled, let nextDueAt else {
			return nil
		}

		guard nextDueAt > now else {
			return "Due now"
		}

		return nextDueAt.relativeText(from: now)
	}

	/// `Ping · Europe · 3 probes · Every 15 min`.
	var summary: String {
		([template?.type.title].compactMap(\.self) + summaryDetails).joined(separator: " · ")
	}

	/// The summary after the measurement type: `Europe · 3 probes · Every 15 min`.
	var summaryDetails: [String] {
		guard let template else {
			return [interval.title]
		}

		let location = template.location.trimmingCharacters(in: .whitespaces)
		let probes = template.limit == 1 ? "1 probe" : "\(template.limit) probes"

		return [location.isEmpty ? "World" : location, probes, interval.title]
	}
}

/// The schedules at a glance, for the menu bar panel: how many there are, how many run, when the next run is due, and
/// those that alert, failed or were paused by the app.
struct SchedulesGlance: Equatable {
	/// A schedule that needs attention, as `Name: High latency`.
	struct Attention: Equatable {
		let id: UUID
		let text: String
	}

	var count = 0
	var enabledCount = 0
	var nextRun: Date?
	var needingAttention: [Attention] = []
	/// Whether the schedules wait for the Mac to be back online.
	var isOffline = false

	init(count: Int = 0, enabledCount: Int = 0, nextRun: Date? = nil, needingAttention: [Attention] = [], isOffline: Bool = false) {
		self.count = count
		self.enabledCount = enabledCount
		self.nextRun = nextRun
		self.needingAttention = needingAttention
		self.isOffline = isOffline
	}

	@MainActor
	init(_ schedules: [Schedule], runner: ScheduleRunner) {
		self.init(
			count: schedules.count,
			enabledCount: schedules.count(where: \.isEnabled),
			nextRun: schedules.filter(\.isEnabled).compactMap(\.nextDueAt).min(),
			needingAttention: schedules.compactMap { schedule in
				let health = ScheduleHealth(schedule, isRunning: runner.isRunning(schedule), hold: runner.hold)

				return health.needsAttention ? Attention(id: schedule.id, text: "\(schedule.displayName): \(health.title)") : nil
			},
			isOffline: runner.hold == .network
		)
	}

	/// `3 running · next in 4 min`, `All 2 paused`.
	func overview(now: Date) -> String {
		guard enabledCount > 0 else {
			return count == 1 ? "Paused" : "All \(count) paused"
		}

		let running = enabledCount == count ? "\(count) running" : "\(enabledCount) of \(count) running"

		guard !isOffline else {
			return "\(running) · waiting for the network"
		}

		let next = nextRun.map { $0 > now ? "next \($0.relativeText(from: now))" : "next due now" }

		return [running, next].compactMap(\.self).joined(separator: " · ")
	}

	/// The schedule that needs attention, or how many do.
	var attention: String? {
		switch needingAttention.count {
			case 0: nil
			case 1: needingAttention[0].text
			default: "\(needingAttention.count) need attention"
		}
	}

	/// The one schedule that needs attention, to open it directly.
	var attentionID: UUID? {
		needingAttention.count == 1 ? needingAttention[0].id : nil
	}
}

private extension Date {
	/// `in 4 min`, counted from `now` rather than the clock, as `formatted(.relative(…))` counts.
	func relativeText(from now: Date) -> String {
		let formatter = RelativeDateTimeFormatter()
		formatter.dateTimeStyle = .named
		formatter.unitsStyle = .abbreviated

		return formatter.localizedString(for: self, relativeTo: now)
	}
}
