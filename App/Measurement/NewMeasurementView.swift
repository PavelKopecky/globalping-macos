import GlobalpingKit
import SwiftData
import SwiftUI

/// The New Measurement screen: its header with the hourly allowance, the composer, and the results of the latest run.
/// The composer and the results read the session in views of their own, so typing redraws only the composer and a
/// snapshot arriving only the results.
struct NewMeasurementView: View {
	/// Opens a recorded run in the history; `nil` opens the history itself.
	let openRecord: (UUID?) -> Void

	@Environment(GlobalpingService.self) private var service
	@Environment(MeasurementSession.self) private var session

	var body: some View {
		PageScrollView {
			PageHeader(title: "New Measurement") {
				ComposerAllowance()
			}

			ComposerSection()
				// Lets the location suggestions open over the results.
				.zIndex(1)
				.padding(.bottom, Spacing.section)

			Group {
				if let runID = session.runID {
					LiveResults(runID: runID)
						.gpRevealTransition()
				} else {
					// Collapses while the results open under it, so the page's height changes in one movement.
					ResultsPlaceholder(openRecord: openRecord) { session.rerun($0, from: .composer) }
						.gpRevealTransition()
				}
			}
		}
		// For the whole page, so the composer card and the results below it move together. Only the results opening
		// under the placeholder animates: a run replacing the one shown swaps in at once, as animating every figure,
		// chart and row of the old results into the new ones would drop frames for nothing.
		.gpAnimation(Motion.reveal, value: session.failure(from: .composer))
		.gpAnimation(Motion.reveal, value: session.runID == nil)
		.task {
			await service.loadProbes()
		}
		.refreshesAllowance(service)
	}
}

/// The hourly allowance in the page header, with what the draft would use of it.
private struct ComposerAllowance: View {
	@Environment(GlobalpingService.self) private var service
	@Environment(MeasurementSession.self) private var session

	var body: some View {
		AllowanceSummary(draft: session.draft, service: service)
	}
}

/// The composer with the session's draft.
private struct ComposerSection: View {
	@Environment(GlobalpingService.self) private var service
	@Environment(MeasurementSession.self) private var session

	var body: some View {
		@Bindable var session = session

		MeasurementComposer(
			draft: $session.draft,
			failure: session.failure(from: .composer),
			runPhase: session.runPhase(for: .composer),
			suggestionIndex: service.suggestionIndex,
			maximumProbes: service.maximumProbeLimit,
			onRun: { session.start(from: .composer) },
			onStop: session.stop,
			onRunOnSameProbes: session.probeSourceID == nil ? nil : { session.startOnSameProbes(from: .composer) },
			onDismissFailure: { session.clearFailure(from: .composer) }
		)
	}
}

/// The latest run's results, which redraw with each snapshot, with the run's record once the API accepted it, so it
/// can be tagged and noted while it runs.
private struct LiveResults: View {
	@Environment(MeasurementSession.self) private var session
	@Query private var records: [MeasurementRecord]

	init(runID: UUID) {
		_records = Query(filter: #Predicate { $0.id == runID })
	}

	var body: some View {
		if let run = session.run {
			MeasurementResultsView(
				run: run,
				isRunning: session.isRunning,
				comparisonFailure: session.comparisonFailure,
				pollingFailure: session.pollingFailure,
				record: records.first,
				onRunAgain: { session.rerun(from: .composer) },
				onStop: session.stop
			)
			// A new run starts with its own sort, open rows and chosen target.
			.id(run.id)
		}
	}
}

/// Shown below the composer before the first run of the session: the last few recorded runs, which open in the
/// history or run again from here, or before there are any, one quiet line.
private struct ResultsPlaceholder: View {
	/// Opens a recorded run in the history; `nil` opens the history itself.
	let openRecord: (UUID?) -> Void
	let runAgain: (MeasurementRecord) -> Void

	@Query(.latestRecords(5)) private var recent: [MeasurementRecord]

	var body: some View {
		if recent.isEmpty {
			Text("Results appear here. ⌘↩ to run.")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
		} else {
			SectionCard(title: "Recent measurements") {
				Button("Show All") {
					openRecord(nil)
				}
				.gpGhostButtonStyle()
				.help("Open the history")
			} content: {
				let now = Date.now

				VStack(spacing: 0) {
					ForEach(recent) { record in
						HistoryRow(record: record, now: now) {
							runAgain(record)
						}
						.gpOpensOnActivation {
							openRecord(record.id)
						}
						.gpRowSeparator(isFirst: record.id == recent.first?.id)
					}
				}
				// The rows' own padding stands in for part of the card's.
				.padding(.vertical, -Spacing.small)
			}
		}
	}
}
