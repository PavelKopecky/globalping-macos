import GlobalpingKit
import SwiftUI

/// A run's results: the header with the run's status and actions, and the tags and note of its record, the headline figures, the probes on a map next to
/// the type's chart, the location breakdown, and the sortable, searchable probe table, which shows each probe's
/// figures or its raw output. Everything fills in live as the run's snapshots arrive. When every probe failed or went offline, a
/// summary of why replaces the figures, the overview and the breakdown. The views that arrive with the run's end,
/// such as the breakdown, open in place and move the table below them, rather than pushing it down at once.
///
/// Key it by the run's ID, so a new run starts with its own sort, open rows and chosen target.
struct MeasurementResultsView: View {
	let run: MeasurementRun
	let isRunning: Bool
	var comparisonFailure: RunFailure?
	var pollingFailure: RunFailure?
	/// The run's record in the history, for its tags, note and pin; `nil` before the API accepted the run.
	var record: MeasurementRecord?
	/// Runs the recorded measurement again, on the same probes or from the same locations; `nil` hides the button.
	var onRunAgain: ((_ onSameProbes: Bool) -> Void)?
	/// Stops waiting for the remaining results; `nil` hides the button.
	var onStop: (() -> Void)?
	/// Deletes the run's record; `nil` leaves Delete out of the More menu.
	var onDelete: (() -> Void)?

	@State private var sortKey = ResultSorting.Key.location
	@State private var sortOrder = ResultSorting.Order.ascending
	@State private var saveFailure: FailureBanner.Content?
	@State private var finishFailure: FailureBanner.Content?
	@Environment(\.scheduleRun) private var scheduleRun

	var body: some View {
		let rows = run.probeRows(sortedBy: sortKey, order: sortOrder)
		let failures = FailureSummary(run: run)

		VStack(alignment: .leading, spacing: Spacing.card) {
			ResultHeader(run: run, isRunning: isRunning, isPinned: record?.isPinned ?? false) { isCompact in
				runActions(rows, isCompact: isCompact)
			} annotations: {
				if let record {
					AnnotationLine(item: record)
				}
			}
			.padding(.bottom, Spacing.large - Spacing.card)

			ForEach(RunProblems(comparisonFailure: comparisonFailure, pollingFailure: pollingFailure).all, id: \.title) { content in
				FailureBanner(content: content)
			}

			if let saveFailure {
				FailureBanner(content: saveFailure) {
					self.saveFailure = nil
				}
			}

			if let finishFailure {
				FailureBanner(content: finishFailure) {
					self.finishFailure = nil
				}
			}

			if let failures {
				FailureSummaryCard(summary: failures)
					.gpRevealTransition()
			} else {
				let figures = ResultFigures(run: run, isRunning: isRunning)

				StatStrip(stats: figures.stats, isProvisional: figures.isProvisional)
					.gpRevealTransition()

				ResultOverview(run: run, isRunning: isRunning)
					.gpRevealTransition()

				if let breakdown = run.breakdown {
					BreakdownView(breakdown: breakdown)
						.gpRevealTransition()
				}
			}

			ProbeTableCard(run: run, rows: rows, sortKey: $sortKey, sortOrder: $sortOrder)
		}
		// The results are the last thing on every page that shows them, so nothing outside moves on its own.
		.gpAnimation(Motion.reveal, value: run.isFinished)
		.gpAnimation(Motion.reveal, value: failures == nil)
		.gpAnnouncesRun(run, isRunning: isRunning, comparisonFailure: comparisonFailure, pollingFailure: pollingFailure)
		.gpAnnouncesFailure(saveFailure)
		.gpAnnouncesFailure(finishFailure)
	}

	/// What can be done with the results, for the header.
	@ViewBuilder
	private func runActions(_ rows: [MeasurementRun.ProbeRow], isCompact: Bool) -> some View {
		ResultShareMenu(run: run, rows: rows, isIconOnly: isCompact, saveFailure: $saveFailure)

		if let url = ResultText.websiteURL(of: run) {
			Link(destination: url) {
				Label("Open in Browser", systemImage: "safari")
			}
			.gpGhostButtonStyle(iconOnly: isCompact)
			.help("Open on globalping.io")
		}

		if let scheduleRun {
			Button("Schedule", systemImage: "calendar.badge.plus") {
				scheduleRun(run)
			}
			.gpGhostButtonStyle(iconOnly: isCompact)
			.disabled(!run.canBeScheduled)
			.help("Run this measurement every few minutes or hours")
		}

		if let record {
			RecordMoreMenu(record: record, onDelete: onDelete)
		}

		if isRunning, let onStop {
			Button("Stop", systemImage: "stop.fill", action: onStop)
				.gpSecondaryButtonStyle()
				.help("Stop waiting for the remaining probes")
		} else if let record {
			FinishRunButton(record: record, failure: $finishFailure)

			if let onRunAgain {
				RunAgainButton(record: record, onRunAgain: onRunAgain)
			}
		}
	}
}

/// Fetches the rest of a run that ended before all its results were in, which Globalping went on measuring after the
/// app stopped following it; shown only once the session or schedule that started the run no longer follows it
/// (`MeasurementHistory.canFinish(_:)`). It only reads the measurement, so it uses no tests. While the history polls
/// the run, finishing it or resuming it, such as at launch or when a newer run replaces it, it waits.
private struct FinishRunButton: View {
	let record: MeasurementRecord
	@Binding var failure: FailureBanner.Content?

	@Environment(MeasurementSession.self) private var session
	@Environment(MeasurementHistory.self) private var history

	var body: some View {
		if history.canFinish(record) {
			let isFinishing = history.follower(of: record.id) == .history

			Button(isFinishing ? "Finishing…" : "Finish", systemImage: "arrow.down.circle", action: finish)
				.gpSecondaryButtonStyle()
				.disabled(isFinishing)
				.help("Get the rest of the results Globalping measured, without running the measurement again or using tests")
		}
	}

	private func finish() {
		failure = nil

		Task {
			switch await session.finish(record) {
				case .success(let run?):
					RunStatus.announceEnd(of: run)
				case .success(nil):
					break
				case .failure(let error):
					failure = FailureBanner.Content(finishing: error)
			}
		}
	}
}
