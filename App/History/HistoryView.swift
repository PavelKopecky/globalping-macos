import GlobalpingKit
import SwiftData
import SwiftUI

/// The History screen: every recorded run, newest first, by day, with search and filters. Clicking a run opens its
/// stored results; ⌘-click, ⇧-click and the arrow keys select runs, which ⌫ deletes (undoable with ⌘Z) and ↩ opens.
///
/// The list asks the store for the matching runs a page at a time, so schedules adding hundreds of runs a day keep it
/// fast; the next page loads when the end of the list scrolls into view.
struct HistoryView: View {
	/// The run open in place of the list; kept by the window, so other screens can open one.
	@Binding var openedID: UUID?
	/// Shows the New Measurement screen, for the empty state and Run Again.
	let showNewMeasurement: () -> Void

	@Environment(MeasurementHistory.self) private var history
	@Environment(MeasurementSession.self) private var session
	@Environment(\.undoManager) private var undoManager
	/// Whether there is any record, for the empty state.
	@Query(.latestRecord) private var latest: [MeasurementRecord]

	@State private var filter = HistoryFilter()
	@State private var limit = HistoryList.pageSize
	@State private var selection = HistorySelection()

	var body: some View {
		if let openedID {
			// Back to the list once the run is gone, such as deleted by the history's retention or from another window.
			RecordLookup(id: openedID, onMissing: close) { record in
				HistoryRecordView(record: record, onBack: close, onOpen: open, onRunAgain: runAgain, onDelete: { delete([record]) })
					// Another run of the same Run Again chain opens in the same page, which keeps its scroll position;
					// any other run opens a page of its own.
					.id(record.groupID)
			}
		} else if latest.isEmpty {
			EmptyState(
				title: "No measurements yet",
				systemImage: SidebarItem.history.systemImage,
				description: "Measurements you run are kept on this Mac, so you can open them again, compare and share them.",
				banner: history.couldNotOpenStore ? .historyNotOpened : nil
			) {
				Button("New Measurement", systemImage: "plus", action: showNewMeasurement)
					.gpPrimaryButtonStyle()
					.controlSize(.large)
			}
		} else {
			HistoryList(filter: filterBinding, limit: $limit, selection: $selection, onOpen: open, onRunAgain: runAgain, onDelete: delete)
		}
	}

	/// The filter, which starts the list again at its first page with nothing selected when it changes. That happens
	/// in the same update, so the store is asked once for the new filter's runs, not again for the first page.
	private var filterBinding: Binding<HistoryFilter> {
		Binding {
			filter
		} set: { newFilter in
			guard newFilter != filter else {
				return
			}

			filter = newFilter
			limit = HistoryList.pageSize
			selection = HistorySelection()
		}
	}

	private func open(_ id: UUID) {
		selection = HistorySelection()
		openedID = id
	}

	/// Back to the list, which starts the keyboard from the run that was open, as in a list.
	private func close() {
		selection = HistorySelection(cursor: openedID)
		openedID = nil
	}

	private func delete(_ targets: [MeasurementRecord]) {
		guard !targets.isEmpty else {
			return
		}

		if targets.contains(where: { $0.id == openedID }) {
			openedID = nil
		}

		history.delete(targets, undoManager: undoManager)
		selection = HistorySelection()
	}

	private func runAgain(_ record: MeasurementRecord, onSameProbes: Bool) {
		session.rerun(record, onSameProbes: onSameProbes, from: .composer)
		showNewMeasurement()
	}
}

extension FailureBanner.Content {
	/// History and Schedules keep it at the top while the history runs in memory, its store not opened
	/// (`MeasurementHistory.couldNotOpenStore`).
	static let historyNotOpened = FailureBanner.Content(
		title: "Couldn’t open your history",
		message: "Measurements and schedules you add now won’t be kept after you quit. The history on this Mac was left as it is; quitting and opening Globalping again, or updating it, may help.",
		systemImage: "externaldrive.badge.exclamationmark"
	)
}

/// The runs selected in the history list, and the one the keyboard and ⇧-click ranges start from.
private struct HistorySelection: Equatable {
	var ids: Set<UUID> = []
	/// The run last clicked or reached with the arrow keys.
	var cursor: UUID?

	var isEmpty: Bool {
		ids.isEmpty
	}

	/// Selects only `id`.
	mutating func select(_ id: UUID) {
		ids = [id]
		cursor = id
	}
}

/// A run looked up on its own by its ID, as it need not be on a page a list has loaded, and shown with `content`.
/// When there is no such run, it shows nothing, and calls `onMissing`, such as to leave a page that showed it.
struct RecordLookup<Content: View>: View {
	let onMissing: (() -> Void)?
	let content: (MeasurementRecord) -> Content

	@Query private var records: [MeasurementRecord]

	init(id: UUID, onMissing: (() -> Void)? = nil, @ViewBuilder content: @escaping (MeasurementRecord) -> Content) {
		self.onMissing = onMissing
		self.content = content

		var descriptor = FetchDescriptor<MeasurementRecord>(predicate: #Predicate { $0.id == id })
		descriptor.fetchLimit = 1
		_records = Query(descriptor)
	}

	var body: some View {
		if let record = records.first {
			content(record)
		} else if let onMissing {
			Color.clear
				.onAppear(perform: onMissing)
		}
	}
}

/// The list of the History screen: a page of the matching runs from the store, by day.
private struct HistoryList: View {
	/// Runs fetched at a time. A day of a five-minute schedule is about 300.
	static let pageSize = 100

	@Binding var filter: HistoryFilter
	@Binding var limit: Int
	@Binding var selection: HistorySelection
	let onOpen: (UUID) -> Void
	let onRunAgain: (MeasurementRecord, _ onSameProbes: Bool) -> Void
	let onDelete: ([MeasurementRecord]) -> Void

	@Environment(MeasurementHistory.self) private var history
	@Query private var records: [MeasurementRecord]
	@FocusState private var isListFocused: Bool

	init(
		filter: Binding<HistoryFilter>,
		limit: Binding<Int>,
		selection: Binding<HistorySelection>,
		onOpen: @escaping (UUID) -> Void,
		onRunAgain: @escaping (MeasurementRecord, _ onSameProbes: Bool) -> Void,
		onDelete: @escaping ([MeasurementRecord]) -> Void
	) {
		_filter = filter
		_limit = limit
		_selection = selection
		self.onOpen = onOpen
		self.onRunAgain = onRunAgain
		self.onDelete = onDelete
		_records = Query(filter.wrappedValue.descriptor(limit: limit.wrappedValue, now: .now))
	}

	var body: some View {
		let now = Date.now
		let days = HistoryDay.group(records)

		ScrollViewReader { proxy in
			PageScrollView {
				PageHeader(title: "History") {
					HistorySearchField(searchText: $filter.searchText)
				}

				if history.couldNotOpenStore {
					FailureBanner(content: .historyNotOpened)
						.padding(.bottom, Spacing.card)
				}

				HistoryFilterBar(filter: $filter, selectionCount: selection.ids.count, onDeleteSelection: deleteSelection, onClearSelection: clearSelection)
					.padding(.bottom, Spacing.card)

				if days.isEmpty {
					noMatches
				} else {
					list(days, now: now)
				}
			}
			.onChange(of: selection.cursor) {
				guard let cursor = selection.cursor else {
					return
				}

				// Like a list, the run reached with the keyboard scrolls into view at once.
				proxy.scrollTo(cursor)
			}
			.onAppear {
				// Back from a run: the list takes the keys again, with that run in view.
				guard let cursor = selection.cursor else {
					return
				}

				proxy.scrollTo(cursor)
				isListFocused = true
			}
			.onChange(of: records.map(\.id)) {
				// Deleted runs leave the selection.
				selection.ids.formIntersection(records.map(\.id))
			}
		}
	}

	/// The loaded runs by day. Every run is a row of one lazy stack, so only the rows in view are built, however many
	/// runs a day has. It takes focus, not the page around it, so its keys leave the search field alone.
	private func list(_ days: [HistoryDay], now: Date) -> some View {
		LazyVStack(alignment: .leading, spacing: 0) {
			ForEach(days) { day in
				Section {
					ForEach(day.records) { record in
						let isFirst = record.id == day.records.first?.id

						row(record)
							.gpRowSeparator(isFirst: isFirst)
							.modifier(DayCardSlice(isFirst: isFirst, isLast: record.id == day.records.last?.id))
					}
				} header: {
					Text(day.title(now: now))
						.font(.gpColumnHeader)
						.foregroundStyle(.gpTextTertiary)
						.accessibilityAddTraits(.isHeader)
						.padding(.leading, Spacing.xSmall)
						.padding(.bottom, Spacing.small)
						.padding(.top, day.id == days.first?.id ? 0 : Spacing.card)
				}
			}

			// The end of the loaded page: the next one loads as it scrolls into view.
			if records.count >= limit {
				ProgressView()
					.controlSize(.small)
					.frame(maxWidth: .infinity)
					.padding(.top, Spacing.card)
					.accessibilityLabel("Loading more measurements")
					.onAppear {
						limit += Self.pageSize
					}
			}
		}
		// Runs deleted, restored by undo or added by a schedule close or open their place, and the rows around them
		// move along. A new filter replaces the rows at once.
		.transaction(value: filter) { $0.animation = nil }
		.gpAnimation(Motion.reveal, value: records.map(\.id))
		.focusable()
		.focused($isListFocused)
		.focusEffectDisabled()
		.accessibilityRotor("Selected Measurements") {
			ForEach(records.filter { selection.ids.contains($0.id) }) { record in
				AccessibilityRotorEntry(record.targets.joined(separator: " vs "), id: record.id)
			}
		}
		.onDeleteCommand(perform: deleteSelection)
		.onKeyPress(keys: [.upArrow, .downArrow]) { press in
			moveCursor(by: press.key == .downArrow ? 1 : -1, extending: press.modifiers.contains(.shift))

			return .handled
		}
		.onKeyPress(.return) {
			guard selection.ids.count == 1, let id = selection.ids.first else {
				return .ignored
			}

			onOpen(id)

			return .handled
		}
		.onKeyPress(.escape) {
			guard !selection.isEmpty else {
				return .ignored
			}

			clearSelection()

			return .handled
		}
	}

	private func row(_ record: MeasurementRecord) -> some View {
		HistoryRow(record: record, isSelected: selection.ids.contains(record.id))
			.onTapGesture {
				click(record)
			}
			.contextMenu {
				contextMenu(for: record)
			}
			.accessibilityAction {
				onOpen(record.id)
			}
			.accessibilityActions {
				RunAgainActions(record: record) {
					onRunAgain(record, $0)
				}

				if let link = MeasurementShare.link(measurementIDs: record.measurementIDs) {
					Button("Copy Link") {
						ResultText.copy(link.absoluteString)
					}
				}

				Button(record.isPinned ? "Unpin" : "Pin") {
					setPinned([record], !record.isPinned)
				}

				Button("Delete") {
					onDelete([record])
				}
			}
	}

	private var noMatches: some View {
		VStack(spacing: Spacing.medium) {
			Text("No measurements match")
				.font(.gpCardTitle)
				.foregroundStyle(.gpTextPrimary)

			Button("Clear Filters") {
				filter = HistoryFilter()
			}
			.gpSecondaryButtonStyle()
		}
		.frame(maxWidth: .infinity)
		.padding(.vertical, Spacing.section)
	}

	@ViewBuilder
	private func contextMenu(for record: MeasurementRecord) -> some View {
		let targets = selection.ids.contains(record.id) ? selectedRecords : [record]

		if targets.count == 1 {
			Button("Open") {
				onOpen(record.id)
			}

			RunAgainActions(record: record) {
				onRunAgain(record, $0)
			}

			if let link = MeasurementShare.link(measurementIDs: record.measurementIDs) {
				Button("Copy Link") {
					ResultText.copy(link.absoluteString)
				}
			}

			Divider()
		}

		let pin = !targets.allSatisfy(\.isPinned)

		Button(pin ? "Pin" : "Unpin") {
			setPinned(targets, pin)
		}

		Divider()

		Button(targets.count == 1 ? "Delete" : "Delete \(targets.count) Measurements", role: .destructive) {
			onDelete(targets)
		}
	}

	// MARK: - Actions

	private var selectedRecords: [MeasurementRecord] {
		records.filter { selection.ids.contains($0.id) }
	}

	/// A plain click opens the run; ⌘-click toggles it in the selection and ⇧-click selects the range from the
	/// last clicked run.
	private func click(_ record: MeasurementRecord) {
		let modifiers = NSEvent.modifierFlags
		isListFocused = true

		if modifiers.contains(.shift), let anchor = selection.cursor,
			let from = records.firstIndex(where: { $0.id == anchor }), let to = records.firstIndex(where: { $0.id == record.id })
		{
			selection.ids.formUnion(records[min(from, to) ... max(from, to)].map(\.id))
		} else if modifiers.contains(.command) || modifiers.contains(.shift) {
			if selection.ids.contains(record.id) {
				selection.ids.remove(record.id)
			} else {
				selection.ids.insert(record.id)
			}

			selection.cursor = record.id
		} else if selection.isEmpty {
			onOpen(record.id)
		} else {
			// While runs are selected, a plain click selects just this one, as in a list.
			selection.select(record.id)
		}
	}

	/// ↓ and ↑ select the next or previous run, ⇧ adds it to the selection; with nothing selected they start at the
	/// top.
	private func moveCursor(by offset: Int, extending: Bool) {
		guard !records.isEmpty else {
			return
		}

		let current = selection.cursor.flatMap { cursor in records.firstIndex { $0.id == cursor } }
		let index = current.map { min(max($0 + offset, 0), records.count - 1) } ?? 0
		let id = records[index].id

		if extending {
			selection.ids.insert(id)
			selection.cursor = id
		} else {
			selection.select(id)
		}
	}

	private func setPinned(_ targets: [MeasurementRecord], _ isPinned: Bool) {
		for target in targets {
			target.isPinned = isPinned
		}

		history.save()
	}

	private func clearSelection() {
		selection = HistorySelection()
	}

	private func deleteSelection() {
		onDelete(selectedRecords)
	}
}

/// A row's part of its day's card, so a day's rows make one card while the list builds them one at a time: the card's
/// padding at the day's first and last rows, and the card behind the row, with the card's corners, hairline and
/// shadow only along the day's outer edges.
private struct DayCardSlice: ViewModifier {
	let isFirst: Bool
	let isLast: Bool

	/// How far the card's shadow reaches past its edges.
	private static let shadowRoom = Spacing.small

	func body(content: Content) -> some View {
		// A row's highlight reaches past its content by the row outset, so it sits as far from the card's top and
		// bottom as from its sides.
		let inset = Spacing.large - RowMetrics.outset

		content
			.padding(.horizontal, Spacing.large)
			.padding(.top, isFirst ? inset : 0)
			.padding(.bottom, isLast ? inset : 0)
			.background {
				// The card runs on past the edges the row shares with the day's other rows, where it is cut off, so
				// its corners and hairline show only at the card's own edges.
				Color.clear
					.gpCard()
					.padding(.top, isFirst ? 0 : -CornerRadius.card)
					.padding(.bottom, isLast ? 0 : -CornerRadius.card)
					.mask {
						Rectangle()
							.padding(.horizontal, -Self.shadowRoom)
							.padding(.top, isFirst ? -Self.shadowRoom : 0)
							.padding(.bottom, isLast ? -Self.shadowRoom : 0)
					}
			}
	}
}

/// The search field in the History header, which ⌘F focuses. It applies the text to `searchText` once typing pauses,
/// so the store is not searched on every keystroke, and at once when the field is cleared.
private struct HistorySearchField: View {
	@Binding var searchText: String
	@State private var text: String
	@FocusState private var isFocused: Bool

	init(searchText: Binding<String>) {
		_searchText = searchText
		_text = State(initialValue: searchText.wrappedValue)
	}

	var body: some View {
		HStack(spacing: Spacing.iconGap) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 12))
				.foregroundStyle(.gpTextTertiary)
				.accessibilityHidden(true)

			TextField("Search targets, locations, notes, tags", text: $text)
				.focused($isFocused)
				.onKeyPress(.escape) {
					guard !text.isEmpty else {
						return .ignored
					}

					text = ""

					return .handled
				}

			if !text.isEmpty {
				Button("Clear Search", systemImage: "xmark.circle.fill") {
					text = ""
				}
				.gpIconButtonStyle()
			}
		}
		.gpFieldWell()
		.frame(width: 280)
		.background {
			// ⌘F focuses the field.
			Button("Find") {
				isFocused = true
			}
			.keyboardShortcut("f")
			.hidden()
		}
		.task(id: text) {
			if !text.isEmpty {
				guard (try? await Task.sleep(for: .milliseconds(200))) != nil else {
					return
				}
			}

			searchText = text
		}
		.onChange(of: searchText) {
			// Cleared from outside, such as by Clear Filters.
			text = searchText
		}
	}
}

/// The filters above the list, or while runs are selected, what can be done with them.
private struct HistoryFilterBar: View {
	@Binding var filter: HistoryFilter
	let selectionCount: Int
	let onDeleteSelection: () -> Void
	let onClearSelection: () -> Void

	var body: some View {
		HStack(spacing: Spacing.small) {
			if selectionCount > 0 {
				Text(selectionCount == 1 ? "1 selected" : "\(selectionCount) selected")
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)
					.monospacedDigit()

				Spacer()

				Button("Delete", systemImage: "trash", action: onDeleteSelection)
					.gpSecondaryButtonStyle()
					.help("Delete the selected measurements (⌫)")

				Button("Done", action: onClearSelection)
					.gpGhostButtonStyle()
					.help("Clear the selection (esc)")
			} else {
				MenuField(title: "Type", selection: $filter.type, options: [.init(value: nil, title: "All Types")] + MeasurementType.allCases.map { .init(value: $0, title: $0.title) })
					.help("Show one type of measurement")

				MenuField(title: "Source", selection: $filter.source, options: HistoryFilter.Source.allCases.map { .init(value: $0, title: $0.title) })
					.help("Show runs you started, or runs of schedules")

				MenuField(title: "Period", selection: $filter.period, options: HistoryFilter.Period.allCases.map { .init(value: $0, title: $0.title) })
					.help("Show measurements from this period")

				Toggle("Pinned", isOn: $filter.pinnedOnly)
					.toggleStyle(.gpCheckbox)
					.padding(.leading, Spacing.small)
					.help("Show only pinned measurements")

				Toggle("With failures", isOn: $filter.failuresOnly)
					.toggleStyle(.gpCheckbox)
					.padding(.leading, Spacing.small)
					.help("Show only measurements in which probes failed")

				Spacer()

				if filter.hasFilters {
					Button("Clear Filters") {
						let searchText = filter.searchText
						filter = HistoryFilter()
						filter.searchText = searchText
					}
					.gpGhostButtonStyle()
				}
			}
		}
		.frame(height: ControlMetrics.height(for: .regular))
	}
}
