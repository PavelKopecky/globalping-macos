import GlobalpingKit
import SwiftData
import SwiftUI

/// A schedule's page: how it stands, its headline figure over time, its settings and its runs, each of which opens
/// in the history's record view; with Run Now, Pause or Resume, Edit and Delete.
struct ScheduleDetailView: View {
	let schedule: Schedule
	let onBack: () -> Void
	let onOpenRun: (UUID) -> Void
	let edit: (ScheduleEditorRequest) -> Void

	@Environment(ScheduleRunner.self) private var runner
	@State private var range = ScheduleTrendRange.day
	@State private var runLimit = 50
	@State private var isConfirmingDelete = false

	var body: some View {
		let health = ScheduleHealth(schedule, isRunning: runner.isRunning(schedule), hold: runner.hold)

		PageScrollView {
			header(health)

			AnnotationLine(item: schedule)
				.padding(.top, Spacing.medium)
				.padding(.bottom, Spacing.large)

			VStack(alignment: .leading, spacing: Spacing.card) {
				if let banner = banner(health) {
					FailureBanner(content: banner)
				}

				ScheduleTrendCard(schedule: schedule, range: $range)

				ScheduleSettingsCard(schedule: schedule)

				ScheduleRunsCard(scheduleID: schedule.id, limit: $runLimit, onOpen: onOpenRun)
					.id(runLimit)
			}
		}
		.gpBackOnEscape(perform: onBack)
		.confirmationDialog("Delete “\(schedule.displayName)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
			Button("Delete Schedule and Its Runs", role: .destructive) {
				delete(keepingRuns: false)
			}

			Button("Delete Schedule, Keep Runs") {
				delete(keepingRuns: true)
			}

			Button("Cancel", role: .cancel) {}
		} message: {
			Text("Its runs can stay in the history as measurements of their own.")
		}
	}

	private func header(_ health: ScheduleHealth) -> some View {
		PageHeader(title: schedule.displayName) {
			Button("Back to Schedules", systemImage: "chevron.left", action: onBack)
				.gpGhostButtonStyle(iconOnly: true)
				.keyboardShortcut("[", modifiers: .command)
				.help("Back to the schedules (⌘[)")
		} accessory: {
			HStack(spacing: Spacing.small) {
				StatusChip(health.title, kind: health.kind)
					.help(health.detail ?? "")

				Button("Edit", systemImage: "slider.horizontal.3") {
					edit(.editing(schedule))
				}
				.gpGhostButtonStyle()
				.help("Change the measurement, interval or alerts")

				Button("Delete", systemImage: "trash") {
					isConfirmingDelete = true
				}
				.gpGhostButtonStyle()
				.help("Delete this schedule")

				Button(schedule.isEnabled ? "Pause" : "Resume", systemImage: schedule.isEnabled ? "pause.fill" : "play.fill") {
					runner.setEnabled(!schedule.isEnabled, for: schedule)
				}
				.gpSecondaryButtonStyle()
				.help(schedule.isEnabled ? "Stop running this schedule until you resume it" : "Run this schedule again")

				Button("Run Now", systemImage: "arrow.clockwise") {
					runner.runNow(schedule)
				}
				.gpSecondaryButtonStyle()
				.disabled(runner.isRunning(schedule))
				.help("Run it now; the interval starts over from this run")
			}
		}
	}

	/// What stopped the schedule or its latest run.
	private func banner(_ health: ScheduleHealth) -> FailureBanner.Content? {
		switch health {
			case .paused(let reason?):
				FailureBanner.Content(title: "Globalping paused this schedule", message: reason + " Resume it when it can run again.", systemImage: "pause.circle.fill")
			case .failed(let message):
				FailureBanner.Content(title: "The latest run failed", message: message, systemImage: "exclamationmark.triangle.fill")
			case .waitingForSignIn:
				FailureBanner.Content(title: "Waiting for you to sign in again", message: "No schedule runs until you sign in again on the Account screen, or sign out to run them without an account.", systemImage: "person.crop.circle.badge.exclamationmark")
			default:
				nil
		}
	}

	private func delete(keepingRuns: Bool) {
		runner.delete(schedule, keepingRuns: keepingRuns)
		onBack()
	}
}

/// What a schedule measures, how often and on which probes, its alert rules and its tests.
private struct ScheduleSettingsCard: View {
	let schedule: Schedule

	var body: some View {
		SectionCard("Settings") {
			TimelineView(.periodic(from: .now, by: 30)) { context in
				Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.small) {
					row("Measures", measures)
					row("From", from)
					row("Runs", runs(now: context.date))
					row("Alerts", alerts)
					row("Tests", tests)
				}
			}
		}
	}

	private func row(_ title: String, _ value: String) -> some View {
		GridRow {
			Text(title)
				.font(.gpFieldLabel)
				.foregroundStyle(.gpTextSecondary)
				.gridColumnAlignment(.trailing)

			Text(value)
				.font(.gpBody)
				.foregroundStyle(.gpTextPrimary)
				.textSelection(.enabled)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var measures: String {
		guard let template = schedule.template else {
			return "–"
		}

		return "\(template.type.title) · \(template.targets.joined(separator: " vs "))"
	}

	private var from: String {
		guard let template = schedule.template else {
			return "–"
		}

		let location = template.location.trimmingCharacters(in: .whitespaces)
		let probes = template.limit == 1 ? "1 probe" : "up to \(template.limit) probes"
		let reuse = schedule.reusesProbes ? "the same probes each run" : "probes selected anew each run"

		return "\(location.isEmpty ? "World" : location) · \(probes) · \(reuse)"
	}

	private func runs(now: Date) -> String {
		let next = schedule.nextDueAt.map { schedule.isEnabled ? "next \($0.formatted(date: .omitted, time: .shortened)) (\(schedule.nextRunText(now: now) ?? ""))" : nil } ?? nil
		let last = schedule.lastRunAt.map { "last \($0.formatted(date: .abbreviated, time: .shortened))" }

		return [schedule.interval.title, next ?? (schedule.isEnabled ? nil : "paused"), last].compactMap(\.self).joined(separator: " · ")
	}

	private var alerts: String {
		let rules = schedule.alertRules
		let type = schedule.type ?? .ping
		let conditions = rules.conditions(applyingTo: type).sorted()

		guard !conditions.isEmpty else {
			return "None"
		}

		return conditions.map { condition in
			switch condition {
				case .loss: "packet loss above \((rules.lossAbove ?? 0).formatted()) %"
				case .latency: "\(type.latencyName) above \((rules.latencyAbove ?? 0).formatted()) ms \(rules.latencyScope == .median ? "at the median" : "on any probe")"
				case .httpStatus: "HTTP status other than 2xx"
				case .dnsAnswers: "DNS answers change"
				case .runFailed: "a run or a probe fails"
			}
		}
		.joined(separator: ", ")
		.capitalizedFirst
	}

	private var tests: String {
		guard let cost = schedule.cost else {
			return "–"
		}

		return "Up to \(ScheduleCostReadout.count(Double(cost.testsPerRun))) a run · \(ScheduleCostReadout.count(cost.testsPerHour)) an hour · \(ScheduleCostReadout.count(cost.testsPerDay)) a day"
	}
}

/// The schedule's runs, newest first, a page at a time; each opens its stored results.
private struct ScheduleRunsCard: View {
	@Binding var limit: Int
	let onOpen: (UUID) -> Void

	@Query private var runs: [MeasurementRecord]

	init(scheduleID: UUID, limit: Binding<Int>, onOpen: @escaping (UUID) -> Void) {
		_limit = limit
		self.onOpen = onOpen
		_runs = Query(.runs(of: scheduleID, newestFirst: true, limit: limit.wrappedValue))
	}

	var body: some View {
		SectionCard("Runs") {
			if runs.isEmpty {
				Text("No runs yet.")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
			} else {
				let now = Date.now

				VStack(spacing: 0) {
					ForEach(runs) { record in
						HistoryRow(record: record, now: now, showsSchedule: false)
							.gpOpensOnActivation {
								onOpen(record.id)
							}
							.gpRowSeparator(isFirst: record.id == runs.first?.id)
					}

					if runs.count >= limit {
						Button("Show More") {
							limit += 100
						}
						.gpGhostButtonStyle()
						.padding(.top, Spacing.small)
					}
				}
				.padding(.vertical, -Spacing.small)
			}
		}
	}
}
