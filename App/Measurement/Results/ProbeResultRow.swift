import GlobalpingKit
import SwiftUI

/// One probe in the result table: a disclosure chevron, the location, the headline value and the type's other
/// figures. Ping and the route types chart their packets in a last column, as the globalping.io result table does;
/// DNS has a bar and HTTP a bar split into phases beside the headline value. A row with a result toggles it in full
/// below, on an inset under the columns. A probe without figures says why in one line across their columns; a test
/// still running shows placeholders. In raw mode the row is the probe's raw output instead.
struct ProbeResultRow: View {
	let row: MeasurementRun.ProbeRow
	let columns: ProbeTableColumns
	let scale: ProbeTableScale
	let showsRawOutput: Bool
	let isExpanded: Bool
	var onToggle: () -> Void

	private var type: MeasurementType {
		columns.type
	}

	/// Whether any target has a result to show in detail: tests still running have only their raw output, and an
	/// offline probe has nothing.
	private var isExpandable: Bool {
		row.results.contains { result in
			switch result {
				case .finished, .failed: true
				case .inProgress, .offline, nil: false
			}
		}
	}

	var body: some View {
		if showsRawOutput {
			rawOutput
		} else {
			VStack(alignment: .leading, spacing: 0) {
				Group {
					// A row without a result to show is not a control.
					if isExpandable {
						Button(action: onToggle) {
							summaryLine
						}
						.gpRowButtonStyle()
						.accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
						.accessibilityHint(isExpanded ? "Collapses the details" : "Shows the details")
					} else {
						summaryLine
							.accessibilityElement(children: .combine)
					}
				}
				// Only the line of a row that expands reacts to the pointer. An open row shows its chevron turned and its
				// detail, not a wash.
				.gpRowHover(isEnabled: isExpandable)

				LazyStackReveal(isExpanded: isExpanded && isExpandable) {
					detail
				}
			}
			.padding(.horizontal, -RowMetrics.outset)
			.contextMenu {
				Button("Copy Raw Output", systemImage: "doc.on.doc", action: copyRawOutput)
				Button("Copy Location", systemImage: "mappin", action: copyLocation)
			}
			.accessibilityAction(named: "Copy Raw Output", copyRawOutput)
			.accessibilityAction(named: "Copy Location", copyLocation)
		}
	}

	private func copyRawOutput() {
		ResultText.copy(row.results.compactMap { $0?.rawOutput }.joined(separator: "\n\n"))
	}

	private func copyLocation() {
		ResultText.copy("\(row.probe.location.placeName) · \(row.probe.location.networkName)")
	}

	// MARK: - Summary line

	/// The line the row's button shows. Its rectangle takes the clicks, the context menu's included, so the parts that
	/// show a figure without a tooltip are left out of hit testing: SwiftUI tests the pointer against every view on
	/// screen on each frame of a scroll, and a screen of rows has hundreds.
	private var summaryLine: some View {
		HStack(spacing: 0) {
			Image(systemName: "chevron.right")
				.font(.system(size: 10, weight: .semibold))
				.foregroundStyle(.gpTextTertiary)
				.rotationEffect(.degrees(isExpanded ? 90 : 0))
				.gpAnimation(Motion.reveal, value: isExpanded)
				.frame(width: ProbeTableColumns.chevronWidth, height: ProbeTableColumns.chevronWidth)
				.opacity(isExpandable ? 1 : 0)
				.allowsHitTesting(false)
				.accessibilityHidden(true)

			if columns.isComparison {
				columns.rowLayout {
					ProbeLocationLabel(location: row.probe.location)
						.frame(maxWidth: .infinity, alignment: .leading)
						.allowsHitTesting(false)

					ForEach(columns.values) { column in
						switch column.id {
							case .headline(let target):
								comparisonHeadline(column, result: row.results[target])
							case .difference:
								ComparisonDifference(results: row.results)
									.frame(maxWidth: .infinity, alignment: .trailing)
							default:
								Color.clear
						}
					}
				}
			} else {
				cells(for: row.primary)
			}
		}
		.font(.gpBody)
		.padding(.trailing, RowMetrics.outset)
		.frame(height: ProbeTableColumns.rowHeight)
		.contentShape(.rect)
	}

	/// The cells of a single target: its figures in their columns, or one line across them saying why there are none.
	@ViewBuilder
	private func cells(for result: TestResult?) -> some View {
		let location = ProbeLocationLabel(location: row.probe.location)
			.frame(maxWidth: .infinity, alignment: .leading)
			.allowsHitTesting(false)

		switch result {
			case .finished(let finished):
				columns.rowLayout {
					location
					finishedCells(finished)
				}
				// Each figure with its column's name, which VoiceOver would otherwise leave out.
				.accessibilityElement(children: .ignore)
				.accessibilityLabel("\(row.probe.location.placeName), \(row.probe.location.networkName)")
				.accessibilityValue(spokenFigures(finished))
			case .failed(let rawOutput, let source):
				columns.reasonRowLayout {
					location
					reason(ResultText.failureDescription(source: source, rawOutput: rawOutput), isFailure: true)
						.help(rawOutput)
				}
			case .offline:
				columns.reasonRowLayout {
					location
					reason("Probe offline", isFailure: false)
				}
			case .inProgress, nil:
				columns.rowLayout {
					location

					ForEach(columns.values) { column in
						placeholder(for: column)
					}
				}
				.accessibilityLabel("Waiting for result")
		}
	}

	/// Why a test has no figures, on the leading edge of its cell.
	private func reason(_ text: String, isFailure: Bool) -> some View {
		ProbeResultReason(text: text, isFailure: isFailure)
			.frame(maxWidth: .infinity, alignment: .leading)
	}

	/// A finished test's figures, in the columns the table shows.
	private func finishedCells(_ result: FinishedTestResult) -> some View {
		ForEach(columns.values) { column in
			finishedCell(column, of: result)
		}
	}

	/// A finished test's figure in a column; a column of another type stays empty, so the others keep their place.
	@ViewBuilder
	private func finishedCell(_ column: ProbeTableColumns.Column, of result: FinishedTestResult) -> some View {
		switch ProbeFigure(column.id, of: result) {
			case .headline(let latency):
				// The types charted by packet have their chart in a column of their own, except for a compared target.
				if column.content == .headline {
					headline(latency) {
						headlineChart(of: result, latency: latency)
					}
				} else {
					headlineNumber(latency)
				}
			case .latency(let latency):
				number(latency.latencyText)
			case .percent(let percent):
				number(percent.map(\.formattedPercent) ?? "–", isProblem: (percent ?? 0) > 0)
			case .count(let count):
				number("\(count)")
			case .text(let text, let help):
				self.text(text ?? "–")
					.help(help ?? "")
			case .packets:
				packetGraph(packets(of: result))
			case .dnsAnswers(let dns):
				DnsAnswersText(result: dns)
					.frame(maxWidth: .infinity, alignment: .trailing)
			case .httpStatus(let code, let name):
				HttpStatusLabel(code: code, name: name)
					.frame(maxWidth: .infinity, alignment: .trailing)
			case nil:
				Color.clear
		}
	}

	/// The figures of every value column in words, including those the table has no room for, each after its column's
	/// title without the unit, as `Avg 12.3 ms, Min 10.1 ms`.
	private func spokenFigures(_ result: FinishedTestResult) -> String {
		columns.allValues.compactMap { column in
			ProbeFigure(column.id, of: result)?.text.map { "\(column.unitlessTitle) \($0)" }
		}
		.joined(separator: ", ")
	}

	/// The figures of the value columns the table has no room for, as facts for the detail, so a narrow table loses
	/// none. The answers and the time to first byte are left out, as the detail shows them in full.
	private func hiddenFacts(_ result: TestResult?) -> [DetailFact] {
		guard case .finished(let finished) = result else {
			return []
		}

		return columns.hiddenValues.compactMap { column in
			guard column.id != .answers && column.id != .firstByte else {
				return nil
			}

			return ProbeFigure(column.id, of: finished)?.text.map { DetailFact(column.unitlessTitle, $0) }
		}
	}

	/// The chart beside a headline value: the packets of the types charted by packet, a bar from zero for DNS, and
	/// the phases for HTTP.
	@ViewBuilder
	private func headlineChart(of result: FinishedTestResult, latency: Double?) -> some View {
		switch result {
			case .ping, .traceroute, .mtr:
				packetBars(packets(of: result))
			case .dns:
				valueBar(latency)
			case .http(let http):
				phaseBar(http.timings)
		}
	}

	/// The packets the table charts for a test: every packet of a ping, or those sent to a path's last hop.
	private func packets(of result: FinishedTestResult) -> [Double?] {
		switch result {
			case .ping(let ping): ping.packetRTTs
			case .traceroute(let traceroute): traceroute.routeHops.last?.packetRTTs ?? []
			case .mtr(let mtr): mtr.routeHops.last?.packetRTTs ?? []
			case .dns, .http: []
		}
	}

	/// The headline value, or a dash, with its chart on the table's scale.
	private func headline(_ value: Double?, @ViewBuilder chart: () -> some View) -> some View {
		HStack(spacing: ProbeTableColumns.headlineSpacing) {
			headlineNumber(value)
				.frame(width: ProbeTableColumns.headlineValueWidth, alignment: .trailing)

			chart()
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.allowsHitTesting(false)
	}

	/// The headline value, or a dash, on the trailing edge.
	private func headlineNumber(_ value: Double?) -> some View {
		Text(value.latencyText)
			.font(.gpBodyMedium)
			.monospacedDigit()
			.foregroundStyle(value == nil ? .gpTextTertiary : .gpTextPrimary)
			.lineLimit(1)
			.frame(maxWidth: .infinity, alignment: .trailing)
			.allowsHitTesting(false)
	}

	/// A bar per packet on the table's scale, as on the globalping.io result table.
	private func packetBars(_ packets: [Double?]) -> some View {
		PacketBars(packets: packets, scale: scale.maximum, type: type)
			.opacity(packets.isEmpty ? 0 : 1)
	}

	/// The graph column's packet bars, on its trailing edge.
	private func packetGraph(_ packets: [Double?]) -> some View {
		packetBars(packets)
			.frame(maxWidth: .infinity, alignment: .trailing)
			.allowsHitTesting(false)
	}

	private func phaseBar(_ timings: HttpResult.Timings) -> some View {
		HttpPhaseBar(timings: timings, scale: scale.maximum)
	}

	/// From zero to the value.
	private func valueBar(_ value: Double?) -> some View {
		RangeBar(start: 0, end: scale.share(value), fill: value.map { Color(latency: $0, type: type) } ?? .clear)
			.opacity(value == nil ? 0 : 1)
	}

	/// The headline of one compared target, which has no other column to say why a test has none.
	@ViewBuilder
	private func comparisonHeadline(_ column: ProbeTableColumns.Column, result: TestResult?) -> some View {
		switch result {
			case .finished(let finished):
				finishedCell(column, of: finished)
			case .failed(let rawOutput, let source):
				reason(source.failureText, isFailure: true)
					.help(rawOutput)
			case .offline:
				reason("Offline", isFailure: false)
			case .inProgress, nil:
				placeholder(for: column)
					.accessibilityLabel("Waiting for result")
		}
	}

	/// A still placeholder in the place of a column's value.
	@ViewBuilder
	private func placeholder(for column: ProbeTableColumns.Column) -> some View {
		switch column.content {
			case .headline:
				HStack(spacing: ProbeTableColumns.headlineSpacing) {
					SkeletonBlock()
						.frame(width: ProbeTableColumns.headlineValueWidth, alignment: .trailing)

					SkeletonBlock(width: PacketBars.size.width)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			case .number:
				SkeletonBlock()
					.frame(maxWidth: .infinity, alignment: .trailing)
			case .packetGraph:
				SkeletonBlock(width: PacketBars.size.width)
					.frame(maxWidth: .infinity, alignment: .trailing)
			case .text, .leadingText:
				SkeletonBlock(width: 72)
					.frame(maxWidth: .infinity, alignment: column.content == .text ? .trailing : .leading)
		}
	}

	private func number(_ text: String, isProblem: Bool = false) -> some View {
		HStack(spacing: Spacing.iconGap) {
			if isProblem {
				FailureDot()
			}

			Text(text)
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)
		}
		.frame(maxWidth: .infinity, alignment: .trailing)
		.allowsHitTesting(false)
	}

	private func text(_ text: String) -> some View {
		Text(text)
			.foregroundStyle(.gpTextSecondary)
			.lineLimit(1)
			.truncationMode(.middle)
			.frame(maxWidth: .infinity, alignment: .trailing)
	}

	// MARK: - Detail

	/// The full result of every target on an inset whose content starts under the location and ends with the
	/// columns, with a button that copies the raw output. Compared targets stand side by side where both fit,
	/// otherwise one under the other.
	private var detail: some View {
		Group {
			if columns.isComparison {
				ViewThatFits(in: .horizontal) {
					comparison(isStacked: false)
					comparison(isStacked: true)
				}
			} else {
				ProbeResultDetail(result: row.primary, type: type, extraFacts: hiddenFacts(row.primary)) {
					copyButton
				}
			}
		}
		.padding(Spacing.medium)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard(in: .rect(cornerRadius: CornerRadius.control))
		.padding(.leading, ProbeTableColumns.chevronWidth - Spacing.medium)
		.padding(.trailing, RowMetrics.outset)
		// Clear of the line's hover wash above it, and of the next row below.
		.padding(.top, Spacing.xSmall)
		.padding(.bottom, Spacing.medium)
	}

	/// The compared targets in columns of equal width, or one under the other, with a hairline between them. The copy
	/// button sits in the top trailing corner: on the last target's name, or on the first one's when stacked.
	private func comparison(isStacked: Bool) -> some View {
		let targets = Array(zip(columns.targets, row.results).enumerated())
		let layout = isStacked
			? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xLarge))
			: AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.xLarge))

		return layout {
			ForEach(targets, id: \.offset) { index, item in
				if index > 0 {
					Hairline(.rule, axis: isStacked ? .horizontal : .vertical)
				}

				targetDetail(name: item.0, result: item.1, hasCopyButton: index == (isStacked ? 0 : targets.count - 1))
			}
		}
		// Lets the hairline between the columns reach the bottom of the taller one.
		.fixedSize(horizontal: false, vertical: true)
	}

	/// A compared target's name over its detail, which says why a test failed, as the row has no room for it.
	private func targetDetail(name: String, result: TestResult?, hasCopyButton: Bool) -> some View {
		VStack(alignment: .leading, spacing: Spacing.medium) {
			Text(name)
				.font(.gpBodyMedium)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)
				.truncationMode(.middle)
				.accessibilityAddTraits(.isHeader)
				.frame(maxWidth: .infinity, alignment: .leading)
				// The button hangs over the name's line, so the names of both columns stay level.
				.padding(.trailing, hasCopyButton ? ControlMetrics.height(for: .small) + Spacing.small : 0)
				.overlay(alignment: .trailing) {
					if hasCopyButton {
						copyButton
					}
				}

			ProbeResultDetail(result: result, type: type, extraFacts: hiddenFacts(result), showsReason: true)
		}
		.frame(maxWidth: .infinity, alignment: .topLeading)
	}

	private var copyButton: some View {
		CopyButton(title: "Copy Raw Output", copy: copyRawOutput)
			.gpGhostButtonStyle(iconOnly: true)
			.controlSize(.small)
			.help("Copy this probe’s raw output")
	}

	// MARK: - Raw output

	private var rawOutput: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(spacing: Spacing.medium) {
				ProbeLocationLabel(location: row.probe.location)

				Spacer(minLength: Spacing.medium)

				CopyButton(title: "Copy", copy: copyRawOutput)
					.gpGhostButtonStyle()
					.controlSize(.small)
					.help("Copy this probe’s raw output")
			}

			// Compared targets stand side by side where neither output has to wrap, otherwise one under the other.
			ViewThatFits(in: .horizontal) {
				HStack(alignment: .top, spacing: Spacing.large) {
					targetOutputs
				}

				VStack(alignment: .leading, spacing: Spacing.medium) {
					targetOutputs
				}
			}
		}
		.padding(.vertical, Spacing.medium)
	}

	private var targetOutputs: some View {
		ForEach(Array(zip(columns.targets, row.results).enumerated()), id: \.offset) { _, item in
			VStack(alignment: .leading, spacing: Spacing.xSmall + Spacing.xxSmall) {
				if columns.isComparison {
					Text(item.0)
						.font(.gpColumnHeader)
						.foregroundStyle(.gpTextTertiary)
				}

				RawOutputText(text: item.1?.rawOutput ?? "")
					.padding(.horizontal, Spacing.large)
					.padding(.vertical, Spacing.medium)
					.gpCard(in: .rect(cornerRadius: CornerRadius.control))
			}
			.frame(maxWidth: .infinity, alignment: .topLeading)
		}
	}
}

/// A finished test's figure in one column of the probe table. The cell, its words for VoiceOver and the detail, and
/// a compared target's headline all come from it, so they always agree.
private enum ProbeFigure {
	/// The headline latency, as `ResultSummary` takes it, which the sort, the map and the chart go by too.
	case headline(Double?)
	/// Milliseconds.
	case latency(Double?)
	/// A share in percent, which is a problem above zero.
	case percent(Double?)
	case count(Int)
	/// Text such as an address, with a tooltip.
	case text(String?, help: String? = nil)
	/// The test's packets, which the cell charts.
	case packets
	case dnsAnswers(DnsResult)
	case httpStatus(code: Int, name: String)

	/// `nil` for a column of another type.
	init?(_ column: ProbeTableColumns.Column.ID, of result: FinishedTestResult) {
		switch (result, column) {
			case (_, .headline): self = .headline(ResultSummary(result: .finished(result)).latency)
			case (.ping(let ping), .minRtt): self = .latency(ping.stats.min)
			case (.ping(let ping), .maxRtt): self = .latency(ping.stats.max)
			case (.ping(let ping), .loss): self = .percent(ping.stats.loss)
			case (.traceroute(let traceroute), .hops): self = .count(traceroute.hops.count)
			case (.traceroute(let traceroute), .destination): self = .text(traceroute.resolvedAddress ?? traceroute.resolvedHostname, help: traceroute.resolvedHostname)
			case (.mtr(let mtr), .hops): self = .count(mtr.hops.count)
			case (.mtr(let mtr), .loss): self = .percent(mtr.hops.last?.stats.loss)
			case (.mtr(let mtr), .stDev): self = .latency(mtr.hops.last?.stats.stDev)
			case (.mtr(let mtr), .jitter): self = .latency(mtr.hops.last?.stats.jAvg)
			case (.ping, .graph), (.traceroute, .graph), (.mtr, .graph): self = .packets
			case (.dns(let dns), .resolver): self = .text(dns.finalResponse?.resolver)
			case (.dns(let dns), .answers): self = .dnsAnswers(dns)
			case (.http(let http), .status): self = .httpStatus(code: http.statusCode, name: http.statusCodeName)
			case (.http(let http), .firstByte): self = .latency(http.timings.firstByte.map(Double.init))
			default: return nil
		}
	}

	/// The figure in words with its unit, or `none`; `nil` for the packets, which have none.
	var text: String? {
		switch self {
			case .headline(let latency), .latency(let latency): latency.map { $0.formattedLatency + " ms" } ?? "none"
			case .percent(let percent): percent.map { $0.formattedPercent + " %" } ?? "none"
			case .count(let count): "\(count)"
			case .text(let text, _): text ?? "none"
			case .packets: nil
			case .dnsAnswers(let dns): DnsAnswersText.text(of: dns)
			case .httpStatus(let code, let name): "\(code) \(name)"
		}
	}
}

/// A probe's flag, place and network.
private struct ProbeLocationLabel: View {
	let location: ProbeLocation

	var body: some View {
		HStack(spacing: Spacing.medium - Spacing.xxSmall) {
			Text(location.flag)
				.font(.system(size: 16))
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 1) {
				Text(location.placeName)
					.font(.gpBody)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)

				Text(location.networkName)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
					.lineLimit(1)
			}
		}
		.accessibilityElement(children: .combine)
	}
}

/// The records of a DNS answer, such as `104.16.1.1, 104.16.2.1`, truncating at the end; for a response with an
/// error status or without answers, why beside a red dot.
struct DnsAnswersText: View {
	let result: DnsResult

	/// Why the response counts as a problem by the kit's rule (`ResultSummary.errorStatus`): its response code, or
	/// `No answers` when that is `NOERROR` or missing; `nil` when it doesn't count as one.
	nonisolated static func problem(of result: DnsResult) -> String? {
		problem(of: ResultSummary(result: .finished(.dns(result))))
	}

	/// The same for a result's summary, for places that word results from their summaries, such as the probe map.
	nonisolated static func problem(of summary: ResultSummary) -> String? {
		guard summary.errorStatus == .dns else {
			return nil
		}

		return switch summary.dnsStatus {
			case .some(.name("NOERROR")), nil: "No answers"
			case .some(let status): status.text
		}
	}

	/// What the cell shows, in words.
	nonisolated static func text(of result: DnsResult) -> String {
		problem(of: result) ?? (result.finalResponse?.answers ?? []).map(\.value).joined(separator: ", ")
	}

	var body: some View {
		if let problem = Self.problem(of: result) {
			HStack(spacing: Spacing.small) {
				FailureDot()

				Text(problem)
					.foregroundStyle(.gpTextSecondary)
					.lineLimit(1)
			}
		} else {
			let answers = result.finalResponse?.answers ?? []

			Text(answers.map(\.value).joined(separator: ", "))
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
				.truncationMode(.tail)
				.help(answers.map { "\($0.type) \($0.value)" }.joined(separator: "\n"))
		}
	}
}

/// An HTTP status code in the surrounding font, beside a red dot from 400.
private struct HttpStatusLabel: View {
	let code: Int
	let name: String

	var body: some View {
		HStack(spacing: Spacing.iconGap) {
			if code >= 400 {
				FailureDot()
			}

			Text(code, format: .number.grouping(.never))
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)
		}
		.help(name)
	}
}

/// How much slower the second target was than the first at this probe.
private struct ComparisonDifference: View {
	let results: [TestResult?]

	var body: some View {
		let latencies = results.map { $0.flatMap { ResultSummary(result: $0).latency } }

		if latencies.count == 2, let first = latencies[0], let second = latencies[1] {
			let difference = second - first

			Text(difference.formattedSignedLatency)
				.monospacedDigit()
				.foregroundStyle(abs(difference) < 1 ? .gpTextTertiary : .gpTextPrimary)
				.help(difference >= 0 ? "The second target was slower at this probe" : "The second target was faster at this probe")
		} else {
			Text("–")
				.foregroundStyle(.gpTextTertiary)
		}
	}
}

/// Raw probe output in monospaced, selectable text as wide as its container; lines too long for it wrap. It draws
/// no surface: raw mode puts it on an inset, and a row's detail is one already.
struct RawOutputText: View {
	let text: String

	var body: some View {
		Text(text.isEmpty ? " " : text)
			.font(.gpRawOutput)
			.foregroundStyle(.gpTextPrimary)
			.textSelection(.enabled)
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxWidth: .infinity, alignment: .leading)
	}
}

/// Why a test has no figures, on one line: beside a red dot for a failure, a grey one otherwise.
struct ProbeResultReason: View {
	let text: String
	let isFailure: Bool

	var body: some View {
		HStack(spacing: Spacing.small) {
			if isFailure {
				FailureDot()
			} else {
				OfflineDot()
			}

			Text(text)
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
		}
	}
}
