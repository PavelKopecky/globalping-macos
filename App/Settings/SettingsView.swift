import SwiftUI

/// The Settings window (⌘,): the appearance, opening at login, the global shortcut and the history.
struct SettingsView: View {
	var body: some View {
		Form {
			GeneralSettings()

			HistorySettings()
		}
		.formStyle(.grouped)
		.frame(width: 460)
		.fixedSize(horizontal: false, vertical: true)
	}
}

/// How long the history keeps measurements. Changing it deletes what is now too old right away.
private struct HistorySettings: View {
	@Environment(MeasurementHistory.self) private var history
	@AppStorage(HistoryRetention.storageKey) private var retention = HistoryRetention.forever

	var body: some View {
		Section {
			LabeledContent("Keep measurements") {
				MenuField(title: "Keep measurements", selection: $retention, options: HistoryRetention.allCases.map { .init(value: $0, title: $0.title) })
			}
		} header: {
			Text("History")
		} footer: {
			Text("Pinned measurements are always kept. Older ones are deleted from this Mac; their links work while globalping.io keeps the results.")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextSecondary)
		}
		.onChange(of: retention) {
			history.prune(keeping: retention, now: .now)
		}
	}
}
