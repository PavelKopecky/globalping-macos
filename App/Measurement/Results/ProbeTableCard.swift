import GlobalpingKit
import SwiftUI

/// The probe table's card: the header that sorts it and a row per probe, each showing its figures or its raw output.
/// With more than one probe, a search narrows the rows to the probes it matches (`ProbeSearch`) and marks its words in
/// their locations and raw output; the figures, the map and the breakdown above, and what Share copies, keep every
/// probe. The choice of raw output and the search are the card's own, so switching or searching redraws only the
/// table, not the figures, the overview and the breakdown above it; the open rows are the rows' own, so opening one
/// does not match the probes again either. The sort stays with the results view, whose Share menu needs the rows in
/// table order.
struct ProbeTableCard: View {
	let run: MeasurementRun
	/// The probes in table order.
	let rows: [MeasurementRun.ProbeRow]
	@Binding var sortKey: ResultSorting.Key
	@Binding var sortOrder: ResultSorting.Order

	@State private var showsRawOutput = false
	@State private var searchText = ""

	var body: some View {
		let search = ProbeSearch(searchText)
		let shownRows = search.isEmpty ? rows : rows.filter(search.matches)
		// The columns and the charts' scale go by every probe, so they stay put while the search narrows the rows.
		let columns = ProbeTableColumns(type: run.type, targets: run.targets.map(\.target), rows: rows)
		let scale = ProbeTableScale(rows: rows)
		// Only finished rows carry the phase bars that the HTTP legend explains.
		let hasFinishedRow = shownRows.contains { row in
			row.results.contains { if case .finished = $0 { true } else { false } }
		}
		// The only probe of a route shows its hops right away.
		let expandsByDefault = run.type.isRoute && rows.count == 1
		let showsHttpLegend = run.type == .http && !showsRawOutput && !run.isComparison

		SectionCard(title: "Probes") {
			// A single probe has nothing to search through.
			if rows.count > 1 {
				SearchField("Search locations and output", text: $searchText, status: search.isEmpty ? nil : "\(shownRows.count) of \(rows.count)")
					.frame(maxWidth: 240)
			}

			SegmentedControl(title: "Show", selection: $showsRawOutput, options: [
				.init(value: false, title: "Table", help: "Each probe’s figures"),
				.init(value: true, title: "Raw", help: "Each probe’s output as the probe printed it"),
			])
		} content: {
			// The header and the rows show the columns the card has room for.
			ProbeTableColumnsReader(columns: columns) { columns in
				VStack(alignment: .leading, spacing: 0) {
					if !showsRawOutput {
						ProbeTableHeader(columns: columns, sortKey: $sortKey, sortOrder: $sortOrder)
					}

					ProbeTableRows(rows: shownRows, columns: columns, scale: scale, showsRawOutput: showsRawOutput, expandsByDefault: expandsByDefault)
						.environment(\.gpProbeSearch, search)

					if rows.isEmpty {
						ProbeTablePlaceholder()
					} else if shownRows.isEmpty {
						ProbeSearchNoMatches {
							searchText = ""
						}
					}

					if showsHttpLegend && hasFinishedRow {
						HttpPhaseLegend()
							.padding(.top, Spacing.medium)
							.padding(.leading, ProbeTableColumns.chevronWidth - RowMetrics.outset)
					}
				}
				// The rows' own padding stands in for part of the card's.
				.padding(.bottom, showsHttpLegend ? 0 : -Spacing.small)
			}
		}
	}
}

/// The probe table's rows, each opening its detail when clicked. Hundreds of probes are too many rows to lay out at
/// once, so only the rows on screen are.
private struct ProbeTableRows: View {
	/// The probes the table shows, in table order.
	let rows: [MeasurementRun.ProbeRow]
	let columns: ProbeTableColumns
	let scale: ProbeTableScale
	let showsRawOutput: Bool
	/// Whether a row shows its detail until it is clicked.
	let expandsByDefault: Bool

	/// The probes whose detail is toggled away from its default: open, or closed for a route's only probe.
	@State private var toggled: Set<Int> = []

	var body: some View {
		LazyVStack(alignment: .leading, spacing: 0) {
			// By the probe, so that its reveal stays with it when the table sorts.
			ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
				ProbeResultRow(
					row: row,
					columns: columns,
					scale: scale,
					showsRawOutput: showsRawOutput,
					isExpanded: isOpen(row)
				) {
					toggle(row.id)
				}
				// An open row's fill draws its edges, so neither it nor the row after it has a hairline.
				.gpRowSeparator(isFirst: index == 0 || isOpen(row) || isOpen(rows[index - 1]))
			}
		}
	}

	/// Whether a row shows its detail, which its separators go by too.
	private func isOpen(_ row: MeasurementRun.ProbeRow) -> Bool {
		!showsRawOutput && row.hasDetail && toggled.contains(row.id) != expandsByDefault
	}

	private func toggle(_ id: Int) {
		if toggled.contains(id) {
			toggled.remove(id)
		} else {
			toggled.insert(id)
		}
	}
}

/// What the table shows when its search matches no probe.
private struct ProbeSearchNoMatches: View {
	let onClear: () -> Void

	var body: some View {
		VStack(spacing: Spacing.medium) {
			Text("No probes match")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)

			Button("Clear Search", action: onClear)
				.gpSecondaryButtonStyle()
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, Spacing.xLarge)
	}
}

/// Three still placeholder rows, shown until the run's first results arrive.
private struct ProbeTablePlaceholder: View {
	var body: some View {
		VStack(spacing: 0) {
			ForEach(0..<3, id: \.self) { index in
				HStack(spacing: Spacing.medium) {
					SkeletonBlock(width: 16)
					SkeletonBlock(width: [140, 110, 160][index])
					Spacer()
					SkeletonBlock(width: 96)
				}
				.padding(.leading, ProbeTableColumns.chevronWidth - RowMetrics.outset)
				.frame(height: ProbeTableColumns.rowHeight)
				.gpRowSeparator(isFirst: index == 0)
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Waiting for the first results")
	}
}
