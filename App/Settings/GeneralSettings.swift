import KeyboardShortcuts
import ServiceManagement
import SwiftUI

/// The appearance, opening the app at login, and the global shortcut for the menu bar panel.
struct GeneralSettings: View {
	@State private var openAtLogin = OpenAtLogin()
	@AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

	var body: some View {
		Section {
			LabeledContent("Appearance") {
				MenuField(title: "Appearance", selection: $appearance, options: AppAppearance.allCases.map { .init(value: $0, title: $0.title) })
			}
			.onChange(of: appearance) {
				appearance.apply()
			}

			Toggle("Open at login", isOn: Binding(get: { openAtLogin.isEnabled }, set: { openAtLogin.set($0) }))

			if openAtLogin.status == .requiresApproval {
				LabeledContent {
					Button("Open Login Items") {
						SMAppService.openSystemSettingsLoginItems()
					}
				} label: {
					Text("Allow Globalping in System Settings › General › Login Items to finish.")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
				}
			}

			if let error = openAtLogin.error {
				Text(error)
					.font(.gpSubLabel)
					.foregroundStyle(.gpFailure)
			}

			LabeledContent("Quick measure shortcut") {
				KeyboardShortcuts.Recorder(for: .openQuickMeasure)
			}
		} header: {
			Text("General")
		} footer: {
			Text("Globalping stays in the menu bar when its windows are closed. The shortcut opens the menu bar panel from any app, ready to type a target.")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextSecondary)
		}
		// Approval may have been given in System Settings meanwhile.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			openAtLogin.refresh()
		}
	}
}

/// Whether the app opens at login, as `SMAppService` registers it for the main app.
@MainActor
@Observable
private final class OpenAtLogin {
	private(set) var status = SMAppService.mainApp.status
	/// Why the last change failed.
	private(set) var error: String?

	/// On, including while it waits for the user's approval in System Settings.
	var isEnabled: Bool {
		status == .enabled || status == .requiresApproval
	}

	func set(_ isEnabled: Bool) {
		error = nil

		do {
			if isEnabled {
				try SMAppService.mainApp.register()
			} else {
				try SMAppService.mainApp.unregister()
			}
		} catch {
			self.error = "Couldn’t change this: \(error.localizedDescription)"
		}

		refresh()
	}

	func refresh() {
		status = SMAppService.mainApp.status
	}
}
