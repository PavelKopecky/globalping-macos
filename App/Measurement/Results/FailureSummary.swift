import GlobalpingKit
import SwiftUI

/// Why a finished run has no figures: every test failed, with the reasons and how many share each, or every probe
/// was offline.
struct FailureSummary {
	struct Reason: Identifiable {
		let text: String
		/// How many tests failed for this reason: one per probe, or per probe and target when comparing.
		let count: Int

		var id: String { text }
	}

	let title: String
	let message: String?
	/// The most common reason first.
	let reasons: [Reason]
	/// What a reason's count counts: probes, or the results of a comparison, where every probe has one per target.
	let countNoun: (singular: String, plural: String)

	/// `nil` unless every test reported so far has ended and none finished. Reasons with the same count keep the order
	/// of the probes, whatever order the table sorts them in.
	init?(run: MeasurementRun) {
		let rows = run.probeRows
		let results = rows.flatMap { $0.results.compactMap(\.self) }

		guard !results.isEmpty, results.allSatisfy({ $0.status == .failed || $0.status == .offline }) else {
			return nil
		}

		var counts: [String: Int] = [:]
		var order: [String] = []

		for case .failed(let rawOutput, let source) in results {
			let text = ResultText.failureDescription(source: source, rawOutput: rawOutput)

			if counts[text] == nil {
				order.append(text)
			}

			counts[text, default: 0] += 1
		}

		let offlineCount = rows.count { row in row.results.contains { $0?.status == .offline } }

		if order.isEmpty {
			title = "All probes are offline"
			message = "These probes went offline since the previous run. Run a new measurement to pick probes that are online now."
		} else {
			title = run.isComparison ? "Every test failed" : "Every probe failed"
			message = offlineCount > 0 ? "\(offlineCount) \(offlineCount == 1 ? "probe was" : "probes were") offline." : nil
		}

		reasons = order
			.map { Reason(text: $0, count: counts[$0] ?? 0) }
			.sorted { $0.count > $1.count }
		countNoun = run.isComparison ? ("result", "results") : ("probe", "probes")
	}
}

/// The card that stands in for the figures and the overview of a run in which no probe finished.
struct FailureSummaryCard: View {
	let summary: FailureSummary

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.medium) {
			HStack(spacing: Spacing.small) {
				Image(systemName: "exclamationmark.circle.fill")
					.font(.system(size: 14))
					.foregroundStyle(.gpFailure)
					.accessibilityHidden(true)

				Text(summary.title)
					.font(.gpCardTitle)
					.foregroundStyle(.gpTextPrimary)
			}

			if let message = summary.message {
				Text(message)
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}

			if !summary.reasons.isEmpty {
				VStack(alignment: .leading, spacing: Spacing.small) {
					ForEach(summary.reasons) { reason in
						HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
							Text(reason.text)
								.foregroundStyle(.gpTextPrimary)
								.fixedSize(horizontal: false, vertical: true)
								.textSelection(.enabled)

							Text("· \(reason.count) \(reason.count == 1 ? summary.countNoun.singular : summary.countNoun.plural)")
								.foregroundStyle(.gpTextTertiary)
								.fixedSize()
						}
						.font(.gpBody)
					}
				}
			}
		}
		.padding(Spacing.card)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
	}
}
