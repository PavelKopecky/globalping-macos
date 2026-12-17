import AppKit
import GlobalpingKit
import OSLog
import UserNotifications

/// The schedules' notifications: an alert starting or clearing, the app pausing a schedule, and schedules waiting for
/// a sign-in. Permission is asked when a schedule is saved, not at launch. Clicking a notification opens the run it
/// is about, or the schedule.
@MainActor
@Observable
final class ScheduleNotifier: NSObject, UNUserNotificationCenterDelegate {
	/// What a clicked notification opens.
	enum Target: Equatable {
		case run(UUID)
		case schedule(UUID)
		case account
	}

	/// Whether the user turned notifications off for the app, known once asked.
	private(set) var isDenied = false

	@ObservationIgnored var onOpen: ((Target) -> Void)?

	/// A notification as the notifier posts it: one with the same `id` replaces it.
	struct Note: Equatable {
		let id: String
		let title: String
		let body: String
		let target: Target
	}

	/// Where notifications go instead of the notification center, such as a test's list; `nil` posts them.
	private let deliver: ((Note) -> Void)?

	private nonisolated static let logger = Logger(subsystem: "io.globalping.mac", category: "Notifications")

	private var center: UNUserNotificationCenter {
		UNUserNotificationCenter.current()
	}

	init(deliver: ((Note) -> Void)? = nil) {
		self.deliver = deliver
	}

	func start() {
		center.delegate = self

		Task {
			await refreshStatus()
		}
	}

	/// Asks for permission unless the user already answered.
	func requestAuthorization() async {
		do {
			_ = try await center.requestAuthorization(options: [.alert, .sound])
		} catch {
			Self.logger.info("Notification permission failed: \(error.localizedDescription, privacy: .public)")
		}

		await refreshStatus()
	}

	func refreshStatus() async {
		isDenied = await center.notificationSettings().authorizationStatus == .denied
	}

	// MARK: - Posting

	/// A schedule started or stopped alerting, after the run `recordID`.
	func notify(_ transition: ScheduleAlertTransition, schedule: Schedule, recordID: UUID?) {
		let title: String
		let body: String

		switch transition {
			case .started(let conditions):
				title = "\(schedule.displayName): \(conditions.sorted().map(\.alertTitle).joined(separator: ", "))"
				body = schedule.alertRules.describe(conditions, type: schedule.type)
			case .cleared:
				title = "\(schedule.displayName) is back to normal"
				body = "The latest run met none of the schedule’s alert rules."
		}

		post(id: "schedule-\(schedule.id)-alert", title: title, body: body, target: recordID.map(Target.run) ?? .schedule(schedule.id))
	}

	/// The app paused a schedule, for `schedule.pausedReason`.
	func notifyPaused(_ schedule: Schedule) {
		post(id: "schedule-\(schedule.id)-paused", title: "\(schedule.displayName) is paused", body: schedule.pausedReason ?? "", target: .schedule(schedule.id))
	}

	/// The account's credential stopped working, so no schedule runs until the user signs in again.
	func notifySignInRequired(_ problem: String) {
		post(id: "schedules-sign-in", title: "Schedules are waiting for you to sign in", body: problem + " Sign in again on the Account screen.", target: .account)
	}

	private func post(id: String, title: String, body: String, target: Target) {
		if let deliver {
			deliver(Note(id: id, title: title, body: body, target: target))
			return
		}

		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default

		switch target {
			case .run(let recordID): content.userInfo = ["recordID": recordID.uuidString]
			case .schedule(let scheduleID): content.userInfo = ["scheduleID": scheduleID.uuidString]
			case .account: content.userInfo = [:]
		}

		center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
			if let error {
				Self.logger.info("Could not post a notification: \(error.localizedDescription, privacy: .public)")
			}
		}
	}

	// MARK: - UNUserNotificationCenterDelegate

	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
		let info = response.notification.request.content.userInfo
		let record = (info["recordID"] as? String).flatMap(UUID.init(uuidString:))
		let schedule = (info["scheduleID"] as? String).flatMap(UUID.init(uuidString:))

		await MainActor.run {
			if let record {
				onOpen?(.run(record))
			} else if let schedule {
				onOpen?(.schedule(schedule))
			} else {
				onOpen?(.account)
			}
		}
	}

	/// Shown while the app is in front too, since the window may show something else.
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
		[.banner, .list, .sound]
	}
}

extension ScheduleAlertCondition {
	/// A few words for a notification title: `High packet loss`.
	var alertTitle: String {
		switch self {
			case .loss: "High packet loss"
			case .latency: "High latency"
			case .httpStatus: "HTTP errors"
			case .dnsAnswers: "DNS answers changed"
			case .runFailed: "Run failed"
		}
	}
}

extension ScheduleAlertRules {
	/// What each of `conditions` means for these rules, in a sentence each.
	func describe(_ conditions: Set<ScheduleAlertCondition>, type: MeasurementType?) -> String {
		conditions.sorted().map { condition in
			switch condition {
				case .loss: "Packet loss went above \((lossAbove ?? 0).formatted()) %."
				case .latency:
					latencyScope == .median
						? "The median \(type?.latencyName ?? "latency") went above \((latencyAbove ?? 0).formatted()) ms."
						: "A probe’s \(type?.latencyName ?? "latency") went above \((latencyAbove ?? 0).formatted()) ms."
				case .httpStatus: "A probe got an HTTP status other than 2xx."
				case .dnsAnswers: "The DNS answers differ from the previous run’s."
				case .runFailed: "The run failed, or a probe failed or was offline."
			}
		}
		.joined(separator: " ")
	}
}
