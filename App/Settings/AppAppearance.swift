import AppKit

/// Whether the app follows the system's light or dark appearance, or keeps one of them. It applies to every window
/// of the app, the menu bar panel included.
enum AppAppearance: String, CaseIterable, Identifiable {
	case system
	case light
	case dark

	static let storageKey = "appearance"

	/// The setting as stored.
	static var current: Self {
		UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init) ?? .system
	}

	var id: Self { self }

	var title: String {
		switch self {
			case .system: "System"
			case .light: "Light"
			case .dark: "Dark"
		}
	}

	@MainActor
	func apply() {
		NSApp.appearance = switch self {
			case .system: nil
			case .light: NSAppearance(named: .aqua)
			case .dark: NSAppearance(named: .darkAqua)
		}
	}
}
