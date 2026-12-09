import AppKit
import SwiftUI

/// Hides the window's close, minimise and zoom buttons until the pointer is over this view, then fades them in, so
/// the space under them can hold the sidebar's logo. In full screen macOS fades them in itself, with the bar that
/// slides in from the top. `isShown` follows them either way.
struct WindowButtonsReveal: NSViewRepresentable {
	@Binding var isShown: Bool

	/// How long the buttons take to fade. What gives way to them, such as the sidebar's logo, fades with `fade`, so
	/// one goes as the other comes, never both or neither showing.
	static let fadeDuration: TimeInterval = 0.2
	static let fade = Animation.easeInOut(duration: fadeDuration)

	func makeNSView(context: Context) -> RevealView {
		RevealView()
	}

	func updateNSView(_ view: RevealView, context: Context) {
		view.onChange = { isShown in
			self.isShown = isShown
		}
	}

	final class RevealView: NSView {
		var onChange: (Bool) -> Void = { _ in }

		private var isPointerInside = false
		private var isFullScreen = false
		private var observers: [any NSObjectProtocol] = []
		private var visibility: NSKeyValueObservation?

		// Clicks go to what is under it.
		override func hitTest(_ point: NSPoint) -> NSView? {
			nil
		}

		override func updateTrackingAreas() {
			super.updateTrackingAreas()
			trackingAreas.forEach(removeTrackingArea)
			addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
		}

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			observers.forEach(NotificationCenter.default.removeObserver)
			observers = []

			visibility = nil

			guard let window else {
				return
			}

			isFullScreen = window.styleMask.contains(.fullScreen)
			visibility = window.standardWindowButton(.closeButton)?.observe(\.alphaValue, options: [.initial, .new]) { [weak self] _, change in
				let isShown = (change.newValue ?? 0) > 0.5

				MainActor.assumeIsolated {
					self?.onChange(isShown)
				}
			}

			let center = NotificationCenter.default

			observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.isFullScreen = true
				}
			})

			observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated {
					self?.isFullScreen = false
					self?.update(animated: false)
				}
			})

			update(animated: false)
		}

		override func mouseEntered(with event: NSEvent) {
			isPointerInside = true
			update(animated: true)
		}

		override func mouseExited(with event: NSEvent) {
			isPointerInside = false
			update(animated: true)
		}

		private func update(animated: Bool) {
			guard let window, !isFullScreen else {
				return
			}

			let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)

			NSAnimationContext.runAnimationGroup { context in
				context.duration = animated ? WindowButtonsReveal.fadeDuration : 0
				context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

				for button in buttons {
					button.animator().alphaValue = isPointerInside ? 1 : 0
				}
			}
		}
	}
}
