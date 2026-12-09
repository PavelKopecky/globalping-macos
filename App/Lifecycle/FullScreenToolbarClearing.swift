import AppKit

/// In full screen, macOS moves a window's toolbar into a window of its own, over a grey bar that the SwiftUI toolbar
/// background setting doesn't reach, which slides in with the menu bar or, while the menu bar stays shown, stays over
/// the top of the page. This clears the bar and lets the pointer through it, so the sidebar and the page headers show
/// and work under it as they do in a window. The window buttons move into that window too, so a click that lands on
/// one is handed to it.
@MainActor
final class FullScreenToolbarClearing {
	private var observers: [any NSObjectProtocol] = []
	private var clickMonitor: Any?

	private static let windowButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

	func start() {
		let center = NotificationCenter.default

		// The toolbar's window comes on screen on entering full screen, also when a window is restored in it at
		// launch, and AppKit may put the bar back whenever it lays the toolbar out again; a window updates after every
		// event.
		for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didUpdateNotification] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { notification in
				guard let window = notification.object as? NSWindow, window.className == "NSToolbarFullScreenWindow" else {
					return
				}

				MainActor.assumeIsolated {
					Self.clear(window)
				}
			})
		}

		clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
			let isHandled = MainActor.assumeIsolated {
				Self.clickWindowButton(under: event)
			}

			return isHandled ? nil : event
		}
	}

	/// Clicks the full-screen window's button the click landed on, if any. Its bar is off screen while hidden, so a
	/// button is found only while shown.
	private static func clickWindowButton(under event: NSEvent) -> Bool {
		guard let window = event.window else {
			return false
		}

		let point = window.convertPoint(toScreen: event.locationInWindow)

		for fullScreenWindow in NSApp.windows where fullScreenWindow.styleMask.contains(.fullScreen) {
			for type in windowButtons {
				guard let button = fullScreenWindow.standardWindowButton(type), button.isEnabled, !button.isHiddenOrHasHiddenAncestor, let host = button.window else {
					continue
				}

				if host.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) {
					button.performClick(nil)
					return true
				}
			}
		}

		return false
	}

	private static func clear(_ window: NSWindow) {
		if window.isOpaque {
			window.isOpaque = false
			window.backgroundColor = .clear
		}

		if !window.ignoresMouseEvents {
			window.ignoresMouseEvents = true
		}

		window.contentView.map(hideBackgrounds)
	}

	private static func hideBackgrounds(in view: NSView) {
		if view.className == "NSTitlebarBackgroundView" {
			// Only when shown, so an update does not lay the bar out again.
			if !view.isHidden {
				view.isHidden = true
			}
		} else {
			view.subviews.forEach(hideBackgrounds)
		}
	}
}
