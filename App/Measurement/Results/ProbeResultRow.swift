import GlobalpingKit
import SwiftUI

/// One probe in the result table: a disclosure chevron, the location and the type's figures, as `ProbeTableColumns`
/// lays them out. Ping and the route types chart their packets in a last column, as the globalping.io result table
/// does; DNS has a bar and HTTP a bar split into phases beside the headline value. A row with a result toggles it in
/// full below, the line and its detail on one fill. A probe without figures says why in one line across their columns; a test
/// still running shows placeholders. In raw mode the row is the probe's raw output instead.
struct ProbeResultRow: View {
	let row: MeasurementRun.ProbeRow
	let columns: ProbeTableColumns
	let scale: ProbeTableScale
	let showsRawOutput: Bool
	/// Whether the row shows its detail, which only a row with one in table mode does.
	let isExpanded: Bool
	var onToggle: () -> Void

	private var type: MeasurementType {
		columns.type
	}

	private var isExpandable: Bool {
		row.hasDetail
	}

	/// Clear card between an open row's fill and the next row, so two open rows stay apart.
	nonisolated static let openRowGap = Spacing.small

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

				LazyStackReveal(isExpanded: isExpanded) {
					detail
				}
			}
			// The line and its detail read as one group while open.
			.background {
				OpenRowFill(isOpen: isExpanded)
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
	/// show a figure without a tooltip, such as the packet bars, are left out of hit testing: SwiftUI tests the pointer
	/// against every view on screen on each frame of a scroll, and a screen of rows has hundreds. Those with one, such
	/// as an HTTP request's phases, stay in so that it shows.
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
		let figure = ProbeFigure(column.id, of: result)

		switch figure {
			case .headline(let latency):
				// The types charted by packet have their chart in a column of their own, except for a compared target.
				if column.content == .headline {
					// A compared target has no column for its status, so its headline says when it counts as a problem.
					headline(latency, isProblem: columns.isComparison && ResultSummary(result: .finished(result)).errorStatus != nil) {
						headlineChart(of: result, latency: latency)
					}
				} else {
					headlineNumber(latency)
				}
			case .latency(let latency):
				number(latency.latencyText)
			case .percent(let percent):
				number(percent.map(\.formattedPercent) ?? "–", isProblem: figure?.isProblem == true)
			case .count(let count):
				number("\(count)")
			case .text(let text):
				self.text(text ?? "–")
			case .address(let address, let hostname):
				ProbeAddressText(address: address, hostname: hostname)
					.frame(maxWidth: .infinity, alignment: .trailing)
			case .size(let size):
				number(size?.text ?? "–")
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

	/// The figures of `columns` as facts for the detail: those the table has no room for, so a narrow table loses
	/// none, or a compared target's, which the comparison has no columns for. Those the detail shows in full anyway
	/// are left out.
	private func facts(_ result: TestResult?, of columns: [ProbeTableColumns.Column]) -> [DetailFact] {
		guard case .finished(let finished) = result else {
			return []
		}

		return columns.compactMap { column in
			guard !column.isInDetail, let figure = ProbeFigure(column.id, of: finished) else {
				return nil
			}

			return figure.text.map { DetailFact(column.unitlessTitle, $0, isProblem: figure.isProblem) }
		}
	}

	/// A compared target's figures, from the columns of a table of it alone.
	private var targetFactColumns: [ProbeTableColumns.Column] {
		columns.targetValues.filter { if case .headline = $0.id { false } else { true } }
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
	private func headline(_ value: Double?, isProblem: Bool = false, @ViewBuilder chart: () -> some View) -> some View {
		HStack(spacing: ProbeTableColumns.headlineSpacing) {
			HStack(spacing: Spacing.iconGap) {
				if isProblem {
					FailureDot()
				}

				headlineNumber(value)
			}
			.frame(width: ProbeTableColumns.headlineValueWidth, alignment: .trailing)
			.allowsHitTesting(false)

			chart()
		}
		.frame(maxWidth: .infinity, alignment: .leading)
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
			.allowsHitTesting(false)
	}

	/// The graph column's packet bars, on its trailing edge.
	private func packetGraph(_ packets: [Double?]) -> some View {
		packetBars(packets)
			.frame(maxWidth: .infinity, alignment: .trailing)
	}

	private func phaseBar(_ timings: HttpResult.Timings) -> some View {
		HttpPhaseBar(timings: timings, scale: scale.maximum)
	}

	/// From zero to the value.
	private func valueBar(_ value: Double?) -> some View {
		RangeBar(start: 0, end: scale.share(value), fill: value.map { Color(latency: $0, type: type) } ?? .clear)
			.opacity(value == nil ? 0 : 1)
			.allowsHitTesting(false)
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
			// An address column is as narrow as its title until an address arrives.
			case .number, .address:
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

	/// The full result of every target under a hairline across the columns, starting under the location and ending
	/// with the columns, then a button that copies the raw output. Compared targets stand side by side where both
	/// fit, otherwise one under the other. The row's fill is behind it.
	private var detail: some View {
		VStack(alignment: .leading, spacing: Spacing.large) {
			Hairline(.row)

			if columns.isComparison {
				ViewThatFits(in: .horizontal) {
					comparison(isStacked: false)
					comparison(isStacked: true)
				}
			} else {
				ProbeResultDetail(result: row.primary, type: type, extraFacts: facts(row.primary, of: columns.hiddenValues))
			}

			CopyButton(title: "Copy Raw Output", copy: copyRawOutput)
				.gpGhostButtonStyle()
				.controlSize(.small)
				.help("Copy this probe’s raw output")
				// Its icon on the content's edge.
				.padding(.leading, -Spacing.small)
		}
		.padding(.leading, ProbeTableColumns.chevronWidth)
		.padding(.trailing, RowMetrics.outset)
		.padding(.bottom, Spacing.medium)
		// Inside the reveal, so the gap opens and closes with the detail.
		.padding(.bottom, Self.openRowGap)
	}

	/// The compared targets in columns of equal width, or one under the other, with a hairline between them.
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

				targetDetail(name: item.0, result: item.1)
			}
		}
		// Lets the hairline between the columns reach the bottom of the taller one.
		.fixedSize(horizontal: false, vertical: true)
	}

	/// A compared target's name over its detail, which has the figures and the reason of a failure that the row has
	/// no columns for.
	private func targetDetail(name: String, result: TestResult?) -> some View {
		VStack(alignment: .leading, spacing: Spacing.medium) {
			Text(name)
				.font(.gpCardTitle)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)
				.truncationMode(.middle)
				.accessibilityAddTraits(.isHeader)

			ProbeResultDetail(result: result, type: type, extraFacts: facts(result, of: targetFactColumns), showsReason: true)
		}
		.frame(maxWidth: .infinity, alignment: .topLeading)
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
	case text(String?)
	/// The address the target resolved to, with its hostname.
	case address(String?, hostname: String?)
	/// An HTTP response's size, by the table's mode.
	case size(HttpSize?)
	/// The test's packets, which the cell charts.
	case packets
	case dnsAnswers(DnsResult)
	case httpStatus(code: Int, name: String)

	/// `nil` for a column of another type.
	init?(_ column: ProbeTableColumns.Column.ID, of result: FinishedTestResult) {
		switch (result, column) {
			case (_, .headline): self = .headline(ResultSummary(result: .finished(result)).latency)
			case (.ping, .lastRtt): self = .latency(ResultSummary(result: .finished(result)).lastPacketRtt)
			case (.ping(let ping), .minRtt): self = .latency(ping.stats.min)
			case (.ping(let ping), .maxRtt): self = .latency(ping.stats.max)
			case (.ping(let ping), .loss): self = .percent(ping.stats.loss)
			case (.traceroute(let traceroute), .hops): self = .count(traceroute.hops.count)
			case (.ping(let ping), .address): self = .address(ping.resolvedAddress, hostname: ping.resolvedHostname)
			case (.traceroute(let traceroute), .address): self = .address(traceroute.resolvedAddress, hostname: traceroute.resolvedHostname)
			case (.mtr(let mtr), .address): self = .address(mtr.resolvedAddress, hostname: mtr.resolvedHostname)
			case (.http(let http), .address): self = .address(http.resolvedAddress, hostname: nil)
			case (.mtr(let mtr), .hops): self = .count(mtr.hops.count)
			case (.traceroute(let traceroute), .lastRtt): self = .latency(traceroute.hops.last?.timings.last?.rtt)
			case (.traceroute(let traceroute), .minRtt): self = .latency(traceroute.hops.last?.timings.map(\.rtt).min())
			case (.traceroute(let traceroute), .maxRtt): self = .latency(traceroute.hops.last?.timings.map(\.rtt).max())
			case (.mtr(let mtr), .lastRtt): self = .latency(mtr.hops.last?.timings.last?.rtt)
			case (.mtr(let mtr), .minRtt): self = .latency(mtr.hops.last?.stats.min)
			case (.mtr(let mtr), .maxRtt): self = .latency(mtr.hops.last?.stats.max)
			case (.ping, .graph), (.traceroute, .graph), (.mtr, .graph): self = .packets
			case (.dns(let dns), .resolver): self = .text(dns.finalResponse?.resolver)
			case (.dns(let dns), .answers): self = .dnsAnswers(dns)
			case (.http(let http), .status): self = .httpStatus(code: http.statusCode, name: http.statusCodeName)
			case (.http(let http), .size(let mode)): self = .size(http.size(in: mode))
			default: return nil
		}
	}

	/// Whether the figure counts as a problem, as its cell marks with a red dot.
	var isProblem: Bool {
		switch self {
			case .percent(let percent): (percent ?? 0) > 0
			case .dnsAnswers(let dns): DnsAnswersText.problem(of: dns) != nil
			case .httpStatus(let code, _): code >= 400
			default: false
		}
	}

	/// The figure in words with its unit, or `none`; `nil` for the packets, which have none.
	var text: String? {
		switch self {
			case .headline(let latency), .latency(let latency): latency.map { $0.formattedLatency + " ms" } ?? "none"
			case .percent(let percent): percent.map { $0.formattedPercent + " %" } ?? "none"
			case .count(let count): "\(count)"
			case .text(let text): text ?? "none"
			case .address(let address, _): address ?? "none"
			case .size(let size): size?.text ?? "none"
			case .packets: nil
			case .dnsAnswers(let dns): DnsAnswersText.text(of: dns)
			case .httpStatus(let code, let name): "\(code) \(name)"
		}
	}
}

/// A probe's flag, place and network.
private struct ProbeLocationLabel: View {
	let location: ProbeLocation

	@Environment(\.gpProbeSearch) private var search

	var body: some View {
		HStack(spacing: Spacing.medium - Spacing.xxSmall) {
			// It keeps its width: a long place name truncates rather than squeezing it away.
			Text(location.flag)
				.font(.system(size: 16))
				.fixedSize()
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 1) {
				Text(search.highlighting(location.placeName))
					.font(.gpBody)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)

				Text(search.highlighting(location.networkName))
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

/// Raw probe output in monospaced, selectable text as wide as its container; lines too long for it wrap. The words of
/// the probe table's search are marked. It draws no surface: raw mode puts it on an inset, and a row's detail is on
/// the open row's fill.
struct RawOutputText: View {
	let text: String

	@Environment(\.gpProbeSearch) private var search

	var body: some View {
		Group {
			if search.isEmpty {
				Text(text.isEmpty ? " " : text)
			} else {
				Text(search.highlighting(text.isEmpty ? " " : text))
			}
		}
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

extension MeasurementRun.ProbeRow {
	/// Whether any target has a result to show in detail: tests still running have only their raw output, and an
	/// offline probe has nothing.
	var hasDetail: Bool {
		results.contains { result in
			switch result {
				case .finished, .failed: true
				case .inProgress, .offline, nil: false
			}
		}
	}
}

/// The fill behind an open row and its detail, which fades with the reveal. It stops short of the row's end by
/// `ProbeResultRow.openRowGap`, the clear card before the next row, but never cuts into the line.
private struct OpenRowFill: View {
	let isOpen: Bool

	var body: some View {
		OpenRowShape()
			.fill(.gpOpenRow)
			.opacity(isOpen ? 1 : 0)
			.gpAnimation(Motion.reveal, value: isOpen)
			.allowsHitTesting(false)
	}
}

private struct OpenRowShape: Shape {
	func path(in rect: CGRect) -> Path {
		var rect = rect
		rect.size.height -= min(ProbeResultRow.openRowGap, max(0, rect.height - ProbeTableColumns.rowHeight))

		return RoundedRectangle(cornerRadius: CornerRadius.control).path(in: rect)
	}
}

/// The address the target resolved to: a long IPv6 address on two lines, split as the website splits it, with the
/// full address and its hostname as the tooltip.
private struct ProbeAddressText: View {
	let address: String?
	let hostname: String?

	var body: some View {
		if let address {
			// A line each, so a narrow column truncates each in the middle, rather than wrapping one or losing the last.
			VStack(alignment: .trailing, spacing: 0) {
				ForEach(Array(AddressLines.split(address).enumerated()), id: \.offset) { _, line in
					Text(line)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
			.foregroundStyle(.gpTextSecondary)
			.help(hostname.map { $0 == address ? address : "\(address)\n\($0)" } ?? address)
			.accessibilityElement(children: .combine)
		} else {
			Text("–")
				.foregroundStyle(.gpTextTertiary)
		}
	}
}
