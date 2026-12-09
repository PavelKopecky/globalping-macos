import AppKit
import SwiftUI

/// The Globalping item in the menu bar and the panel it opens below itself. The item is an `NSStatusItem` and the
/// panel a non-activating `NSPanel` rather than a SwiftUI `MenuBarExtra`, which can't be opened from code, as the
/// global shortcut needs. The panel takes the keyboard without bringing the app forward, so its windows stay where
/// they are; it shows on every Space, over full-screen apps too, and closes when it loses the keyboard, with Escape,
/// or with another click on the item.
@MainActor
final class MenuBarStatusItem {
	let panel = MenuBarPanelController()

	private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
	private let window: MenuBarPanelWindow
	private let session: MeasurementSession
	private let clickTarget = ClickTarget()
	/// When the panel last closed by losing the keyboard, which a click on the item itself does first.
	private var lastResignedKey: Date?
	/// Whether the keyboard is in a dropdown of the panel, a child window, from which it comes back to the panel.
	private var isKeyInDropdown = false

	/// The gap between the menu bar and the panel.
	private static let gap: CGFloat = 5
	/// The panel's distance from the screen's edges.
	private static let margin: CGFloat = 8

	init(session: MeasurementSession, @ViewBuilder content: (MenuBarPanelController) -> some View) {
		self.session = session

		let window = MenuBarPanelWindow()
		// The window follows the content's height itself rather than through the hosting controller, which would
		// resize it to the end of each animation at its start.
		let hosting = NSHostingController(rootView: MenuBarPanelHost(content: content(panel)) { [weak window] height in
			window?.fit(contentHeight: height)
		})
		hosting.sizingOptions = []
		window.contentViewController = hosting
		self.window = window

		window.onResignKey = { [weak self] in
			self?.closeUnlessKeyStaysInside()
		}
		window.onBecomeKey = { [weak self, panel] in
			// The keyboard coming back from the panel's own dropdown is not the panel being opened.
			if self?.isKeyInDropdown == true {
				self?.isKeyInDropdown = false
			} else {
				panel.didPresent()
			}
		}
		panel.onClose = { [weak self] in
			self?.close()
		}

		if let button = statusItem.button {
			button.toolTip = "Globalping"
			button.target = clickTarget
			button.action = #selector(ClickTarget.click)
			button.sendAction(on: [.leftMouseDown, .rightMouseDown])
		}

		clickTarget.onClick = { [weak self] in
			self?.toggleFromClick()
		}

		updateIcon()
	}

	/// Opens the panel below the item, on the screen in use, with the target field focused; when it is open, gives
	/// it the keyboard again.
	func open() {
		guard !window.isKeyWindow else {
			panel.didPresent()
			return
		}

		if !window.isVisible {
			position(on: NSScreen.main, near: nil)
		}

		window.makeKeyAndOrderFront(nil)
		statusItem.button?.highlight(true)
	}

	/// Closes the panel once the keyboard has left it, unless it went to a dropdown of the panel, which is a child
	/// window; then it closes when the keyboard leaves that for anything but the panel.
	private func closeUnlessKeyStaysInside() {
		Task { @MainActor in
			guard let child = NSApp.keyWindow, child.parent === window else {
				if !window.isKeyWindow {
					isKeyInDropdown = false
					lastResignedKey = .now
					close()
				}

				return
			}

			isKeyInDropdown = true

			for await _ in NotificationCenter.default.notifications(named: NSWindow.didResignKeyNotification, object: child).map({ _ in () }) {
				break
			}

			closeUnlessKeyStaysInside()
		}
	}

	func close() {
		guard window.isVisible else {
			return
		}

		window.orderOut(nil)
		statusItem.button?.highlight(false)
	}

	private func toggleFromClick() {
		// The click took the keyboard from the open panel, which closed just now: it stays closed.
		if window.isVisible || lastResignedKey.map({ Date.now.timeIntervalSince($0) < 0.3 }) == true {
			close()
			lastResignedKey = nil

			return
		}

		let mouse = NSEvent.mouseLocation
		position(on: NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }, near: mouse.x)
		window.makeKeyAndOrderFront(nil)
		statusItem.button?.highlight(true)
	}

	/// Puts the panel's top edge just below the menu bar of `screen`, centred under the item, or under `x` where the
	/// item shows on another screen, kept clear of the screen's edges.
	private func position(on screen: NSScreen?, near x: CGFloat?) {
		guard let screen = screen ?? statusItem.button?.window?.screen ?? NSScreen.main else {
			return
		}

		let size = window.contentViewController?.view.fittingSize ?? window.frame.size
		let item = itemFrame
		let center = item.flatMap { screen.frame.intersects($0) ? $0.midX : nil } ?? x ?? (screen.visibleFrame.maxX - size.width / 2 - Self.margin)
		let left = min(max(center - size.width / 2, screen.visibleFrame.minX + Self.margin), screen.visibleFrame.maxX - size.width - Self.margin)

		window.topEdge = screen.visibleFrame.maxY - Self.gap
		window.setFrame(NSRect(x: left, y: screen.visibleFrame.maxY - Self.gap - size.height, width: size.width, height: size.height), display: false)
	}

	/// The item's button on screen.
	private var itemFrame: NSRect? {
		guard let button = statusItem.button, let buttonWindow = button.window else {
			return nil
		}

		return buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
	}

	/// Shows the measuring dot while a quick measurement runs, following the session.
	private func updateIcon() {
		withObservationTracking {
			let isMeasuring = session.isQuickMeasuring

			statusItem.button?.image = isMeasuring ? MenuBarIcon.measuring : MenuBarIcon.idle
			statusItem.button?.setAccessibilityLabel(isMeasuring ? "Globalping, measuring" : "Globalping")
		} onChange: { [weak self] in
			Task { @MainActor in
				self?.updateIcon()
			}
		}
	}

	private final class ClickTarget: NSObject {
		var onClick: (() -> Void)?

		@objc func click() {
			onClick?()
		}
	}
}

/// The panel's content pinned to the top of its window, which it tells the height it needs.
private struct MenuBarPanelHost<Content: View>: View {
	let content: Content
	let onHeightChange: (CGFloat) -> Void

	var body: some View {
		content
			.fixedSize(horizontal: false, vertical: true)
			.onGeometryChange(for: CGFloat.self) { geometry in
				geometry.size.height
			} action: { height in
				onHeightChange(height)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
	}
}

/// The menu bar panel's window: borderless and see-through, so the content's rounded shape is its shape and shadow,
/// and floating on every Space. It keeps its top edge where it was placed as its content grows or shrinks.
private final class MenuBarPanelWindow: NSPanel {
	var onResignKey: (() -> Void)?
	var onBecomeKey: (() -> Void)?
	/// The screen y the window's top stays at while its height follows the content.
	var topEdge: CGFloat?

	/// Longer than the content's animations, after which the window takes the content's height.
	private static let settleDuration: Duration = .milliseconds(500)
	/// Redraws the shadow while the content animates, then fits the window to it.
	private var settling: Task<Void, Never>?

	init() {
		super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)

		isFloatingPanel = true
		level = .statusBar
		collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
		isOpaque = false
		backgroundColor = .clear
		hasShadow = true
		hidesOnDeactivate = false
		isMovable = false
		animationBehavior = .utilityWindow
		isReleasedWhenClosed = false
	}

	override var canBecomeKey: Bool {
		true
	}

	override var canBecomeMain: Bool {
		false
	}

	/// Follows the content's height: grows at once, so the content has room while it animates, and shrinks once the
	/// content has settled, so the animation is never cut off. Meanwhile the shadow, drawn from what the content
	/// shows, is redrawn each frame.
	func fit(contentHeight: CGFloat) {
		settling?.cancel()

		guard isVisible else {
			setHeight(contentHeight)
			return
		}

		if contentHeight > frame.height {
			setHeight(contentHeight)
		}

		settling = Task { [weak self] in
			let end = ContinuousClock.now + Self.settleDuration

			while ContinuousClock.now < end {
				try? await Task.sleep(for: .milliseconds(16))

				guard !Task.isCancelled else {
					return
				}

				self?.invalidateShadow()
			}

			self?.setHeight(contentHeight)
		}
	}

	private func setHeight(_ height: CGFloat) {
		guard height != frame.height else {
			invalidateShadow()
			return
		}

		setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height), display: true)
	}

	override func setFrame(_ frameRect: NSRect, display flag: Bool) {
		var frame = frameRect

		if let topEdge {
			frame.origin.y = topEdge - frame.height
		}

		super.setFrame(frame, display: flag)
		// The shadow follows the content's rounded shape.
		invalidateShadow()
	}

	override func becomeKey() {
		super.becomeKey()
		onBecomeKey?()
	}

	override func resignKey() {
		super.resignKey()
		onResignKey?()
	}
}
