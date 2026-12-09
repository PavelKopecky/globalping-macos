import GlobalpingKit
import SwiftData
import SwiftUI

/// The last few recorded runs in the menu bar panel. A row opens its run in the main window; each runs again on the
/// same probes from its button, with the results in the panel.
struct MenuBarRecentRuns: View {
	let onOpen: (UUID?) -> Void
	let onRunAgain: (MeasurementRecord) -> Void

	@Query(.latestRecords(5)) private var recent: [MeasurementRecord]

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.xSmall) {
			HStack {
				Text("Recent")
					.font(.gpCardTitle)
					.foregroundStyle(.gpTextPrimary)
					.accessibilityAddTraits(.isHeader)

				Spacer()

				if !recent.isEmpty {
					Button("Show All") {
						onOpen(nil)
					}
					.gpGhostButtonStyle()
					.controlSize(.small)
					.help("Open the history")
				}
			}

			if recent.isEmpty {
				Text("Measurements you run appear here.")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
					.padding(.vertical, Spacing.small)
			} else {
				let now = Date.now

				VStack(spacing: 0) {
					ForEach(recent) { record in
						MenuBarRecentRow(record: record, now: now) {
							onRunAgain(record)
						}
						.gpOpensOnActivation {
							onOpen(record.id)
						}
						.gpRowSeparator(isFirst: record.id == recent.first?.id)
						// A new run pushes the others down rather than fading in over them.
						.gpRevealTransition()
					}
				}
			}
		}
	}
}

/// One recorded run in the panel: its type, target and where it ran from; its median in the latency colours, or how
/// it went unless it simply finished; its time, and Run Again.
private struct MenuBarRecentRow: View {
	let record: MeasurementRecord
	/// A run from a day other than `now`'s shows its date rather than its time.
	let now: Date
	var onRunAgain: () -> Void

	static let height: CGFloat = 44

	var body: some View {
		HStack(spacing: Spacing.small) {
			RowIconTile(systemImage: record.type?.systemImage ?? "questionmark", size: 28)

			VStack(alignment: .leading, spacing: 2) {
				Text(record.targets.joined(separator: " vs "))
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)
					.truncationMode(.middle)

				RowDetails(type: record.type?.title ?? record.typeRawValue, details: [record.locationText])
			}
			.layoutPriority(1)

			Spacer(minLength: Spacing.small)

			outcome

			ListedTime(record: record, now: now, font: .gpSubLabel)

			Button("Run Again", systemImage: "arrow.clockwise", action: onRunAgain)
				.gpGhostButtonStyle(iconOnly: true)
				.controlSize(.small)
				.disabled(record.measurementIDs.isEmpty)
				.help("Run the same measurement again on the same probes")
		}
		.gpListRow(height: Self.height)
		.help("Open in the main window")
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
		.accessibilityActions {
			Button("Run Again", action: onRunAgain)
		}
	}

	@ViewBuilder
	private var outcome: some View {
		if record.status == .finished, record.failureCount == 0, let median = record.median, let type = record.type {
			LatencyFigure {
				Text(median.formattedLatency)
					.gpLatencyForeground(median, type: type)
			}
			.help("Median")
		} else {
			HistoryStatusLabel(record: record)
				.fixedSize()
		}
	}
}
