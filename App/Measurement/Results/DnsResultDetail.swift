import GlobalpingKit
import SwiftUI

/// A DNS result's section: the answers, or with tracing every step of the delegation path from the root servers with
/// its answers, in one table. The table row shows the answers, the query time and the resolver.
struct DnsResultDetail: View {
	let result: DnsResult

	/// The response code of the answering response, with a red dot when the response counts as a problem by the kit's
	/// rule (`ResultSummary.errorStatus`): the code isn't `NOERROR`, or the response has no answers.
	static func facts(of result: DnsResult) -> [DetailFact] {
		let summary = ResultSummary(result: .finished(.dns(result)))

		guard let status = summary.dnsStatus else {
			return []
		}

		return [DetailFact("Status", status.text, isProblem: summary.errorStatus == .dns)]
	}

	var body: some View {
		switch result {
			case .simple(let response, _):
				DnsAnswerTable(answers: response.answers)
			case .trace(let hops, _):
				DnsTraceTable(steps: hops)
		}
	}
}

/// DNS answers: name, type, TTL and value under a hairline, as wide as their container.
private struct DnsAnswerTable: View {
	let answers: [DnsAnswer]

	var body: some View {
		if answers.isEmpty {
			Text("No answers")
				.font(.gpBody)
				.foregroundStyle(.gpTextTertiary)
		} else {
			Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.xLarge, verticalSpacing: DnsAnswerRow.spacing) {
				DnsAnswerHeader()

				ForEach(Array(answers.enumerated()), id: \.offset) { _, answer in
					DnsAnswerRow(answer: answer)
				}
			}
			.textSelection(.enabled)
		}
	}
}

/// The steps of a traced query in one table, so their columns line up: the column headers once, then each step's
/// resolver, query time and status on a row across the table, followed by its answers.
private struct DnsTraceTable: View {
	let steps: [DnsResponse]

	var body: some View {
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.xLarge, verticalSpacing: DnsAnswerRow.spacing) {
			if steps.contains(where: { !$0.answers.isEmpty }) {
				DnsAnswerHeader()
			}

			ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
				stepRow(step, number: index + 1)
					.padding(.top, index > 0 ? Spacing.medium - DnsAnswerRow.spacing : 0)

				if step.answers.isEmpty {
					Text("No answers in this response")
						.font(.gpBody)
						.foregroundStyle(.gpTextTertiary)
						.gridCellUnsizedAxes(.horizontal)
				} else {
					ForEach(Array(step.answers.enumerated()), id: \.offset) { _, answer in
						DnsAnswerRow(answer: answer)
					}
				}
			}
		}
		.textSelection(.enabled)
	}

	/// The step's number, then the server that answered, its query time and its status: `Step 2  a.root-servers.net ·
	/// 12 ms · NOERROR`. It spans the table without widening its columns.
	private func stepRow(_ step: DnsResponse, number: Int) -> some View {
		let status = ResultSummary.DnsStatus(response: step)
		let details = [step.resolver, "\(step.timings.total.formattedLatency) ms", status?.text].compactMap(\.self)

		return HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
			Text("Step \(number)")
				.font(.gpBodySemibold)
				.foregroundStyle(.gpTextPrimary)

			Text(details.joined(separator: " · "))
				.font(.gpCaption)
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
				.truncationMode(.middle)
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
		.gridCellUnsizedAxes(.horizontal)
	}
}

/// The column headers of DNS answers over a hairline.
private struct DnsAnswerHeader: View {
	var body: some View {
		GridRow {
			header("Name")
			header("Type")
			header("TTL").gridColumnAlignment(.trailing)
			header("Value")
		}

		Hairline(.rule)
			.gridCellUnsizedAxes(.horizontal)
	}

	private func header(_ title: String) -> some View {
		Text(title)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
	}
}

/// A DNS answer in a grid row. Names and types are never truncated; the value takes the remaining width and a long
/// one wraps.
private struct DnsAnswerRow: View {
	let answer: DnsAnswer

	/// Between the rows of DNS answers.
	static let spacing: CGFloat = 6

	var body: some View {
		GridRow {
			Text(answer.name)
				.fixedSize()
			Text(answer.type)
				.fontWeight(.medium)
				.fixedSize()
			Text(Duration.seconds(answer.ttl).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)))
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.fixedSize()
				.help("\(answer.ttl) seconds")
			Text(answer.value)
				.lineLimit(3)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.font(.gpBody)
		.foregroundStyle(.gpTextPrimary)
	}
}

extension ResultSummary.DnsStatus {
	/// The response code by name, such as `NXDOMAIN`, or `Code 5` without one.
	var text: String {
		switch self {
			case .name(let name): name
			case .code(let code): "Code \(code)"
		}
	}
}
