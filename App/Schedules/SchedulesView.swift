import GlobalpingKit
import SwiftData
import SwiftUI

/// The Schedules screen: every schedule with how it stands, its latest figures, its next run and a switch to pause
/// it; a schedule's page; and a run opened from it.
struct SchedulesView: View {
	/// The schedule open in place of the list; kept by the window, so a notification can open one.
	@Binding var openedID: UUID?
	/// Opens the editor, for a new schedule or an existing one.
	let edit: (ScheduleEditorRequest) -> Void
	/// Shows New Measurement, for Run Again on a run.
	let showNewMeasurement: () -> Void

	@Environment(ScheduleRunner.self) private var runner
	@Environment(MeasurementHistory.self) private var history
	@Query(.allSchedules) private var schedules: [Schedule]

	/// The run open from the schedule's page.
	@State private var openedRunID: UUID?

	var body: some View {
		page
			.onChange(of: openedID) {
				// Another schedule or the list opened from outside, such as from a notification.
				openedRunID = nil
			}
	}

	@ViewBuilder
	private var page: some View {
		if let openedID, let schedule = schedules.first(where: { $0.id == openedID }) {
			if let openedRunID {
				ScheduleRunPage(recordID: openedRunID, schedule: schedule, onBack: { self.openedRunID = nil }, showNewMeasurement: showNewMeasurement)
			} else {
				ScheduleDetailView(schedule: schedule, onBack: close, onOpenRun: { openedRunID = $0 }, edit: edit)
					.id(schedule.id)
			}
		} else if schedules.isEmpty {
			EmptyState(
				title: "No schedules yet",
				systemImage: SidebarItem.schedules.systemImage,
				description: "Run a measurement every few minutes or hours, follow its figures over time, and get notified when results change. Use Schedule on any result, or start from scratch.",
				banner: history.couldNotOpenStore ? .historyNotOpened : nil
			) {
				Button("New Schedule", systemImage: "plus", action: newSchedule)
					.gpPrimaryButtonStyle()
					.controlSize(.large)
			}
		} else {
			list
		}
	}

	private var list: some View {
		PageScrollView {
			PageHeader(title: "Schedules") {
				Button("New Schedule", systemImage: "plus", action: newSchedule)
					.gpSecondaryButtonStyle()
					.help("Create a schedule from scratch")
			}

			if history.couldNotOpenStore {
				FailureBanner(content: .historyNotOpened)
					.padding(.bottom, Spacing.card)
			}

			TimelineView(.periodic(from: .now, by: 30)) { context in
				VStack(spacing: 0) {
					ForEach(schedules) { schedule in
						ScheduleRow(
							schedule: schedule,
							health: ScheduleHealth(schedule, isRunning: runner.isRunning(schedule), hold: runner.hold),
							now: context.date,
							onToggle: { runner.setEnabled($0, for: schedule) }
						)
						.gpOpensOnActivation {
							openedID = schedule.id
						}
						.contextMenu {
							contextMenu(for: schedule)
						}
						.accessibilityAction(named: "Run Now") {
							runner.runNow(schedule)
						}
						.accessibilityAction(named: "Edit") {
							edit(.editing(schedule))
						}
						.accessibilityAction(named: schedule.isEnabled ? "Pause" : "Resume") {
							runner.setEnabled(!schedule.isEnabled, for: schedule)
						}
						.gpRowSeparator(isFirst: schedule.id == schedules.first?.id)
					}
				}
			}
			.padding(.horizontal, Spacing.large)
			// A row's highlight reaches past its content by the row outset, so it sits as far from the card's top
			// and bottom as from its sides.
			.padding(.vertical, Spacing.large - RowMetrics.outset)
			.gpCard()

			Text("Schedules run while Globalping is open and your Mac is awake; turn on Open at Login in Settings to keep them going. After sleep, each overdue schedule runs once.")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextTertiary)
				.padding(.top, Spacing.medium)
				.padding(.horizontal, Spacing.xSmall)
		}
	}

	@ViewBuilder
	private func contextMenu(for schedule: Schedule) -> some View {
		Button("Open") {
			openedID = schedule.id
		}

		Button("Run Now") {
			runner.runNow(schedule)
		}

		Button("Edit…") {
			edit(.editing(schedule))
		}

		Button(schedule.isEnabled ? "Pause" : "Resume") {
			runner.setEnabled(!schedule.isEnabled, for: schedule)
		}
	}

	private func newSchedule() {
		edit(ScheduleEditorRequest(draft: MeasurementDraft()))
	}

	private func close() {
		openedID = nil
		openedRunID = nil
	}
}

/// One schedule in the list: its type, name and settings; how it stands; the latest run's figures; when it runs next;
/// and a switch to pause or resume it.
private struct ScheduleRow: View {
	let schedule: Schedule
	let health: ScheduleHealth
	let now: Date
	let onToggle: (Bool) -> Void

	var body: some View {
		HStack(spacing: Spacing.medium) {
			RowIconTile(systemImage: schedule.type?.systemImage ?? "calendar")

			VStack(alignment: .leading, spacing: 3) {
				Text(schedule.displayName)
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)
					.truncationMode(.middle)

				RowDetails(type: schedule.template?.type.title, details: schedule.summaryDetails)
			}
			.layoutPriority(1)

			Spacer(minLength: Spacing.medium)

			if let lastRunID = schedule.lastRunID {
				// The latest run's figures, as the history list shows them.
				RecordLookup(id: lastRunID) { record in
					HStack(spacing: Spacing.medium) {
						HistoryLoss(record: record)

						HistoryFigures(record: record)
					}
				}
			}

			StatusChip(health.title, kind: health.kind)
				.help(health.detail ?? "")
				.frame(width: 150, alignment: .leading)

			Text(schedule.nextRunText(now: now) ?? "–")
				.font(.gpBody)
				.monospacedDigit()
				.foregroundStyle(.gpTextSecondary)
				.frame(width: 76, alignment: .trailing)
				.help(schedule.nextDueAt.map { "Next run \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Paused")

			Toggle("Run \(schedule.displayName)", isOn: Binding { schedule.isEnabled } set: { onToggle($0) })
				.toggleStyle(.switch)
				.controlSize(.small)
				.labelsHidden()
				.help(schedule.isEnabled ? "Pause this schedule" : "Resume this schedule")
				// Combined into the row, the switch would make the row read as a checkbox; the row's Pause and Resume
				// actions stand in for it.
				.accessibilityHidden(true)
		}
		.gpListRow(height: HistoryRow.height)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
	}
}

/// A schedule's run opened from its page, in the history's record view, with the way back to the schedule.
private struct ScheduleRunPage: View {
	let recordID: UUID
	let schedule: Schedule
	let onBack: () -> Void
	let showNewMeasurement: () -> Void

	@Environment(MeasurementHistory.self) private var history
	@Environment(MeasurementSession.self) private var session
	@Environment(\.undoManager) private var undoManager

	var body: some View {
		// Back to the schedule once the run is gone, such as deleted by the history's retention.
		RecordLookup(id: recordID, onMissing: onBack) { record in
			HistoryRecordView(
				record: record,
				title: schedule.displayName,
				backHelp: "Back to the schedule (⌘[)",
				linksSchedule: false,
				onBack: onBack,
				onOpen: { _ in },
				onRunAgain: { record, onSameProbes in
					session.rerun(record, onSameProbes: onSameProbes, from: .composer)
					showNewMeasurement()
				},
				onDelete: {
					history.delete([record], undoManager: undoManager)
					onBack()
				}
			)
			// Another run, such as one opened from a notification, is read anew.
			.id(record.id)
		}
	}
}
