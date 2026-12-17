import AppKit
import KeyboardShortcuts
import SwiftUI

/// Records a global shortcut in the app's own field well: the KeyboardShortcuts recorder without its search field's
/// capsule, which would draw in the system's colours instead of the app's.
struct ShortcutField: View {
	let name: KeyboardShortcuts.Name
	let title: String

	@State private var isFocused = false

	var body: some View {
		ShortcutRecorder(name: name, isFocused: $isFocused)
			.frame(width: 150)
			// As tall as the recorder, so the well is as tall as the other fields.
			.fixedSize(horizontal: false, vertical: true)
			.gpFieldWell(isFocused: isFocused)
			.accessibilityLabel(title)
	}
}

private struct ShortcutRecorder: NSViewRepresentable {
	let name: KeyboardShortcuts.Name
	@Binding var isFocused: Bool

	func makeNSView(context: Context) -> RecorderHost {
		let recorder = KeyboardShortcuts.RecorderCocoa(for: name)
		recorder.isBezeled = false
		recorder.isBordered = false
		recorder.drawsBackground = false
		recorder.focusRingType = .none
		recorder.font = .gpBody
		recorder.textColor = NSColor(Color.gpTextPrimary)

		let host = RecorderHost(recorder: recorder)
		host.onFocusChange = { isFocused = $0 }

		return host
	}

	func updateNSView(_ host: RecorderHost, context: Context) {
		host.onFocusChange = { isFocused = $0 }
	}
}

/// Holds the recorder and follows the window's first responder, since the recorder, a final class, reports no focus of
/// its own: while it records, its field editor has focus.
private final class RecorderHost: NSView {
	let recorder: KeyboardShortcuts.RecorderCocoa
	var onFocusChange: (Bool) -> Void = { _ in }

	private var observation: NSKeyValueObservation?

	init(recorder: KeyboardShortcuts.RecorderCocoa) {
		self.recorder = recorder
		super.init(frame: .zero)

		recorder.translatesAutoresizingMaskIntoConstraints = false
		addSubview(recorder)

		NSLayoutConstraint.activate([
			recorder.leadingAnchor.constraint(equalTo: leadingAnchor),
			recorder.trailingAnchor.constraint(equalTo: trailingAnchor),
			recorder.centerYAnchor.constraint(equalTo: centerYAnchor),
		])
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: NSView.noIntrinsicMetric, height: recorder.intrinsicContentSize.height)
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()

		observation = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
			MainActor.assumeIsolated {
				guard let self else {
					return
				}

				let responder = window.firstResponder
				let isFocused = responder === self.recorder || (responder as? NSText)?.delegate === self.recorder
				self.onFocusChange(isFocused)
			}
		}
	}
}
