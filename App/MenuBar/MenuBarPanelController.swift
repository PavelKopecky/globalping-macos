import Observation

/// What the menu bar panel's content needs from its window: a count of the times it was shown, so it focuses its
/// target field each time, and a way to close it. `MenuBarStatusItem` drives it.
@MainActor
@Observable
final class MenuBarPanelController {
	/// Counts the times the panel was shown, or asked for while shown.
	private(set) var presentations = 0

	@ObservationIgnored var onClose: (() -> Void)?

	func didPresent() {
		presentations += 1
	}

	func close() {
		onClose?()
	}
}
