import GlobalpingKit
import SwiftUI

/// A DNS result's sections: the answers, or with tracing every step of the delegation path from the root servers,
/// their answers in columns of the same widths. The table row shows the resolver and the query time.
struct DnsResultDetail: View {
	let result: DnsResult

	/// The response code of the answering response, when the response counts as a problem by the kit's rule
	/// (`ResultSummary.errorStatus`): the code isn't `NOERROR`, or the response has no answers.
	static func facts(of result: DnsResult) -> [DetailFact] {
		let summary = ResultSummary(result: .finished(.dns(result)))

		guard summary.errorStatus == .dns, let status = summary.dnsStatus else {
			return []
		}

		return [DetailFact("Status", status.text, isProblem: true)]
	}

	var body: some View {
		switch result {
			case .simple(let response, _):
				DnsAnswerTable(answers: response.answers)
			case .trace(let hops, _):
				let answers = hops.flatMap(\.answers)

				ForEach(Array(hops.enumerated()), id: \.offset) { index, hop in
					step(hop, number: index + 1, sizing: answers)
				}
		}
	}

	private func step(_ response: DnsResponse, number: Int, sizing: [DnsAnswer]) -> some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
				Text("Step \(number)")
					.font(.gpColumnHeader)
					.foregroundStyle(.gpTextTertiary)
					.accessibilityAddTraits(.isHeader)

				Text("\(response.resolver) · \(response.timings.total.formattedLatency) ms")
					.font(.gpBody)
					.monospacedDigit()
					.foregroundStyle(.gpTextSecondary)
					.lineLimit(1)
					.truncationMode(.middle)
					.textSelection(.enabled)
			}

			DnsAnswerTable(answers: response.answers, sizing: sizing)
		}
	}
}

/// DNS answers: name, type, TTL and value under a hairline, as wide as their container. Names and types are never
/// truncated; the value takes the remaining width and a long one wraps. Tables that
/// are given the same `sizing` answers, such as the steps of a trace with the answers of all steps, get name, type
/// and TTL columns of the same widths.
private struct DnsAnswerTable: View {
	let answers: [DnsAnswer]
	var sizing: [DnsAnswer] = []

	private static let rowSpacing: CGFloat = 6

	var body: some View {
		if answers.isEmpty {
			Text("No answers")
				.font(.gpBody)
				.foregroundStyle(.gpTextTertiary)
		} else {
			Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.xLarge, verticalSpacing: Self.rowSpacing) {
				if !sizing.isEmpty {
					// A row without height that is as wide, column by column, as the widest of the sizing answers.
					GridRow {
						sizer(sizing.map(\.name))
						sizer(sizing.map(\.type), weight: .medium)
						sizer(sizing.map { Self.ttlText($0.ttl) })
						Color.clear
							.frame(height: 0)
					}
					.padding(.bottom, -Self.rowSpacing)
					.accessibilityHidden(true)
				}

				GridRow {
					header("Name")
					header("Type")
					header("TTL").gridColumnAlignment(.trailing)
					header("Value")
				}

				Hairline(.rule)
					.gridCellUnsizedAxes(.horizontal)

				ForEach(Array(answers.enumerated()), id: \.offset) { _, answer in
					GridRow {
						Text(answer.name)
							.fixedSize()
						Text(answer.type)
							.fontWeight(.medium)
							.fixedSize()
						Text(Self.ttlText(answer.ttl))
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
			.textSelection(.enabled)
		}
	}

	private static func ttlText(_ ttl: Int) -> String {
		Duration.seconds(ttl).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
	}

	private func sizer(_ texts: [String], weight: Font.Weight = .regular) -> some View {
		ZStack {
			ForEach(Array(Set(texts)), id: \.self) { text in
				Text(text)
					.font(.gpBody.weight(weight))
					.monospacedDigit()
					.fixedSize()
			}
		}
		.frame(height: 0)
		.hidden()
	}

	private func header(_ title: String) -> some View {
		Text(title)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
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
