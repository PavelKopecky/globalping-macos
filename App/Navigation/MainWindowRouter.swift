import GlobalpingKit
import SwiftUI

/// A screen to show in the main window, asked for from outside it, such as from the menu bar panel or a notification.
enum MainWindowRoute: Hashable {
	/// The history, with a recorded run opened, or the list for `nil`.
	case history(record: UUID?)
	case account
	/// A schedule's page, or the list for `nil`.
	case schedule(UUID?)
	/// The schedule editor, over whatever the window shows.
	case editSchedule(ScheduleEditorRequest)
}

/// What the schedule editor opens with: a new schedule from a draft, such as a result's, or an existing schedule.
struct ScheduleEditorRequest: Hashable, Identifiable {
	let id = UUID()
	var draft: MeasurementDraft
	/// The measurement whose probes a new schedule can keep running on, such as the result it was made from.
	var anchorMeasurementID: String?
	/// The schedule being edited; `nil` for a new one.
	var scheduleID: UUID?

	/// A new schedule that repeats `run`, on its probes if the user keeps that option.
	static func repeating(_ run: MeasurementRun) -> Self {
		Self(draft: MeasurementDraft(repeating: run), anchorMeasurementID: run.probeSourceID)
	}
}

/// Hands routes to the main window, which may not be open yet: it takes the pending route when it opens, or at once
/// while it is open. It also keeps what the window's screens have open, which screens and routes both change.
@MainActor
@Observable
final class MainWindowRouter {
	var pending: MainWindowRoute?
	/// The recorded run open on the History screen.
	var openedRecordID: UUID?
	/// The schedule open on the Schedules screen.
	var openedScheduleID: UUID?
	/// Whether the window plays the opening animation when it next appears: only the first time it appears after the
	/// user launched the app. A launch at login, which starts in the menu bar alone, gives it up.
	var playsOpening = true

	/// SwiftUI's action that opens the main window, from the app's commands, which exist as long as the app does.
	@ObservationIgnored private var openWindow: OpenWindowAction?

	func register(_ openWindow: OpenWindowAction) {
		self.openWindow = openWindow
	}

	/// Brings up the main window, on `route` if given, as a regular app in front.
	func show(_ route: MainWindowRoute?) {
		if let route {
			pending = route
		}

		DockIconPolicy.activateForWindow()
		openWindow?(id: SceneID.main)
	}
}
