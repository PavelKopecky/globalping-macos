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
			.gpOpeningArrival(.pageHeader)

			ComposerSection()
				.gpOpeningArrival(.firstCard)
				// Lets the location suggestions open over the results.
				.zIndex(1)
				.padding(.bottom, Spacing.section)

			// The first run's results take the placeholder's place.
			Group {
				if let runID = session.runID {
					LiveResults(runID: runID)
				} else {
					ResultsPlaceholder(openRecord: openRecord) { session.rerun($0, onSameProbes: $1, from: .composer) }
				}
			}
			.gpReplacementTransition()
			.gpOpeningArrival(.secondCard)
		}
		// For the whole page, so the composer card and the results below it move together.
		.gpAnimation(Motion.reveal, value: session.failure(from: .composer))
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
		// Takes the page's transition itself, so a run replacing the one shown swaps in at once rather than with it:
		// animating every figure, chart and row of the old results into the new ones would drop frames for nothing.
		VStack(spacing: 0) {
			if let run = session.run {
				MeasurementResultsView(
					run: run,
					isRunning: session.isRunning,
					comparisonFailure: session.comparisonFailure,
					pollingFailure: session.pollingFailure,
					record: records.first,
					onStop: session.stop
				)
				// A new run starts with its own sort, open rows and chosen target.
				.id(run.id)
			}
		}
	}
}

/// Shown below the composer before the first run of the session: the last few recorded runs, which open in the
/// history or run again from here, or before there are any, one quiet line.
private struct ResultsPlaceholder: View {
	/// Opens a recorded run in the history; `nil` opens the history itself.
	let openRecord: (UUID?) -> Void
	let runAgain: (MeasurementRecord, _ onSameProbes: Bool) -> Void

	private static let recentCount = 5

	@Environment(MeasurementSession.self) private var session
	/// One more than it shows, so it can leave out the run that replaces it, whose record arrives while it fades out,
	/// and still show the same runs until it has gone.
	@Query(.latestRecords(Self.recentCount + 1)) private var latest: [MeasurementRecord]

	var body: some View {
		let recent = Array(latest.lazy.filter { $0.id != session.runID }.prefix(Self.recentCount))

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
					ForEach(Array(recent.enumerated()), id: \.element.id) { index, record in
						HistoryRow(record: record, now: now) {
							runAgain(record, $0)
						}
						.gpOpensOnActivation {
							openRecord(record.id)
						}
						.gpRowSeparator(isFirst: index == 0)
						.gpOpeningArrival(.row(index))
					}
				}
				// The rows' own padding stands in for part of the card's.
				.padding(.vertical, -Spacing.small)
			}
		}
	}
}
