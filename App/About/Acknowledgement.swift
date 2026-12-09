import Foundation

/// Third-party work the app ships, with its licence text bundled in `Resources` (the Lexend licence beside the fonts,
/// the others in `Resources/Licenses`). Add an entry here and its text there for every dependency that ships in the app.
enum Acknowledgement: String, CaseIterable, Identifiable {
	case lexend
	case keyboardShortcuts
	case sparkle
	case naturalEarth

	var id: Self { self }

	var name: String {
		switch self {
			case .lexend: "Lexend"
			case .keyboardShortcuts: "KeyboardShortcuts"
			case .sparkle: "Sparkle"
			case .naturalEarth: "Natural Earth"
		}
	}

	var licence: String {
		switch self {
			case .lexend: "SIL Open Font License 1.1"
			case .keyboardShortcuts: "MIT License"
			case .sparkle: "MIT License and others"
			case .naturalEarth: "Public domain"
		}
	}

	/// What the app uses it for.
	var role: String {
		switch self {
			case .lexend: "The typeface of titles and figures."
			case .keyboardShortcuts: "Records the quick measure shortcut."
			case .sparkle: "Keeps the app up to date."
			case .naturalEarth: "The land outlines of the result map."
		}
	}

	var website: URL {
		switch self {
			case .lexend: URL(string: "https://www.lexend.com")!
			case .keyboardShortcuts: URL(string: "https://github.com/sindresorhus/KeyboardShortcuts")!
			case .sparkle: URL(string: "https://sparkle-project.org")!
			case .naturalEarth: URL(string: "https://www.naturalearthdata.com")!
		}
	}

	/// The full licence text, read from the app's resources.
	var licenceText: String {
		guard
			let url = Bundle.main.url(forResource: resourceName, withExtension: "txt"),
			let text = try? String(contentsOf: url, encoding: .utf8)
		else {
			// Only a build that left the file out of the bundle gets here.
			return "The licence text is missing from this build."
		}

		return text.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var resourceName: String {
		switch self {
			case .lexend: "OFL"
			case .keyboardShortcuts: "License-KeyboardShortcuts"
			case .sparkle: "License-Sparkle"
			case .naturalEarth: "License-NaturalEarth"
		}
	}
}
