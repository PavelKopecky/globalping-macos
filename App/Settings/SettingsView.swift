import SwiftUI

/// The Settings window (⌘,): the appearance, opening at login, the global shortcut and the history, on the app's own
/// page and cards like its other windows.
struct SettingsView: View {
	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.xLarge) {
			GeneralSettings()

			HistorySettings()
		}
		.padding(Spacing.xLarge)
		.frame(width: 480)
		.fixedSize(horizontal: false, vertical: true)
		.background {
			Color.gpPage
				.ignoresSafeArea()
		}
		.gpEndsEditingOnClick()
	}
}

/// A group of settings: a card with its title and rows, and a note under the card.
struct SettingsSection<Rows: View>: View {
	let title: String
	let note: String
	@ViewBuilder var rows: Rows

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			SectionCard(title) {
				VStack(alignment: .leading, spacing: 0) {
					rows
				}
			}

			Text(note)
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextSecondary)
				.fixedSize(horizontal: false, vertical: true)
				.padding(.horizontal, Spacing.card)
		}
	}
}

/// One setting: its name, and its control at the trailing edge.
struct SettingsRow<Control: View>: View {
	static var minHeight: CGFloat { 40 }

	let title: String
	@ViewBuilder var control: Control

	var body: some View {
		HStack(spacing: Spacing.medium) {
			Text(title)
				.font(.gpBody)
				.foregroundStyle(.gpTextPrimary)

			Spacer(minLength: Spacing.medium)

			control
		}
		.frame(minHeight: Self.minHeight)
	}
}

/// How long the history keeps measurements. Changing it deletes what is now too old right away.
private struct HistorySettings: View {
	@Environment(MeasurementHistory.self) private var history
	@AppStorage(HistoryRetention.storageKey) private var retention = HistoryRetention.forever

	var body: some View {
		SettingsSection(title: "History", note: "Pinned measurements are always kept. Older ones are deleted from this Mac; their links work while globalping.io keeps the results.") {
			SettingsRow(title: "Keep measurements") {
				MenuField(title: "Keep measurements", selection: $retention, options: HistoryRetention.allCases.map { .init(value: $0, title: $0.title) })
			}
		}
		.onChange(of: retention) {
			history.prune(keeping: retention, now: .now)
		}
	}
}
