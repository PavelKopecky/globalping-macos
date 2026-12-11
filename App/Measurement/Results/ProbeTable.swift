import GlobalpingKit
import SwiftUI

/// The columns of the probe table after the location, by measurement type, in the globalping.io result table's order:
/// ping's loss, timings and address; the route types' hops, the last hop's timings and the address; DNS's answers, time
/// and resolver; HTTP's status, size, time and address. Ping and the route types chart their packets in a last column;
/// DNS and HTTP keep their bar beside the headline value. As on the website, the location takes all the spare width and the value
/// columns, headers included, sit packed against the trailing edge, on their trailing edges. A comparison has a
/// headline column per target and their difference. A table in which no probe has figures, since every test failed
/// or was offline, has one column that says why. The header and every row lay out the same columns at the same
/// widths, so they line up; in a narrow table, flexible columns give way first, then the less important columns drop
/// out, as the website's table never scrolls sideways either.
struct ProbeTableColumns {
	struct Column: Identifiable {
		/// What the column shows, which a row's cells and their spoken figures go by.
		enum ID: Hashable {
			case location
			/// The headline value of the target at this index: the only one, or one of those compared.
			case headline(target: Int)
			case lastRtt, minRtt, maxRtt, loss, graph, hops, address, resolver, answers, status
			/// An HTTP response's size, the way the table measures it.
			case size(HttpSizeMode)
			case difference
			/// Why the probe has no result, in a table in which none has figures.
			case reason
		}

		enum Width: Equatable {
			case fixed(CGFloat)
			/// Starts at `ideal` and gives way down to `min` when the row has no room for it; never grows.
			case flexible(min: CGFloat, ideal: CGFloat)
			/// Like `flexible`, and takes all the spare width, shared with the other filling columns.
			case filling(min: CGFloat, ideal: CGFloat)

			var minimum: CGFloat {
				switch self {
					case .fixed(let width): width
					case .flexible(let min, _), .filling(let min, _): min
				}
			}

			var ideal: CGFloat {
				switch self {
					case .fixed(let width): width
					case .flexible(_, let ideal), .filling(_, let ideal): ideal
				}
			}

			var isFilling: Bool {
				if case .filling = self { true } else { false }
			}
		}

		/// What a column's cells hold. Only the location and the reason sit on the leading edge; every value column,
		/// header included, ends on the trailing edge, as on the website.
		enum Content: Equatable {
			/// Text on the leading edge: the location, and why a probe has no result.
			case leadingText
			/// Text, on the trailing edge.
			case text
			/// A number, on the trailing edge.
			case number
			/// An address, on the trailing edge: a long IPv6 address on two lines.
			case address
			/// A number in the first `headlineValueWidth` points, then a bar.
			case headline
			/// A bar per packet, on the trailing edge.
			case packetGraph
		}

		let id: ID
		let title: String
		/// What the column shows, as its header's tooltip.
		let help: String
		let width: Width
		var content = Content.number
		/// The key the column sorts by, when it can. A column the table has no room for keeps sorting by it.
		var sortKey: ResultSorting.Key?
		/// Whether the key's ascending order shows the column's largest values first.
		var isSortInverted = false
		/// Extra room before the column, on top of the table's spacing.
		var leadingGap: CGFloat = 0
		/// When the table has no room for every column at its minimum width, the columns with the lowest order drop
		/// out first, those sharing one together; columns without one always stay.
		var dropOrder: Int?
		/// Whether the detail shows the column's figure in full anyway, so that it adds no fact for it when the table
		/// has no room for the column, or when a compared target has none.
		var isInDetail = false

		/// The title without its unit, as `Avg` for `Avg ms`, to name the column's figure outside the table.
		var unitlessTitle: String {
			for unit in [" ms", " %"] where title.hasSuffix(unit) {
				return String(title.dropLast(unit.count))
			}

			return title
		}
	}

	let type: MeasurementType
	let targets: [String]
	/// Whether any probe has, or may still get, figures to show.
	let hasFigures: Bool
	/// How an HTTP table sizes its responses, which every row's results decide together, as on the website.
	let httpSizeMode: HttpSizeMode
	/// The address column's width: its longest line in the table, or its title, so that a table of short addresses
	/// has no gap before them.
	private let addressWidth: CGFloat
	/// The value columns the table has no room for; none until it is measured.
	private var hidden: Set<Column.ID> = []

	init(type: MeasurementType, targets: [String], rows: [MeasurementRun.ProbeRow]) {
		self.type = type
		self.targets = targets

		hasFigures = rows.isEmpty || rows.contains { row in
			row.results.contains { result in
				result.map { $0.status == .finished || $0.status == .inProgress } ?? true
			}
		}

		httpSizeMode = type == .http ? HttpSizeMode(results: rows.lazy.flatMap(\.results).compactMap(\.self)) : .none
		addressWidth = Self.addressWidth(of: rows)
	}

	/// The width of the longest address line of any finished result, in the row's font, or of the column's title.
	private static func addressWidth(of rows: [MeasurementRun.ProbeRow]) -> CGFloat {
		let addresses = Set(rows.lazy.flatMap(\.results).compactMap { result -> String? in
			guard case .finished(let finished) = result else {
				return nil
			}

			return switch finished {
				case .ping(let ping): ping.resolvedAddress
				case .traceroute(let traceroute): traceroute.resolvedAddress
				case .mtr(let mtr): mtr.resolvedAddress
				case .http(let http): http.resolvedAddress
				case .dns: nil
			}
		})
		let lines = addresses.flatMap(AddressLines.split).map { ($0 as NSString).size(withAttributes: [.font: NSFont.gpBody]).width }
		let title = ("Address" as NSString).size(withAttributes: [.font: NSFont.gpColumnHeader]).width

		return (lines + [title]).max()!.rounded(.up)
	}

	/// The same columns without the value columns in `hidden`.
	func hiding(_ hidden: Set<Column.ID>) -> ProbeTableColumns {
		var columns = self
		columns.hidden = hidden

		return columns
	}

	/// The width of the number in a headline column, and its distance to the chart.
	static let headlineValueWidth: CGFloat = 60
	static let headlineSpacing = Spacing.medium
	/// Between columns.
	static let spacing = Spacing.medium
	/// The disclosure chevron's box before the columns.
	static let chevronWidth: CGFloat = 28
	static let rowHeight: CGFloat = 48

	/// The types charted by packet have their chart in a column of its own, except for a compared target, whose
	/// headline holds its packets beside the value. DNS and HTTP have a bar beside the value, which gives way in a
	/// narrow table down to the room of a packet chart, as a placeholder shows.
	private var headlineWidth: Column.Width {
		let fixed = Self.headlineValueWidth + Self.headlineSpacing

		switch type {
			case .ping, .traceroute, .mtr:
				return .fixed(isComparison ? fixed + PacketBars.size.width : Self.headlineValueWidth)
			case .dns, .http:
				return .flexible(min: fixed + PacketBars.size.width, ideal: fixed + 160)
		}
	}

	var isComparison: Bool {
		targets.count > 1
	}

	/// The probe's place and network, which truncate when the column gives way.
	var location: Column {
		Column(
			id: .location,
			title: "Location",
			help: "The probe’s city and network",
			width: .filling(min: 140, ideal: 220),
			content: .leadingText,
			sortKey: .location
		)
	}

	/// The columns after the location that the table has room for.
	var values: [Column] {
		allValues.filter { !hidden.contains($0.id) }
	}

	/// The columns after the location that the table has no room for.
	var hiddenValues: [Column] {
		allValues.filter { hidden.contains($0.id) }
	}

	/// The value columns a table `tableWidth` wide, as wide as the card's content, has no room for at their minimum
	/// widths: while it has not, those with the lowest `dropOrder` drop out.
	func hiddenColumns(inTableWidth tableWidth: CGFloat) -> Set<Column.ID> {
		// The columns start past the chevron's box, which reaches `RowMetrics.outset` before the table.
		let width = tableWidth - Self.chevronWidth + RowMetrics.outset
		var columns = allValues
		var hidden: Set<Column.ID> = []

		while rowLayout(of: [location] + columns, spanFrom: nil).minimumWidth > width, let order = columns.compactMap(\.dropOrder).min() {
			hidden.formUnion(columns.filter { $0.dropOrder == order }.map(\.id))
			columns.removeAll { $0.dropOrder == order }
		}

		return hidden
	}

	/// Every column after the location, whether or not the table has room for it.
	var allValues: [Column] {
		if isComparison {
			return comparisonValues
		}

		return hasFigures ? targetValues : [Column(id: .reason, title: "Result", help: "Why the probe has no result", width: .filling(min: 120, ideal: 200), content: .leadingText)]
	}

	/// A headline per compared target, then their difference.
	private var comparisonValues: [Column] {
		targets.enumerated().map { index, target in
				Column(
					id: .headline(target: index),
					title: target,
					help: "\(type.headlineHelp) for \(target)",
					width: headlineWidth,
					content: .headline,
					sortKey: index == 0 ? type.headlineSortKey : nil
				)
			} + [Column(id: .difference, title: "Difference ms", help: "How much slower (+) or faster (−) the second target was at this probe", width: .fixed(96), dropOrder: 1)]
	}

	/// The columns of a table of one target, as on the globalping.io result table. A comparison has no room for them,
	/// so each compared target's detail shows their figures instead.
	var targetValues: [Column] {
		let headline = Column(
			id: .headline(target: 0),
			title: "\(type.headlineColumnTitle) ms",
			help: type.headlineHelp,
			width: headlineWidth,
			content: type.isChartedByPacket ? .number : .headline,
			sortKey: type.headlineSortKey
		)
		let graph = Column(
			id: .graph,
			title: "Graph",
			help: "A bar for every packet, on one scale across the table",
			width: .fixed(PacketBars.size.width),
			content: .packetGraph,
			leadingGap: Spacing.medium,
			dropOrder: 1,
			isInDetail: true
		)
		// Last, min, avg and max, as the website groups them; avg is the headline.
		let timings = { (lastHelp: String, minHelp: String, maxHelp: String) in
			[
				Column(id: .lastRtt, title: "Last ms", help: lastHelp, width: .fixed(64), sortKey: .lastRtt, dropOrder: 2),
				Column(id: .minRtt, title: "Min ms", help: minHelp, width: .fixed(64), sortKey: .minRtt, dropOrder: 4),
				headline,
				Column(id: .maxRtt, title: "Max ms", help: maxHelp, width: .fixed(64), sortKey: .maxRtt, dropOrder: 4),
			]
		}
		let address = { (dropOrder: Int) in
			Column(
				id: .address,
				title: "Address",
				help: "The address the target resolved to",
				// A long IPv6 address gives way first, each of its lines truncating in the middle.
				width: .flexible(min: min(addressWidth, 100), ideal: addressWidth),
				content: .address,
				dropOrder: dropOrder,
				isInDetail: true
			)
		}

		switch type {
			case .ping:
				// The detail's packets say how many came back.
				return [
					Column(id: .loss, title: "Loss %", help: "The share of packets without a reply", width: .fixed(64), sortKey: .quality, isSortInverted: true, dropOrder: 5, isInDetail: true),
				] + timings("The last reply’s round-trip time", "The fastest packet’s round-trip time", "The slowest packet’s round-trip time") + [
					address(3),
					graph,
				]
			case .traceroute, .mtr:
				// The timings of the last hop.
				return [
					Column(id: .hops, title: "Hops", help: "The number of hops on the path", width: .fixed(56), sortKey: .hops, dropOrder: 5),
				] + timings("The last hop’s last reply", "The last hop’s fastest reply", "The last hop’s slowest reply") + [
					address(3),
					graph,
				]
			case .dns:
				return [
					Column(
						id: .answers,
						title: "Answers",
						help: "The records in the answer, or the response code when there are none",
						width: .flexible(min: 100, ideal: 180),
						content: .text,
						sortKey: .answers,
						dropOrder: 2,
						isInDetail: true
					),
					headline,
					Column(id: .resolver, title: "Resolver", help: "The resolver that answered", width: .fixed(120), content: .text, dropOrder: 1),
				]
			case .http:
				// The size column shows even when no response has a size, as on the website, so it doesn't appear partway
				// through a run.
				return [
					Column(id: .status, title: "Status", help: "The response’s status code", width: .fixed(64), sortKey: .httpStatus, dropOrder: 4),
					Column(id: .size(httpSizeMode), title: httpSizeMode.title, help: httpSizeMode.help, width: .fixed(96), sortKey: .httpSize, dropOrder: 2),
				] + [
					headline,
					address(3),
				]
		}
	}

	/// The location and the value columns the table has room for, in order.
	var all: [Column] {
		[location] + values
	}

	/// The layout of a row of the table: a cell per column.
	var rowLayout: ProbeTableRowLayout {
		rowLayout(of: all, spanFrom: nil)
	}

	/// The layout of a row that has the location and then one cell across the value columns, such as the reason of
	/// a failed test.
	var reasonRowLayout: ProbeTableRowLayout {
		rowLayout(of: all, spanFrom: 1)
	}

	private func rowLayout(of columns: [Column], spanFrom: Int?) -> ProbeTableRowLayout {
		ProbeTableRowLayout(widths: columns.map(\.width), gaps: columns.map { Self.spacing + $0.leadingGap }, spanFrom: spanFrom)
	}
}

private extension HttpSizeMode {
	var help: String {
		switch self {
			case .contentLength: "The response’s size by its Content-Length header"
			case .bytes, .none: "The size of the response’s body"
		}
	}
}

private extension MeasurementType {
	var headlineColumnTitle: String {
		switch self {
			case .ping, .traceroute, .mtr: "Avg"
			case .dns, .http: "Total"
		}
	}

	var headlineHelp: String {
		switch self {
			case .ping: "The average round-trip time"
			case .traceroute, .mtr: "The average round-trip time to the last hop"
			case .dns: "The total query time"
			case .http: "The total request time, on a bar split into its phases"
		}
	}

	/// Whether the table charts the type's packets, in a graph column of their own outside a comparison.
	var isChartedByPacket: Bool {
		switch self {
			case .ping, .traceroute, .mtr: true
			case .dns, .http: false
		}
	}

	var headlineSortKey: ResultSorting.Key {
		switch self {
			case .ping, .traceroute, .mtr: .avgRtt
			case .dns, .http: .total
		}
	}
}

/// What the charts of a probe table's headline column are measured against, so they compare across rows: the
/// largest value any row shows, in milliseconds. For the types charted by packet that is the slowest packet.
struct ProbeTableScale {
	let maximum: Double

	init(rows: [MeasurementRun.ProbeRow]) {
		maximum = rows.flatMap(\.results).compactMap { result -> Double? in
			switch result {
				case .finished(.ping(let ping)): ping.stats.max
				case .finished(.traceroute(let traceroute)): traceroute.hops.last?.timings.map(\.rtt).max()
				case .finished(.mtr(let mtr)): mtr.hops.last?.stats.max
				case .finished(let finished): ResultSummary(result: .finished(finished)).latency
				default: nil
			}
		}
		.max() ?? 1
	}

	func share(_ value: Double?) -> Double {
		(value ?? 0) / max(maximum, 0.001)
	}
}

/// Lays a row's cells out in the columns of a probe table. Columns start at their ideal width. With room to spare,
/// the filling columns, such as the location, share it, so the others stay packed at the trailing edge; without,
/// flexible and filling columns give way towards their minimum, each in proportion to what it can give. Narrower
/// still, which `ProbeTableColumns` avoids by dropping columns, the first filling column gives up the rest, so no
/// cell reaches past the row. With `spanFrom`, the cells from that column on are one cell across the remaining columns. Cells are
/// centred vertically. `ProbeTableColumns` makes it.
struct ProbeTableRowLayout: Layout {
	let widths: [ProbeTableColumns.Column.Width]
	/// The room before each column; the first one's is not used.
	let gaps: [CGFloat]
	var spanFrom: Int?

	/// The narrowest the row gets without a column under its minimum width.
	var minimumWidth: CGFloat {
		widths.map(\.minimum).reduce(0, +) + totalGap
	}

	private var idealWidth: CGFloat {
		widths.map(\.ideal).reduce(0, +) + totalGap
	}

	private var totalGap: CGFloat {
		gaps.dropFirst().reduce(0, +)
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let width = proposal.width ?? idealWidth
		let height = proposal.height ?? zip(subviews, cells(in: width)).map { $0.sizeThatFits(ProposedViewSize(width: $1.width, height: nil)).height }.max() ?? 0

		return CGSize(width: width, height: height)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (subview, cell) in zip(subviews, cells(in: bounds.width)) {
			subview.place(at: CGPoint(x: bounds.minX + cell.x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: cell.width, height: bounds.height))
		}
	}

	/// Where each cell starts and how wide it is: one per column, or with a span, the columns before it and then
	/// the span, which reaches the end of the last column.
	private func cells(in total: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
		let widths = columnWidths(in: total)
		var cells: [(x: CGFloat, width: CGFloat)] = []
		var x: CGFloat = 0

		for (index, width) in widths.enumerated() {
			if index > 0 {
				x += gaps[index]
			}

			cells.append((x, width))
			x += width
		}

		guard let spanFrom, spanFrom < cells.count else {
			return cells
		}

		return Array(cells[..<spanFrom]) + [(cells[spanFrom].x, x - cells[spanFrom].x)]
	}

	private func columnWidths(in total: CGFloat) -> [CGFloat] {
		var columns = widths.map(\.ideal)
		let spare = total - idealWidth

		guard spare >= 0 else {
			let give = widths.map { $0.ideal - $0.minimum }
			let totalGive = give.reduce(0, +)
			let shrink = Swift.min(-spare, totalGive)

			if totalGive > 0 {
				for index in columns.indices {
					columns[index] -= shrink * give[index] / totalGive
				}
			}

			if let first = widths.firstIndex(where: \.isFilling), -spare > shrink {
				columns[first] = Swift.max(columns[first] - (-spare - shrink), 0)
			}

			return columns
		}

		let filling = widths.indices.filter { widths[$0].isFilling }

		for index in filling {
			columns[index] += spare / CGFloat(filling.count)
		}

		return columns
	}
}

/// The header row of the probe table. Columns with a sort key sort by it when clicked, and reverse the order when
/// clicked again; the active one shows the order's arrow.
struct ProbeTableHeader: View {
	let columns: ProbeTableColumns
	@Binding var sortKey: ResultSorting.Key
	@Binding var sortOrder: ResultSorting.Order

	var body: some View {
		columns.rowLayout {
			ForEach(columns.all) { column in
				cell(column)
			}
		}
		.padding(.leading, ProbeTableColumns.chevronWidth - RowMetrics.outset)
		.frame(height: 32)
		.overlay(alignment: .bottom) {
			Hairline(.rule)
		}
	}

	private func cell(_ column: ProbeTableColumns.Column) -> some View {
		let isOverHeadlineNumber = column.content == .headline && !columns.isComparison

		return Group {
			if let key = column.sortKey {
				ProbeTableSortButton(column: column, sortKey: key, activeKey: $sortKey, order: $sortOrder)
			} else {
				ProbeTableColumnTitle(column: column, isActive: false, isHovered: false, isAscending: true)
					.help(column.help)
			}
		}
		// A compared target's name truncates in its column; the other titles are short and keep their width.
		.fixedSize(horizontal: !(columns.isComparison && column.content == .headline), vertical: true)
		// A headline's title stands over its number. The other titles end with their column, as their values do, a
		// compared target's name included; only the location's and the reason's start at the leading edge.
		.frame(width: isOverHeadlineNumber ? ProbeTableColumns.headlineValueWidth : nil, alignment: .trailing)
		.frame(maxWidth: .infinity, alignment: column.content == .leadingText || isOverHeadlineNumber ? .leading : .trailing)
	}
}

/// A sortable column's title as a button. Under the pointer an inactive title rises to the active one's colour, so
/// the header shows that it can be clicked.
private struct ProbeTableSortButton: View {
	let column: ProbeTableColumns.Column
	let sortKey: ResultSorting.Key
	@Binding var activeKey: ResultSorting.Key
	@Binding var order: ResultSorting.Order

	@State private var isHovered = false

	var body: some View {
		let isActive = sortKey == activeKey
		// The arrow shows the order of the column's own values.
		let isAscending = (order == .ascending) != column.isSortInverted

		Button {
			if isActive {
				order = order == .ascending ? .descending : .ascending
			} else {
				activeKey = sortKey
				order = column.isSortInverted ? .descending : .ascending
			}
		} label: {
			ProbeTableColumnTitle(column: column, isActive: isActive, isHovered: isHovered, isAscending: isAscending)
				.frame(maxHeight: .infinity)
				.contentShape(.rect)
		}
		.gpRowButtonStyle()
		.gpHover($isHovered, isEnabled: !isActive)
		.help("\(column.help). Click to sort.")
		.accessibilityValue(isActive ? (isAscending ? "Sorted ascending" : "Sorted descending") : "")
	}
}

/// A column's title in the header, with the order's arrow on the active column.
private struct ProbeTableColumnTitle: View {
	let column: ProbeTableColumns.Column
	let isActive: Bool
	let isHovered: Bool
	let isAscending: Bool

	var body: some View {
		HStack(spacing: Spacing.xSmall) {
			Text(column.title)
				.lineLimit(1)
				.truncationMode(.middle)
				.foregroundStyle(isActive || isHovered ? .gpTextSecondary : .gpTextTertiary)

			if isActive {
				Image(systemName: isAscending ? "arrow.up" : "arrow.down")
					.font(.system(size: 8, weight: .bold))
					.foregroundStyle(.gpTextSecondary)
					.accessibilityHidden(true)
			}
		}
		.font(.gpColumnHeader)
	}
}

/// Measures the probe table's width once for the whole table and hands its content the columns it has room for, so
/// the header and every row show the same ones and none reaches past the card. Only a change in which columns fit
/// updates the content, not every step of a window resize.
struct ProbeTableColumnsReader<Content: View>: View {
	let columns: ProbeTableColumns
	@ViewBuilder var content: (ProbeTableColumns) -> Content

	@State private var hidden: Set<ProbeTableColumns.Column.ID> = []

	var body: some View {
		content(columns.hiding(hidden))
			.frame(maxWidth: .infinity, alignment: .leading)
			// Evaluated again when the columns change too, such as when the first figures arrive.
			.onGeometryChange(for: Set<ProbeTableColumns.Column.ID>.self) { [columns] geometry in
				columns.hiddenColumns(inTableWidth: geometry.size.width)
			} action: { hidden in
				self.hidden = hidden
			}
	}
}
