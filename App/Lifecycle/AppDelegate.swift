import AppKit
import KeyboardShortcuts
import SwiftUI

/// The app's state and its AppKit side: the account, the API service, the history, the measurement session and the
/// schedule runner, shared by the main window and the menu bar panel; the menu bar item, which keeps the app running
/// with every window closed; the Dock icon, shown only while a window is open; and the global shortcut that opens the
/// panel.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	let account: Account
	let service: GlobalpingService
	let history: MeasurementHistory
	let session: MeasurementSession
	let scheduleRunner: ScheduleRunner
	let router = MainWindowRouter()
	/// Starts checking for updates at launch when the build is set up for it.
	let updater = Updater()
	/// Set up once the app has finished launching.
	private(set) var menuBar: MenuBarStatusItem?

	private let dockIcon = DockIconPolicy()
	private let fullScreenToolbar = FullScreenToolbarClearing()

	override init() {
		account = Account.live()
		service = GlobalpingService(account: account)
		history = MeasurementHistory(container: MeasurementHistory.makeContainer(), client: service.client)
		session = MeasurementSession(service: service, history: history, quickDraft: QuickMeasureDefaults.draft())
		scheduleRunner = ScheduleRunner(history: history, service: service, notifier: ScheduleNotifier())

		history.maintain(now: .now)
		history.resumeUnfinished()

		super.init()
	}

	/// Before SwiftUI puts the window up, so it never shows in the other appearance first.
	func applicationWillFinishLaunching(_ notification: Notification) {
		AppAppearance.current.apply()
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		// Opened at login, the app starts in the menu bar alone. SwiftUI has put the window up by now, so it closes.
		if Self.wasLaunchedAtLogin {
			router.playsOpening = false

			for window in NSApp.windows where window.canBecomeMain {
				window.close()
			}
		}

		dockIcon.start()
		fullScreenToolbar.start()

		let menuBar = MenuBarStatusItem(session: session) { [account, service, history, session, router, scheduleRunner] panel in
			MenuBarPanel()
				.environment(account)
				.environment(service)
				.environment(history)
				.environment(session)
				.environment(router)
				.environment(scheduleRunner)
				.environment(panel)
				.gpProvidesTagColors()
				.modelContainer(history.container)
		}
		self.menuBar = menuBar

		KeyboardShortcuts.onKeyDown(for: .openQuickMeasure) {
			menuBar.open()
		}

		scheduleRunner.notifier.onOpen = { [router] target in
			switch target {
				case .run(let record): router.show(.history(record: record))
				case .schedule(let schedule): router.show(.schedule(schedule))
				case .account: router.show(.account)
			}
		}
		service.monitorNetwork()
		scheduleRunner.notifier.start()
		scheduleRunner.start()
	}

	/// Whether macOS opened the app as a login item; the launch's Apple event says so until launching has finished.
	private static var wasLaunchedAtLogin: Bool {
		let event = NSAppleEventManager.shared().currentAppleEvent

		return event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
	}

	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
		false
	}

	/// Opening the app again, such as from the Finder, while it has no window brings it forward as a regular app first,
	/// so the window SwiftUI then opens comes up in front with the app's menu bar.
	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
		if !hasVisibleWindows {
			DockIconPolicy.activateForWindow()
		}

		return true
	}
}

extension KeyboardShortcuts.Name {
	/// Opens the menu bar panel with its target field focused. Unset until the user records one in Settings.
	static let openQuickMeasure = Self("openQuickMeasure")
}
