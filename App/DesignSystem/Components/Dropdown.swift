import AppKit
import SwiftUI

// Every dropdown is the app's own: a floating panel under the control that opened it, in a borderless child window,
// so it can reach past a card, a sheet or the window's edge. Selects (`MenuField`), button menus (`GhostMenu`) and
// pickers with content of their own, such as the tag picker, all open through `gpDropdown`.

extension View {
	/// Opens `content` in a floating panel under the view while `isPresented`, its `edge` lined up with the view's, or
	/// above it when there is no room below. A click or scroll outside, Escape and the window losing focus close it; content
	/// closes it with `gpDismissDropdown`.
	func gpDropdown(isPresented: Binding<Bool>, edge: HorizontalEdge = .leading, @ViewBuilder content: @escaping () -> some View) -> some View {
		modifier(DropdownModifier(isPresented: isPresented, edge: edge, panel: content))
	}
}

extension EnvironmentValues {
	/// Closes the dropdown the view is in.
	@Entry var gpDismissDropdown = DropdownDismissAction {}
}

struct DropdownDismissAction: Sendable {
	let action: @MainActor @Sendable () -> Void

	@MainActor
	func callAsFunction() {
		action()
	}
}

/// One row of a `DropdownMenu`, or the divider between two groups of rows.
struct DropdownEntry {
	var title = ""
	var systemImage: String?
	/// Whether a choice is the chosen one, which a checkmark shows; `nil` for an action.
	var isOn: Bool?
	var isDestructive = false
	var isEnabled = true
	var isDivider = false
	var perform: () -> Void = {}

	static func action(
		_ title: String,
		systemImage: String? = nil,
		isOn: Bool? = nil,
		isDestructive: Bool = false,
		isEnabled: Bool = true,
		perform: @escaping () -> Void
	) -> Self {
		Self(title: title, systemImage: systemImage, isOn: isOn, isDestructive: isDestructive, isEnabled: isEnabled, perform: perform)
	}

	static var divider: Self {
		Self(isDivider: true)
	}
}

/// The rows of a dropdown: actions with an icon, or choices with a checkmark on the chosen one. The row under the
/// pointer is washed; the arrow keys move the wash, Return takes its row, and taking a row closes the dropdown.
struct DropdownMenu: View {
	let entries: [DropdownEntry]
	/// The control's width, so a select's rows are never narrower than its field.
	var minWidth: CGFloat = 0

	@Environment(\.gpDismissDropdown) private var dismiss
	@State private var highlighted: Int?
	@FocusState private var isFocused: Bool

	var body: some View {
		let hasChecks = entries.contains { $0.isOn != nil }
		let hasIcons = entries.contains { $0.systemImage != nil }

		VStack(alignment: .leading, spacing: 0) {
			ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
				if entry.isDivider {
					Hairline(.rule)
						.padding(.vertical, Spacing.xSmall)
						.padding(.horizontal, -Spacing.xSmall)
				} else {
					row(entry, index: index, hasChecks: hasChecks, hasIcons: hasIcons)
				}
			}
		}
		.padding(Spacing.xSmall)
		.frame(minWidth: max(minWidth, 160), alignment: .leading)
		.fixedSize()
		.focusable()
		.focusEffectDisabled()
		.focused($isFocused)
		.onKeyPress(.downArrow) {
			move(by: 1)

			return .handled
		}
		.onKeyPress(.upArrow) {
			move(by: -1)

			return .handled
		}
		.onKeyPress(.return) {
			highlighted.map { take(entries[$0]) }

			return .handled
		}
		.onAppear {
			isFocused = true
			highlighted = entries.firstIndex { $0.isOn == true }
		}
	}

	private func row(_ entry: DropdownEntry, index: Int, hasChecks: Bool, hasIcons: Bool) -> some View {
		let isHovered = Binding { highlighted == index } set: { isHovered in
			if isHovered {
				highlighted = index
			} else if highlighted == index {
				highlighted = nil
			}
		}

		return Button {
			take(entry)
		} label: {
			HStack(spacing: Spacing.small) {
				if hasChecks {
					Image(systemName: "checkmark")
						.font(.system(size: 10, weight: .semibold))
						.frame(width: 14)
						.opacity(entry.isOn == true ? 1 : 0)
						.accessibilityHidden(true)
				}

				if hasIcons {
					Image(systemName: entry.systemImage ?? "")
						.font(.system(size: 12))
						.foregroundStyle(entry.isDestructive ? .gpFailure : .gpTextSecondary)
						.frame(width: 16)
						.accessibilityHidden(true)
				}

				Text(entry.title)
					.font(.gpBody)
					.lineLimit(1)

				Spacer(minLength: Spacing.large)
			}
			.foregroundStyle(entry.isDestructive ? .gpFailure : .gpTextPrimary)
			.padding(.horizontal, Spacing.small)
			.frame(height: 28)
			.background {
				RoundedRectangle(cornerRadius: 6)
					.fill(highlighted == index && entry.isEnabled ? Color.gpWash : .clear)
			}
			.contentShape(.rect)
			.opacity(entry.isEnabled ? 1 : ControlMetrics.disabledOpacity)
		}
		.gpRowButtonStyle()
		.disabled(!entry.isEnabled)
		.gpHover(isHovered, isEnabled: entry.isEnabled)
		.accessibilityAddTraits(entry.isOn == true ? .isSelected : [])
	}

	/// Moves the wash to the next row that can be taken, around the ends.
	private func move(by step: Int) {
		let rows = entries.indices.filter { !entries[$0].isDivider && entries[$0].isEnabled }

		guard !rows.isEmpty else {
			return
		}

		let position = highlighted.flatMap { rows.firstIndex(of: $0) }
		highlighted = rows[((position ?? (step > 0 ? -1 : 0)) + step + rows.count) % rows.count]
	}

	private func take(_ entry: DropdownEntry) {
		guard entry.isEnabled else {
			return
		}

		// Closed first, so what the row opens, such as a sheet, opens from the window and not from the dropdown.
		dismiss()
		entry.perform()
	}
}

private struct DropdownModifier<Panel: View>: ViewModifier {
	@Binding var isPresented: Bool
	let edge: HorizontalEdge
	@ViewBuilder let panel: () -> Panel

	/// The panel is a window of its own, which gets the environment of the view that opens it.
	@Environment(\.self) private var environment
	// Read on its own as well, and set nearest the content: the copy of the whole environment can still hold the colour
	// scheme from before the app's appearance changed, which drew the rows in the other one.
	@Environment(\.colorScheme) private var colorScheme

	func body(content: Content) -> some View {
		content.background {
			DropdownAnchor(isPresented: $isPresented, edge: edge, panel: isPresented ? AnyView(panel().environment(\.colorScheme, colorScheme).environment(\.self, environment)) : nil)
		}
	}
}

/// The view a dropdown hangs from: it opens and closes the panel as `isPresented` changes, and keeps it showing the
/// latest `panel`.
private struct DropdownAnchor: NSViewRepresentable {
	@Binding var isPresented: Bool
	let edge: HorizontalEdge
	let panel: AnyView?

	func makeCoordinator() -> DropdownPresenter {
		DropdownPresenter()
	}

	func makeNSView(context: Context) -> NSView {
		NSView()
	}

	func updateNSView(_ view: NSView, context: Context) {
		let presenter = context.coordinator
		let isPresented = $isPresented

		presenter.onDismiss = {
			isPresented.wrappedValue = false
		}

		if let panel {
			presenter.show(panel, from: view, edge: edge)
		} else {
			presenter.close()
		}
	}

	static func dismantleNSView(_ view: NSView, coordinator: DropdownPresenter) {
		coordinator.close()
	}
}

@MainActor
private final class DropdownPresenter {
	/// Between the control and the panel.
	private static let gap: CGFloat = 4

	var onDismiss: () -> Void = {}

	private var window: DropdownWindow?
	private var hosting: NSHostingView<DropdownRoot>?
	private weak var anchor: NSView?
	private var edge = HorizontalEdge.leading
	private var clickMonitor: Any?
	private var keyObserver: (any NSObjectProtocol)?

	func show(_ content: AnyView, from anchor: NSView, edge: HorizontalEdge) {
		let root = DropdownRoot(
			content: content,
			// Closed at once, not with the next view update, so what a row does next finds the window key again.
			dismiss: DropdownDismissAction { [weak self] in
				self?.close()
				self?.onDismiss()
			},
			onResize: { [weak self] in self?.layout($0) }
		)

		guard let parent = anchor.window else {
			return
		}

		if let hosting, let window {
			// The rows follow the opener's appearance and the surface follows the window's, so a change of appearance
			// while the panel is open reaches both.
			window.appearance = parent.effectiveAppearance
			hosting.rootView = root

			return
		}

		let hosting = NSHostingView(rootView: root)
		hosting.sizingOptions = []

		let window = DropdownWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
		window.isOpaque = false
		window.backgroundColor = .clear
		// The surface draws its own shadow, inside the window.
		window.hasShadow = false
		window.isReleasedWhenClosed = false
		window.appearance = parent.effectiveAppearance
		// Over a panel that floats, such as the menu bar's.
		window.level = parent.level
		window.contentView = hosting
		window.onCancel = { [weak self] in self?.onDismiss() }

		self.window = window
		self.hosting = hosting
		self.anchor = anchor
		self.edge = edge

		layout(hosting.fittingSize)
		parent.addChildWindow(window, ordered: .above)
		window.makeKey()

		// Scrolling what is under the panel would leave it behind its control, so that closes it too.
		clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
			guard let self, let window = self.window, event.window !== window else {
				return event
			}

			if event.type == .scrollWheel {
				self.onDismiss()

				return event
			}

			// A click on the control that opened the dropdown only closes it, rather than opening it again.
			let isOnAnchor = self.anchor.map { $0.window === event.window && $0.convert($0.bounds, to: nil).contains(event.locationInWindow) } ?? false

			self.onDismiss()

			return isOnAnchor ? nil : event
		}

		keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.onDismiss()
			}
		}
	}

	func close() {
		guard let window else {
			return
		}

		if let clickMonitor {
			NSEvent.removeMonitor(clickMonitor)
		}

		if let keyObserver {
			NotificationCenter.default.removeObserver(keyObserver)
		}

		clickMonitor = nil
		keyObserver = nil
		self.window = nil
		hosting = nil

		let parent = window.parent
		let wasKey = window.isKeyWindow

		parent?.removeChildWindow(window)
		window.orderOut(nil)

		if wasKey {
			parent?.makeKey()
		}
	}

	/// Puts the panel under the control, or above it when the screen has no room below, and keeps it on the screen.
	/// `size` includes the margin the surface's shadow is drawn in.
	private func layout(_ size: CGSize) {
		guard let window, let anchor, let parent = anchor.window, size.width > 0, size.height > 0 else {
			return
		}

		let margin = DropdownRoot.shadowMargin
		let control = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
		let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? .infinite

		var x = edge == .leading ? control.minX - margin : control.maxX - size.width + margin
		x = min(max(x, screen.minX - margin), screen.maxX - size.width + margin)

		var y = control.minY - Self.gap - size.height + margin

		if y + margin < screen.minY {
			y = control.maxY + Self.gap - margin
		}

		window.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
	}
}

/// The panel's window: it takes the keyboard, so a dropdown's field can be typed in and its rows chosen with the keys,
/// and Escape closes it.
private final class DropdownWindow: NSPanel {
	var onCancel: () -> Void = {}

	override var canBecomeKey: Bool {
		true
	}

	override func cancelOperation(_ sender: Any?) {
		onCancel()
	}
}

/// A dropdown's content on its surface, with the margin its shadow needs, reporting its size as it changes.
private struct DropdownRoot: View {
	static let shadowMargin: CGFloat = 28

	let content: AnyView
	let dismiss: DropdownDismissAction
	let onResize: (CGSize) -> Void

	var body: some View {
		content
			.environment(\.gpDismissDropdown, dismiss)
			.gpFloatingPanel(in: .rect(cornerRadius: CornerRadius.card - 2))
			.padding(Self.shadowMargin)
			.fixedSize()
			.onGeometryChange(for: CGSize.self, of: \.size, action: onResize)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
	}
}
