import GlobalpingKit
import SwiftData
import SwiftUI

/// A recorded run opened from the history or a schedule's page: its tags and notes, the other runs of its Run Again
/// chain or the schedule that ran it, and its stored results in the result views. While the run is still the latest
/// one of New Measurement, its live results show instead.
struct HistoryRecordView: View {
	let record: MeasurementRecord
	/// The page's title: the screen it was opened from.
	var title = "History"
	var backHelp = "Back to the history (⌘[)"
	/// Whether a schedule run shows the schedule it belongs to, with the way to its page.
	var linksSchedule = true
	let onBack: () -> Void
	/// Opens another record, such as another run of the same chain.
	let onOpen: (UUID) -> Void
	let onRunAgain: (MeasurementRecord) -> Void
	let onDelete: () -> Void

	@Environment(MeasurementSession.self) private var session
	@Environment(MeasurementHistory.self) private var history
	@Environment(MainWindowRouter.self) private var router
	/// The stored run, decoded off the main actor once per saved state of the record.
	@State private var storedRun = StoredRunState.loading

	var body: some View {
		// Only the record of the latest run reads the run, which changes with every snapshot.
		let isLive = session.runID == record.id
		let run: StoredRunState = isLive ? session.run.map(StoredRunState.loaded) ?? .loading : storedRun

		PageScrollView {
			header
	
			RecordNotesCard(record: record)
				.padding(.bottom, Spacing.card)

			if record.isScheduled {
				if linksSchedule, let schedule = record.schedule {
					RecordScheduleCard(schedule: schedule) {
						router.pending = .schedule(schedule.id)
					}
					.padding(.bottom, Spacing.card)
				}

				if let renewal = record.probeRenewal {
					FailureBanner(content: FailureBanner.Content(title: "New probes", message: renewal.message, systemImage: "arrow.triangle.2.circlepath"))
						.padding(.bottom, Spacing.card)
				}
			} else {
				RecordChainCard(record: record, onOpen: onOpen)
			}

			if record.status == .incomplete {
				FailureBanner(content: FailureBanner.Content(
					title: "Some results are missing",
					message: "The app stopped following this measurement before it finished, and Globalping no longer had the rest.",
					systemImage: "exclamationmark.circle.fill"
				))
				.padding(.bottom, Spacing.card)
			}

			results(run, isLive: isLive)
		}
		.gpBackOnEscape(perform: onBack)
		.task(id: savedState) {
			let stored = record.storedRun
			let run = await Task.detached(priority: .userInitiated) { stored.run }.value

			guard !Task.isCancelled else {
				return
			}

			storedRun = run.map(StoredRunState.loaded) ?? .unreadable
		}
	}

	private var header: some View {
		PageHeader(title: title) {
			Button("Back", systemImage: "chevron.left", action: onBack)
				.gpGhostButtonStyle(iconOnly: true)
				.keyboardShortcut("[", modifiers: .command)
				.help(backHelp)
		} accessory: {
			HStack(spacing: Spacing.small) {
				Button(record.isPinned ? "Unpin" : "Pin", systemImage: record.isPinned ? "pin.slash" : "pin") {
					record.isPinned.toggle()
					history.save()
				}
				.gpGhostButtonStyle()
				.help(record.isPinned ? "Let the history’s retention delete this measurement" : "Keep this measurement whatever the history’s retention")

				Button("Delete", systemImage: "trash", action: onDelete)
					.gpGhostButtonStyle()
					.help("Delete this measurement from the history")
			}
		}
	}

	@ViewBuilder
	private func results(_ run: StoredRunState, isLive: Bool) -> some View {
		let stop: (() -> Void)? = isLive ? { session.stop() } : nil

		if record.isSummaryOnly, !isLive {
			// Its results were dropped; `run` holds only the requests as sent.
			VStack(alignment: .leading, spacing: Spacing.medium) {
				HStack(spacing: Spacing.medium) {
					HistoryFigures(record: record)

					HistoryLoss(record: record)
				}

				Text("Only this run’s figures are kept: scheduled runs keep their full results for \(ScheduleRetention.fullResultsDays) days. Pin a run to keep all of it.")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
			}
			.padding(.top, Spacing.large)
		} else if case .loaded(let run) = run {
			MeasurementResultsView(
				run: run,
				isRunning: isLive && session.isRunning,
				comparisonFailure: isLive ? session.comparisonFailure : nil,
				pollingFailure: isLive ? session.pollingFailure : nil,
				onRunAgain: { onRunAgain(record) },
				onStop: stop
			)
			.id(run.id)
			.padding(.top, Spacing.large)
		} else if case .unreadable = run {
			Text("These results can’t be read.")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.padding(.top, Spacing.large)
		}
	}

	/// Changes whenever the record's results are saved again, such as when a resumed run finishes.
	private var savedState: String {
		"\(record.statusRawValue) \(record.results?.json.count ?? 0) \(record.measurementIDs.count)"
	}
}

/// A record's stored run: decoding until it has been read, then the run, or that it can't be read.
private enum StoredRunState {
	case loading
	case loaded(MeasurementRun)
	case unreadable
}

/// The record's tags and notes. Notes are saved when editing ends.
private struct RecordNotesCard: View {
	/// Fits a tag chip, so adding the first tag doesn't move anything; one line of notes matches it.
	private static let rowHeight: CGFloat = 22

	@Bindable var record: MeasurementRecord

	@Environment(MeasurementHistory.self) private var history
	@State private var notes = ""
	@State private var newTag = ""
	@FocusState private var isEditingNotes: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.medium) {
			HStack(spacing: Spacing.small) {
				Text("Tags")
					.font(.gpFieldLabel)
					.foregroundStyle(.gpTextSecondary)
					.frame(width: 44, alignment: .leading)

				ForEach(record.tags, id: \.self) { tag in
					HStack(spacing: 2) {
						TagChip(tag)

						Button("Remove \(tag)", systemImage: "xmark") {
							record.tags.removeAll { $0 == tag }
							commit()
						}
						.font(.system(size: 8, weight: .bold))
						.gpIconButtonStyle(width: 16, height: 18)
					}
				}

				TextField("Add a tag", text: $newTag)
					.textFieldStyle(.plain)
					.font(.gpBody)
					.frame(minWidth: 80, maxWidth: 160)
					.onSubmit(addTag)
					.help("Type a tag and press Return")
			}
			.frame(minHeight: Self.rowHeight)

			Hairline(.row)

			HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
				Text("Notes")
					.font(.gpFieldLabel)
					.foregroundStyle(.gpTextSecondary)
					.frame(width: 44, alignment: .leading)

				TextField("Add notes about this measurement", text: $notes, axis: .vertical)
					.textFieldStyle(.plain)
					.font(.gpBody)
					.lineLimit(1 ... 8)
					.focused($isEditingNotes)
					.onSubmit(saveNotes)
			}
			.frame(minHeight: Self.rowHeight)
		}
		.padding(.horizontal, Spacing.card)
		.padding(.vertical, Spacing.large)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
		.onAppear {
			notes = record.notes
		}
		.onChange(of: isEditingNotes) {
			if !isEditingNotes {
				saveNotes()
			}
		}
		.onDisappear(perform: saveNotes)
	}

	private func addTag() {
		let tags = newTag.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
		newTag = ""

		for tag in tags where !record.tags.contains(tag) {
			record.tags.append(tag)
		}

		commit()
	}

	private func saveNotes() {
		// The record may be gone, such as when Delete was clicked while editing.
		guard !record.isDeleted, record.modelContext != nil else {
			return
		}

		let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)

		guard trimmed != record.notes else {
			return
		}

		record.notes = trimmed
		commit()
	}

	private func commit() {
		record.updateSearchText()
		history.save()
	}
}

/// The schedule a run belongs to, with the way to its page.
private struct RecordScheduleCard: View {
	let schedule: Schedule
	let onOpen: () -> Void

	var body: some View {
		HStack(spacing: Spacing.medium) {
			Image(systemName: "calendar.badge.clock")
				.font(.system(size: 14))
				.foregroundStyle(.gpTextSecondary)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text("Run of \(schedule.displayName)")
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)

				Text(schedule.summary)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
			}

			Spacer(minLength: Spacing.medium)

			Button("Open Schedule", action: onOpen)
				.gpGhostButtonStyle()
		}
		.padding(.horizontal, Spacing.card)
		.padding(.vertical, Spacing.medium)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
	}
}

/// The runs of the record's Run Again chain, oldest first, when there is more than this one; the open run is
/// marked and the others open on click.
private struct RecordChainCard: View {
	let record: MeasurementRecord
	let onOpen: (UUID) -> Void

	@Query private var runs: [MeasurementRecord]

	init(record: MeasurementRecord, onOpen: @escaping (UUID) -> Void) {
		self.record = record
		self.onOpen = onOpen

		let groupID = record.groupID
		_runs = Query(filter: #Predicate { $0.groupID == groupID }, sort: \.createdAt)
	}

	var body: some View {
		if runs.count > 1 {
			SectionCard("Runs of this measurement") {
				VStack(spacing: 0) {
					ForEach(Array(runs.enumerated()), id: \.element.id) { index, run in
						ChainRow(run: run, number: index + 1, isCurrent: run.id == record.id) {
							onOpen(run.id)
						}
						.gpRowSeparator(isFirst: index == 0)
					}
				}
			}
			.padding(.bottom, Spacing.card)
		}
	}
}

private struct ChainRow: View {
	let run: MeasurementRecord
	let number: Int
	let isCurrent: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.medium) {
				Text("#\(number)")
					.font(.gpBodyMedium)
					.monospacedDigit()
					.foregroundStyle(isCurrent ? .gpTextPrimary : .gpTextSecondary)
					.frame(width: 32, alignment: .leading)

				Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
					.font(.gpBody)
					.monospacedDigit()
					.foregroundStyle(.gpTextPrimary)

				if isCurrent {
					Text("Open")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextTertiary)
				}

				Spacer(minLength: Spacing.medium)

				HistoryStatusLabel(record: run)
					.frame(width: 112, alignment: .trailing)

				HistoryLoss(record: run)

				HistoryFigures(record: run)
			}
			.gpListRow(height: 40, isSelected: isCurrent)
		}
		.gpRowButtonStyle()
		// The open run is marked, not dimmed as a disabled button would be.
		.allowsHitTesting(!isCurrent)
		.accessibilityAddTraits(isCurrent ? .isSelected : [])
	}
}
