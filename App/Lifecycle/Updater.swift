import AppKit
import Sparkle

/// Sparkle's updater for the directly downloaded build (CONTRIBUTING › Release › Sparkle), behind Check for Updates in
/// the app menu. It starts only when the build has a feed URL and an EdDSA public key: without the key Sparkle refuses
/// every update and shows an error, so builds before the one-time setup, debug builds included, have no updater.
///
/// Sparkle asks on the second launch whether to check automatically, then checks daily. An update a scheduled check
/// finds while Sparkle wouldn't show it in focus, such as when the app sits in the menu bar alone, waits until the
/// user next brings the app forward (Sparkle's gentle reminders), instead of an alert behind other apps.
@MainActor
@Observable
final class Updater: NSObject {
	/// Whether this build can update itself; Check for Updates is hidden otherwise.
	let isAvailable: Bool
	/// False while an update session is under way.
	private(set) var canCheckForUpdates = false

	@ObservationIgnored private var controller: SPUStandardUpdaterController?
	@ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
	@ObservationIgnored private var activationObserver: (any NSObjectProtocol)?
	/// A scheduled update that waits for the app to become active.
	@ObservationIgnored private var hasDeferredUpdate = false

	override init() {
		isAvailable = Self.isConfigured(.main)

		super.init()

		guard isAvailable else {
			return
		}

		let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
		self.controller = controller

		canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
			MainActor.assumeIsolated {
				self?.canCheckForUpdates = updater.canCheckForUpdates
			}
		}

		activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.showDeferredUpdate()
			}
		}
	}

	func checkForUpdates() {
		controller?.checkForUpdates(nil)
	}

	/// Whether the Info.plist has both a feed URL and a public key; the build settings behind them are empty until set.
	private static func isConfigured(_ bundle: Bundle) -> Bool {
		["SUFeedURL", "SUPublicEDKey"].allSatisfy { key in
			let value = bundle.object(forInfoDictionaryKey: key) as? String ?? ""

			return !value.trimmingCharacters(in: .whitespaces).isEmpty
		}
	}

	private func showDeferredUpdate() {
		guard hasDeferredUpdate else {
			return
		}

		hasDeferredUpdate = false
		// Brings the update Sparkle is holding back into focus.
		checkForUpdates()
	}
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
	var supportsGentleScheduledUpdateReminders: Bool {
		true
	}

	func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
		immediateFocus
	}

	func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
		hasDeferredUpdate = !handleShowingUpdate
	}

	func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
		hasDeferredUpdate = false
	}

	func standardUserDriverWillFinishUpdateSession() {
		hasDeferredUpdate = false
	}
}
