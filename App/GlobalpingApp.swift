import SwiftData
import SwiftUI

/// Starts the app, or, when it hosts the unit tests, an app without state: the tests make their own history, account
/// and runner, and the app's own would open the history on this Mac, read the keychain, resume unfinished runs and
/// start the schedules.
@main
enum AppLauncher {
	static func main() {
		if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
			TestHostApp.main()
		} else {
			GlobalpingApp.main()
		}
	}
}

/// The app the unit tests run in: no windows, no menu bar item and no app delegate.
private struct TestHostApp: App {
	var body: some Scene {
		Settings {
			EmptyView()
		}
	}
}

struct GlobalpingApp: App {
	/// Owns the app's state and the menu bar item, which live as long as the app, with or without windows.
	@NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

	var body: some Scene {
		Window("Globalping", id: SceneID.main) {
			MainWindow()
				.environment(appDelegate.account)
				.environment(appDelegate.service)
				.environment(appDelegate.history)
				.environment(appDelegate.session)
				.environment(appDelegate.router)
				.environment(appDelegate.scheduleRunner)
				.gpProvidesTagColors()
				.modelContainer(appDelegate.history.container)
		}
		.defaultSize(width: 1100, height: 720)
		.windowStyle(.hiddenTitleBar)
		.commands {
			AppInfoCommands(updater: appDelegate.updater)
			OpenWindowBridge(router: appDelegate.router)
			#if DEBUG
			DebugCommands(scheduleRunner: appDelegate.scheduleRunner)
			#endif
		}

		Settings {
			SettingsView()
				.environment(appDelegate.history)
		}

		Window("About Globalping", id: SceneID.about) {
			AboutView()
		}
		.windowStyle(.hiddenTitleBar)
		.windowResizability(.contentSize)
		.defaultPosition(.center)
		.restorationBehavior(.disabled)
		// Opened from the app menu only, like the standard About panel, not listed in the Window menu.
		.commandsRemoved()
	}
}

enum SceneID {
	static let main = "main"
	static let about = "about"
}

/// The app menu's first group: About opens the About window instead of the standard panel, and Check for Updates
/// follows it in builds that can update themselves (`Updater`).
private struct AppInfoCommands: Commands {
	let updater: Updater

	@Environment(\.openWindow) private var openWindow

	var body: some Commands {
		CommandGroup(replacing: .appInfo) {
			Button("About Globalping") {
				openWindow(id: SceneID.about)
			}

			if updater.isAvailable {
				CheckForUpdatesButton(updater: updater)
			}
		}
	}
}

/// A view rather than a plain button, so the menu item follows `canCheckForUpdates`.
private struct CheckForUpdatesButton: View {
	let updater: Updater

	var body: some View {
		Button("Check for Updates…") {
			updater.checkForUpdates()
		}
		.disabled(!updater.canCheckForUpdates)
	}
}

/// Hands SwiftUI's open-window action to the router, so code outside SwiftUI, such as a clicked notification, can open
/// the main window. Commands are built at launch and live as long as the app, with or without windows.
private struct OpenWindowBridge: Commands {
	let router: MainWindowRouter

	@Environment(\.openWindow) private var openWindow

	var body: some Commands {
		let _ = router.register(openWindow)

		CommandGroup(after: .windowArrangement) {}
	}
}

#if DEBUG
private struct DebugCommands: Commands {
	let scheduleRunner: ScheduleRunner

	var body: some Commands {
		CommandMenu("Debug") {
			// Checks the schedules' wake handling without sleeping the Mac.
			Button("Simulate Wake") {
				scheduleRunner.didWake(now: .now)
			}
		}
	}
}
#endif
