import GlobalpingKit
import SwiftUI

/// The top of a run's results: the target, or the compared targets, with the run's status in a chip and its
/// actions; a line with the type, where from, how many probes and when; for a finished comparison, which target
/// was faster; and what the user added to the run, its tags and note.
struct ResultHeader<Actions: View, Annotations: View>: View {
	let run: MeasurementRun
	let isRunning: Bool
	/// Whether the run is kept whatever the history's retention, which a pin after the title shows.
	var isPinned = false
	/// What can be done with the results, as styled buttons. `isCompact` asks for icons without titles, when the
	/// titled buttons would not leave room for the targets.
	@ViewBuilder var actions: (_ isCompact: Bool) -> Actions
	/// The recorded run's tags and note, on the last line.
	@ViewBuilder var annotations: Annotations

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			ViewThatFits(in: .horizontal) {
				titleRow(isCompact: false)
				titleRow(isCompact: true)
			}

			Text(details)
				.font(.gpBody)
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)

			if let verdict = ComparisonVerdict(run: run) {
				Text(verdict.text)
					.font(.gpBody)
					.monospacedDigit()
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)
					.gpRevealTransition()
			}

			annotations
				.padding(.top, Spacing.xxSmall)
		}
	}

	private func titleRow(isCompact: Bool) -> some View {
		HStack(spacing: Spacing.medium) {
			title
				// The compact row is the last resort, where a long title truncates.
				.fixedSize(horizontal: !isCompact, vertical: false)

			if isPinned {
				Image(systemName: "pin.fill")
					.font(.system(size: 11))
					.foregroundStyle(.gpBrand)
					.padding(.leading, -Spacing.xSmall)
					.help("Pinned: kept whatever the history’s retention")
					.accessibilityLabel("Pinned")
			}

			let status = RunStatus(run: run, isRunning: isRunning)
			StatusChip(status.title, kind: status.kind)

			Spacer(minLength: Spacing.medium)

			HStack(spacing: Spacing.small) {
				actions(isCompact)
			}
			.fixedSize()
		}
		.frame(height: ControlMetrics.height(for: .regular))
	}

	private var title: some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
			ForEach(Array(run.targets.enumerated()), id: \.offset) { index, target in
				if index > 0 {
					Text("vs")
						.font(.system(size: 15))
						.foregroundStyle(.gpTextTertiary)
				}

				Text(target.target)
					.font(.gpResultTitle)
					.foregroundStyle(.gpTextPrimary)
					.textSelection(.enabled)
			}
		}
		.lineLimit(1)
		.truncationMode(.middle)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}

	/// `Ping · From Europe and North America · 12 probes · 13:23:51`.
	private var details: String {
		let locations = run.locations.map(LocationMatching.label(for:))
		let from = locations.isEmpty ? "On the same probes as the previous run" : "From \(ListFormatter.localizedString(byJoining: locations))"
		let time = run.startedAt.formatted(date: .omitted, time: .standard)

		return [run.typeTitle, from, run.probesCountText, time].compactMap(\.self).joined(separator: " · ")
	}
}

extension MeasurementRun {
	/// The run's type as its results name it: `DNS trace` for a DNS lookup that traces the delegation path.
	var typeTitle: String {
		targets[0].request.options.isDnsTrace ? "DNS trace" : type.title
	}

	/// `12 probes`, once the API has said how many.
	var probesCountText: String? {
		probesCount.map { $0 == 1 ? "1 probe" : "\($0) probes" }
	}
}

/// What went wrong with a run after it started, each as a banner's content: the comparison target could not be
/// measured, or the results stopped updating. The full results and the menu bar's card show them, and VoiceOver
/// reads them out, in the same words.
struct RunProblems {
	var comparison: FailureBanner.Content?
	var polling: FailureBanner.Content?

	init(comparisonFailure: RunFailure?, pollingFailure: RunFailure?) {
		comparison = comparisonFailure.map { FailureBanner.Content(RunFailure.comparisonTitle, standalone: $0) }
		polling = pollingFailure.map { FailureBanner.Content(RunFailure.pollingTitle, standalone: $0) }
	}

	/// Those there are, in the order they show.
	var all: [FailureBanner.Content] {
		[comparison, polling].compactMap(\.self)
	}
}

extension View {
	/// Tells VoiceOver how a run went once it stops running, and when part of it fails. A run whose polling failed
	/// stops with it, and only the failure is read out.
	func gpAnnouncesRun(_ run: MeasurementRun, isRunning: Bool, comparisonFailure: RunFailure?, pollingFailure: RunFailure?) -> some View {
		let problems = RunProblems(comparisonFailure: comparisonFailure, pollingFailure: pollingFailure)

		return self
			.onChange(of: isRunning) { wasRunning, isRunning in
				if wasRunning && !isRunning && pollingFailure == nil {
					RunStatus.announceEnd(of: run)
				}
			}
			.gpAnnouncesFailure(problems.comparison)
			.gpAnnouncesFailure(problems.polling)
	}
}

/// How a run went, from its results: in progress while they come in; finished, noting failed probes; every probe
/// failed or offline; or stopped early, when it was stopped or polling failed before the end.
enum RunStatus {
	case inProgress(completed: Int, total: Int?)
	case finished
	case partlyFailed(succeeded: Int, total: Int)
	case allFailed
	case allOffline
	case stoppedEarly

	init(run: MeasurementRun, isRunning: Bool) {
		let rows = run.probeRows

		guard run.isFinished else {
			// A probe counts once any target has its result, which is when its row starts to show figures.
			let completed = rows.count { row in row.results.contains { $0.map { $0.status != .inProgress } ?? false } }
			self = isRunning ? .inProgress(completed: completed, total: run.probesCount) : .stoppedEarly

			return
		}

		let statuses = rows.flatMap { $0.results.compactMap { $0?.status } }
		let succeeded = rows.count { row in row.results.allSatisfy { $0?.status == .finished } }

		if statuses.isEmpty || succeeded == rows.count {
			self = .finished
		} else if statuses.contains(.finished) {
			self = .partlyFailed(succeeded: succeeded, total: rows.count)
		} else if statuses.allSatisfy({ $0 == .offline }) {
			self = .allOffline
		} else {
			self = .allFailed
		}
	}

	var title: String {
		switch self {
			case .inProgress(let completed, let total?): "\(completed) of \(total) \(total == 1 ? "probe" : "probes")"
			case .inProgress(_, nil): "Starting"
			case .finished: "Finished"
			case .partlyFailed(let succeeded, let total): "\(succeeded) of \(total) succeeded"
			case .allFailed: "All probes failed"
			case .allOffline: "All probes offline"
			case .stoppedEarly: "Stopped early"
		}
	}

	/// Tells VoiceOver how a run went, once it no longer runs.
	static func announceEnd(of run: MeasurementRun) {
		AccessibilityNotification.Announcement("Measurement: \(RunStatus(run: run, isRunning: false).title)").post()
	}

	var kind: StatusChip.Kind {
		switch self {
			case .inProgress: .live
			case .finished: .done
			case .partlyFailed, .allFailed, .allOffline, .stoppedEarly: .problem
		}
	}
}

/// Which of two compared targets was faster, once both have finished: on how many of the probes that measured
/// both, and by how much at the median of those probes' differences. The size is how much slower the other target was
/// than the faster one at each probe, unsigned and worded as "faster", so it never contradicts the win count: the
/// probe table's Difference column signs the same differences as the second target minus the first. A median that
/// shows as zero, when most probes are ties, is left out.
private struct ComparisonVerdict {
	let text: String

	init?(run: MeasurementRun) {
		guard run.isComparison, run.isFinished else {
			return nil
		}

		// How much slower the second target was than the first at each probe that measured both.
		let differences = run.probeRows.compactMap { row -> Double? in
			let latencies = row.results.map { $0.flatMap { ResultSummary(result: $0).latency } }

			guard latencies.count == 2, let first = latencies[0], let second = latencies[1] else {
				return nil
			}

			return second - first
		}

		guard !differences.isEmpty else {
			return nil
		}

		let firstWins = differences.count { $0 > 0 }
		let secondWins = differences.count { $0 < 0 }
		let probes = differences.count == 1 ? "1 probe" : "\(differences.count) probes"

		guard firstWins != secondWins else {
			text = "Neither target is faster on most of the \(probes)"
			return
		}

		let winner = firstWins > secondWins ? 0 : 1
		let verdict = "\(run.targets[winner].target) is faster on \(max(firstWins, secondWins)) of \(probes)"
		// Not negative: the winner was faster at more probes than it was slower, so at least half of these are not
		// negative. `differences` is not empty, so there is a median. `0 - $0` keeps a tie at zero, where `-$0` would
		// make it −0, which formats with a sign.
		let margin = ResultStatistics.median(ofSorted: differences.map { winner == 0 ? $0 : 0 - $0 }.sorted())!

		text = margin.formattedLatency == 0.0.formattedLatency ? verdict : "\(verdict) · median \(margin.formattedLatency) ms faster"
	}
}
