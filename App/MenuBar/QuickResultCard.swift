import GlobalpingKit
import SwiftUI

/// A quick measurement's results in the menu bar panel: the target with the run's status, where it ran from, the
/// headline figures in a row, and the first few probes with their headline value, all filling in live. The full
/// results open in the main window. The panel animates its probes arriving, which move what is below the card too.
struct QuickResultCard: View {
	let run: MeasurementRun
	let isRunning: Bool
	/// Why the comparison target could not be measured.
	var comparisonFailure: RunFailure?
	/// Why polling stopped early.
	var pollingFailure: RunFailure?
	var onOpen: () -> Void
	/// Opens the schedule editor with this measurement; `nil` hides the button.
	var onSchedule: (() -> Void)?
	var onDismiss: () -> Void

	/// The probes listed here; the rest are a click away.
	static let probeLimit = 4

	@State private var isMoreHovered = false

	var body: some View {
		// In the full results' first order, by location.
		let rows = run.probeRows(sortedBy: .location, order: .ascending)
		let status = RunStatus(run: run, isRunning: isRunning)

		VStack(alignment: .leading, spacing: Spacing.medium) {
			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				HStack(spacing: Spacing.small) {
					Text(run.targets.map(\.target).joined(separator: " vs "))
						.font(.gpCardTitle)
						.foregroundStyle(.gpTextPrimary)
						.lineLimit(1)
						.truncationMode(.middle)
						.accessibilityAddTraits(.isHeader)

					StatusChip(status.title, kind: status.kind)

					Spacer(minLength: Spacing.small)

					HStack(spacing: Spacing.xxSmall) {
						Button("Open in Window", systemImage: "macwindow", action: onOpen)
							.gpGhostButtonStyle(iconOnly: true)
							.help("Show the full results in the main window")

						if let onSchedule {
							Button("Schedule", systemImage: "calendar.badge.plus", action: onSchedule)
								.gpGhostButtonStyle(iconOnly: true)
								.disabled(!run.canBeScheduled)
								.help("Run this measurement every few minutes or hours")
						}

						Button("Dismiss", systemImage: "xmark", action: onDismiss)
							.gpGhostButtonStyle(iconOnly: true)
							.help("Clear these results from the panel; they stay in the history")
					}
					.controlSize(.small)
				}

				Text(details)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
					.lineLimit(1)
			}

			ForEach(RunProblems(comparisonFailure: comparisonFailure, pollingFailure: pollingFailure).all, id: \.title) { content in
				problem(content)
			}

			if FailureSummary(run: run) == nil {
				let figures = ResultFigures(run: run, isRunning: isRunning)

				CompactStats(stats: figures.stats, isProvisional: figures.isProvisional)
			}

			VStack(spacing: 0) {
				ForEach(rows.prefix(Self.probeLimit)) { row in
					QuickProbeRow(row: row, type: run.type)
				}
			}

			if rows.count > Self.probeLimit {
				Button(action: onOpen) {
					Text("\(rows.count - Self.probeLimit) more \(rows.count - Self.probeLimit == 1 ? "probe" : "probes") in the window")
						.font(.gpSubLabel)
						.foregroundStyle(isMoreHovered ? .gpTextPrimary : .gpTextSecondary)
				}
				.gpRowButtonStyle()
				.gpHover($isMoreHovered)
				.padding(.top, -Spacing.small)
			}
		}
		// Rows arriving appear in their place while the card grows to them, so they stay inside it meanwhile.
		.gpRevealBounds()
		.padding(Spacing.medium)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
		.gpAnnouncesRun(run, isRunning: isRunning, comparisonFailure: comparisonFailure, pollingFailure: pollingFailure)
	}

	/// A problem with the run in a line or two beside a red dot.
	private func problem(_ content: FailureBanner.Content) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
			FailureDot()

			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				Text(content.title)
					.font(.gpSubLabel.weight(.medium))
					.foregroundStyle(.gpTextPrimary)

				if let message = content.message {
					Text(message)
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
						.lineLimit(2)
				}
			}
		}
		.help(content.spokenText)
		.accessibilityElement(children: .combine)
	}

	/// `Ping · Europe · 3 probes`.
	private var details: String {
		let locations = run.locations.map(LocationMatching.label(for:))
		let from = locations.isEmpty ? "Same probes as before" : ListFormatter.localizedString(byJoining: locations)

		return [run.typeTitle, from, run.probesCountText].compactMap(\.self).joined(separator: " · ")
	}
}

/// A run's headline figures, each a small label over its value as the stat strip has them: on one line, or in two
/// rows of two when they don't fit, such as a comparison's pairs.
private struct CompactStats: View {
	let stats: [StatStrip.Stat]
	var isProvisional = false

	var body: some View {
		ViewThatFits(in: .horizontal) {
			HStack(alignment: .top, spacing: Spacing.medium) {
				ForEach(stats) { stat in
					cell(stat)
				}
			}

			Grid(alignment: .topLeading, horizontalSpacing: Spacing.medium, verticalSpacing: Spacing.small) {
				ForEach(Array(stride(from: 0, to: stats.count, by: 2)), id: \.self) { index in
					GridRow {
						ForEach(stats[index..<min(index + 2, stats.count)]) { stat in
							cell(stat)
						}
					}
				}
			}
		}
		.gpAnimation(Motion.state, value: isProvisional)
	}

	/// At its full width, so a figure never truncates on the line, and the line gives way to the rows instead.
	private func cell(_ stat: StatStrip.Stat) -> some View {
		VStack(alignment: .leading, spacing: 3) {
			HStack(spacing: Spacing.xSmall) {
				Text(stat.title)
					.font(.gpColumnHeader)
					.foregroundStyle(.gpTextTertiary)

				if stat.isProblem {
					FailureDot()
				}
			}

			value(stat.value)
				.font(.gpBodyMedium)
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)
				.opacity(isProvisional ? StatStrip.provisionalOpacity : 1)
		}
		.lineLimit(1)
		.fixedSize()
		.frame(maxWidth: .infinity, alignment: .leading)
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private func value(_ value: StatStrip.Stat.Value) -> some View {
		switch value {
			case .loading:
				SkeletonBlock(width: 36)
					.frame(height: 16)
					.accessibilityLabel("Loading")
			case .missing:
				Text("–")
					.foregroundStyle(.gpTextTertiary)
			case .figure(let figure, let unit):
				figureText(figure, unit: unit)
			case .pair(let first, let second, let unit):
				figureText("\(side(first)) vs \(side(second))", unit: unit)
			case .text(let text):
				Text(text)
		}
	}

	private func figureText(_ figure: String, unit: String?) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 3) {
			Text(figure)

			if let unit {
				Text(unit)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
			}
		}
	}

	private func side(_ side: StatStrip.Stat.Side) -> String {
		switch side {
			case .figure(let figure): figure
			case .missing: "–"
			case .loading: "…"
		}
	}
}

/// One probe of a quick measurement: its flag, city and network, and its headline value in the latency colours, or
/// for a comparison each target's value; a test still running shows a placeholder.
private struct QuickProbeRow: View {
	let row: MeasurementRun.ProbeRow
	let type: MeasurementType

	static let height: CGFloat = 30
	/// The least width of each of a comparison's values, trailing-aligned, so the pairs line up down the list.
	private static let comparisonValueWidth: CGFloat = 64

	var body: some View {
		HStack(spacing: Spacing.small) {
			// The flag and "vs" keep their width: a long place name truncates rather than squeezing them away.
			Text(row.probe.location.flag)
				.font(.system(size: 14))
				.fixedSize()
				.accessibilityHidden(true)

			Text(row.probe.location.placeName)
				.font(.gpBody)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)
				.layoutPriority(1)

			// A comparison's two values leave no room for it.
			if row.results.count == 1 {
				Text(row.probe.location.networkName)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
					.lineLimit(1)
			}

			Spacer(minLength: Spacing.small)

			ForEach(Array(row.results.enumerated()), id: \.offset) { index, result in
				if index > 0 {
					Text("vs")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextTertiary)
						.fixedSize()
				}

				value(result)
					.frame(minWidth: row.results.count > 1 ? Self.comparisonValueWidth : nil, alignment: .trailing)
			}
		}
		.frame(height: Self.height)
		.accessibilityElement(children: .combine)
	}

	@ViewBuilder
	private func value(_ result: TestResult?) -> some View {
		let summary = result.map { ResultSummary(result: $0) }

		switch summary?.headline {
			case nil, .inProgress?:
				SkeletonBlock()
					.accessibilityLabel("Running")
			case .latency(let latency, _)?:
				HStack(alignment: .firstTextBaseline, spacing: Spacing.iconGap) {
					if summary?.errorStatus != nil {
						FailureDot()
							.help("The probe got an error status")
							.accessibilityLabel("Error status")
					}

					LatencyFigure {
						Text(latency.formattedLatency)
							.gpLatencyForeground(latency, type: type)
					}
				}
			case .noTiming?:
				Text("Timed out")
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextSecondary)
			case .failed(let source)?:
				HStack(spacing: Spacing.xSmall) {
					FailureDot()

					Text(source.failureText)
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
				}
				.fixedSize()
			case .offline?:
				HStack(spacing: Spacing.xSmall) {
					OfflineDot()

					Text("Offline")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
				}
				.fixedSize()
		}
	}
}
