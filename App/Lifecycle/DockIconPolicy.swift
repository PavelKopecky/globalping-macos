import AppKit

/// Shows the Dock icon, and with it the app's menu bar, only while the app has a window open, such as the main window
/// or Settings; with every window closed the app lives in the menu bar alone. Windows that can't become main, such as
/// the menu bar panel and alerts, don't count. A minimized window keeps the icon, since it sits in the Dock.
@MainActor
final class DockIconPolicy {
	private var observers: [any NSObjectProtocol] = []

	/// Brings the app forward as a regular app before it opens or shows a window, so the window comes up in front with
	/// the app's menu bar. Switching after the window is up would leave the menu bar of the app before.
	static func activateForWindow() {
		NSApp.setActivationPolicy(.regular)
		NSApp.activate()
	}

	func start() {
		let center = NotificationCenter.default

		for name in [NSWindow.didBecomeKeyNotification, NSWindow.didDeminiaturizeNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.update(closing: nil)
				}
			})
		}

		// The closing window is still visible while it closes.
		observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] notification in
			let closing = (notification.object as? NSWindow).map(ObjectIdentifier.init)

			MainActor.assumeIsolated {
				self?.update(closing: closing)
			}
		})

		// After launch has put up the windows it restores, or none.
		Task {
			update(closing: nil)
		}
	}

	private func update(closing: ObjectIdentifier?) {
		let hasWindow = NSApp.windows.contains { window in
			ObjectIdentifier(window) != closing && window.canBecomeMain && (window.isVisible || window.isMiniaturized)
		}
		let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory

		if NSApp.activationPolicy() != policy {
			NSApp.setActivationPolicy(policy)
		}
	}
}
