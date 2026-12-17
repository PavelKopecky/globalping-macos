import GlobalpingKit
import SwiftData
import SwiftUI

/// A recorded run opened from the history or a schedule's page: the other runs of its Run Again chain or the schedule
/// that ran it, and its stored results in the result views, whose header has its tags, note and actions. While the run is still the latest
/// one of New Measurement, its live results show instead.
///
/// Keep the view for every run of one chain, as the history does by keying it with the record's `groupID`: another
/// run opened from the chain then keeps the page where it was scrolled, and only the results change.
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
	let onRunAgain: (MeasurementRecord, _ onSameProbes: Bool) -> Void
	let onDelete: () -> Void

	@Environment(MeasurementSession.self) private var session
	@Environment(MainWindowRouter.self) private var router
	/// The stored run last decoded, off the main actor once per record and saved state.
	@State private var decoded: DecodedRun?

	var body: some View {
		let shown = shownRun

		PageScrollView {
			header(showsRecordActions: lacksResults(shown.run, of: shown.record))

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

			// Keyed by the run, so its results start with their own sort and open rows. Another run's replace them in a
			// stack of their own, so the two share their place rather than the page holding both, one below the other.
			ZStack(alignment: .top) {
				results(shown.run, of: shown.record)
					.id(shown.record.id)
					.gpReplacementTransition()
			}
		}
		.gpBackOnEscape(perform: onBack)
		.task(id: savedState) {
			let stored = record.storedRun
			let run = await Task.detached(priority: .userInitiated) { stored.run }.value

			guard !Task.isCancelled else {
				return
			}

			decoded = DecodedRun(record: record, run: run)
		}
	}

	/// The run the results show, with its record: the live run while the record is New Measurement's latest, else the
	/// stored run as last decoded. Until another run of the chain opened here is decoded, the results of the one open
	/// before stay, with that run's own record, so the page neither empties nor shows one run's results as another's.
	private var shownRun: (record: MeasurementRecord, run: StoredRunState) {
		let shownRecord = session.runID == record.id ? record : decoded?.record ?? record

		// Only the record of the latest run reads the run, which changes with every snapshot.
		if session.runID == shownRecord.id {
			return (shownRecord, session.run.map(StoredRunState.loaded) ?? .loading)
		}

		guard let decoded else {
			return (shownRecord, .loading)
		}

		return (shownRecord, decoded.run.map(StoredRunState.loaded) ?? .unreadable)
	}

	/// Whether the result views can't show, whose header has the record's tags, note and More menu: only the run's
	/// figures are kept, or its results can't be read.
	private func lacksResults(_ run: StoredRunState, of shownRecord: MeasurementRecord) -> Bool {
		if case .unreadable = run {
			true
		} else {
			shownRecord.isSummaryOnly && session.runID != shownRecord.id
		}
	}

	/// - Parameter showsRecordActions: Whether the More menu is here, as there are no results to show it.
	private func header(showsRecordActions: Bool) -> some View {
		PageHeader(title: title) {
			Button("Back", systemImage: "chevron.left", action: onBack)
				.gpGhostButtonStyle(iconOnly: true)
				.keyboardShortcut("[", modifiers: .command)
				.help(backHelp)
		} accessory: {
			if showsRecordActions {
				RecordMoreMenu(record: record, onDelete: onDelete)
			}
		}
	}

	/// The run's results, with what is missing from them, by the record they belong to.
	private func results(_ run: StoredRunState, of shownRecord: MeasurementRecord) -> some View {
		let isLive = session.runID == shownRecord.id
		let stop: (() -> Void)? = isLive ? { session.stop() } : nil

		return VStack(alignment: .leading, spacing: 0) {
			if shownRecord.status == .incomplete {
				FailureBanner(content: FailureBanner.Content(
					title: "Some results are missing",
					message: "Globalping no longer had the rest when the app came back to this measurement, or a compared target was never measured.",
					systemImage: "exclamationmark.circle.fill"
				))
				.padding(.bottom, Spacing.card)
			}

			if shownRecord.isSummaryOnly, !isLive {
				// Its results were dropped; `run` holds only the requests as sent.
				VStack(alignment: .leading, spacing: Spacing.medium) {
					AnnotationLine(item: shownRecord)

					HStack(spacing: Spacing.medium) {
						HistoryFigures(record: shownRecord)

						HistoryLoss(record: shownRecord)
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
					record: shownRecord,
					onRunAgain: { onRunAgain(shownRecord, $0) },
					onStop: stop,
					onDelete: onDelete
				)
				.padding(.top, Spacing.large)
			} else if case .unreadable = run {
				VStack(alignment: .leading, spacing: Spacing.medium) {
					AnnotationLine(item: shownRecord)

					Text("These results can’t be read.")
						.font(.gpBody)
						.foregroundStyle(.gpTextSecondary)
				}
				.padding(.top, Spacing.large)
			}
		}
	}

	/// Changes when another run opens here and whenever the record's results are saved again, such as when a resumed
	/// or finished run gets the rest of its results.
	private var savedState: String {
		"\(record.id) \(record.statusRawValue) \(record.results?.json.count ?? 0) \(record.measurementIDs.count)"
	}
}

/// What the results show: decoding until the run has been read, then the run, or that it can't be read.
private enum StoredRunState {
	case loading
	case loaded(MeasurementRun)
	case unreadable
}

/// A record's stored run once decoded: the run, or `nil` when it can't be read.
private struct DecodedRun {
	let record: MeasurementRecord
	let run: MeasurementRun?
}

/// The More menu of a recorded run: pinning it, and deleting it where `onDelete` is given.
struct RecordMoreMenu: View {
	@Bindable var record: MeasurementRecord
	var onDelete: (() -> Void)?

	@Environment(MeasurementHistory.self) private var history

	var body: some View {
		let pin = DropdownEntry.action(record.isPinned ? "Unpin" : "Pin", systemImage: record.isPinned ? "pin.slash" : "pin") {
			record.isPinned.toggle()
			history.save()
		}
		let delete = onDelete.map { [.divider, DropdownEntry.action("Delete Measurement", systemImage: "trash", isDestructive: true, perform: $0)] }

		GhostMenu(title: "More", systemImage: "ellipsis", isIconOnly: true, entries: [pin] + (delete ?? []))
			.help(record.isPinned ? "Unpin, so the history’s retention can delete this measurement" : "Pin, to keep this measurement whatever the history’s retention")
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
/// checked and the others open on click.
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
						let isCurrent = run.id == record.id

						ChainRow(run: run, number: index + 1, isCurrent: isCurrent) {
							onOpen(run.id)
						}
						// The open run's fill draws its edges, so neither it nor the row after it has a hairline.
						.gpRowSeparator(isFirst: index == 0 || isCurrent || runs[index - 1].id == record.id)
					}
				}
				// The rows' own padding stands in for part of the card's.
				.padding(.vertical, -Spacing.small)
			}
			.padding(.bottom, Spacing.card)
		}
	}
}

/// A run of the chain: its number, when it ran and its figures, with a checkmark in a column of its own on the open
/// run, so the rows line up whichever is open.
private struct ChainRow: View {
	let run: MeasurementRecord
	let number: Int
	let isCurrent: Bool
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.medium) {
				HStack(spacing: Spacing.small) {
					Image(systemName: "checkmark")
						.font(.system(size: 10, weight: .semibold))
						.foregroundStyle(.gpTextPrimary)
						.frame(width: 14)
						.opacity(isCurrent ? 1 : 0)
						.accessibilityHidden(true)

					Text("#\(number)")
						.font(.gpBodyMedium)
						.monospacedDigit()
						.foregroundStyle(isCurrent ? .gpTextPrimary : .gpTextSecondary)
						.frame(width: 32, alignment: .leading)
				}

				Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
					.font(.gpBody)
					.monospacedDigit()
					.foregroundStyle(.gpTextPrimary)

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
