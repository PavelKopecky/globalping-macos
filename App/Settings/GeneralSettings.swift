import KeyboardShortcuts
import ServiceManagement
import SwiftUI

/// The appearance, opening the app at login, and the global shortcut for the menu bar panel.
struct GeneralSettings: View {
	@State private var openAtLogin = OpenAtLogin()
	@AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

	var body: some View {
		SettingsSection(title: "General", note: "Globalping stays in the menu bar when its windows are closed. The shortcut opens the menu bar panel from any app, ready to type a target.") {
			SettingsRow(title: "Appearance") {
				MenuField(title: "Appearance", selection: $appearance, options: AppAppearance.allCases.map { .init(value: $0, title: $0.title) })
			}
			.onChange(of: appearance) {
				appearance.apply()
			}

			Hairline(.row)

			SettingsRow(title: "Open at login") {
				Toggle("Open at login", isOn: Binding(get: { openAtLogin.isEnabled }, set: { openAtLogin.set($0) }))
					.toggleStyle(.switch)
					.labelsHidden()
			}

			if openAtLogin.status == .requiresApproval {
				HStack(spacing: Spacing.medium) {
					Text("Allow Globalping in System Settings › General › Login Items to finish.")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
						.fixedSize(horizontal: false, vertical: true)

					Spacer(minLength: Spacing.medium)

					Button("Open Login Items") {
						SMAppService.openSystemSettingsLoginItems()
					}
					.gpSecondaryButtonStyle()
				}
				.padding(.bottom, Spacing.small)
			}

			if let error = openAtLogin.error {
				Text(error)
					.font(.gpSubLabel)
					.foregroundStyle(.gpFailure)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.bottom, Spacing.small)
			}

			Hairline(.row)

			SettingsRow(title: "Quick measure shortcut") {
				KeyboardShortcuts.Recorder(for: .openQuickMeasure)
					.accessibilityLabel("Quick measure shortcut")
			}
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
