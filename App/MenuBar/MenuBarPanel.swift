import AppKit
import GlobalpingKit
import SwiftData
import SwiftUI

/// The menu bar window: a quick measurement with its results filling in, the last few runs, the hour's tests and
/// credits, the schedules at a glance, and the way to the main window, Settings and Quit. It sits on the main
/// window's backdrop, so its fields and cards look as they do there. Its changes animate here, for the whole panel,
/// so nothing in it jumps while another part moves. Escape closes it.
struct MenuBarPanel: View {
	@Environment(GlobalpingService.self) private var service
	@Environment(MeasurementSession.self) private var session
	@Environment(MainWindowRouter.self) private var router
	@Environment(MenuBarPanelController.self) private var panel
	@Environment(ScheduleRunner.self) private var scheduleRunner
	@Query(.allSchedules) private var schedules: [Schedule]
	@Environment(\.openSettings) private var openSettings

	static let width: CGFloat = 380
	static let cornerRadius: CGFloat = 16

	var body: some View {
		@Bindable var session = session

		VStack(alignment: .leading, spacing: Spacing.large) {
			Image("Logo")
				.resizable()
				.scaledToFit()
				.frame(height: 18)
				.accessibilityLabel("Globalping")

			QuickMeasureForm(
				draft: $session.quickDraft,
				failure: session.failure(from: .quickMeasure),
				runPhase: session.runPhase(for: .quickMeasure),
				suggestionIndex: service.suggestionIndex,
				maximumProbes: service.maximumProbeLimit,
				focusTrigger: panel.presentations,
				onRun: run,
				onStop: session.stop,
				onDismissFailure: { session.clearFailure(from: .quickMeasure) }
			)
			// Lets the location suggestions open over the results and the recent runs.
			.zIndex(1)

			if let run = session.quickRun {
				QuickResultCard(
					run: run,
					isRunning: session.isRunning,
					comparisonFailure: session.comparisonFailure,
					pollingFailure: session.pollingFailure,
					onOpen: { show(.history(record: run.id)) },
					onSchedule: { show(.editSchedule(.repeating(run))) },
					onDismiss: session.dismissQuickRun
				)
				.gpRevealTransition()
			}

			MenuBarRecentRuns { id in
				show(.history(record: id))
			} onRunAgain: { record, onSameProbes in
				session.rerun(record, onSameProbes: onSameProbes, from: .quickMeasure)
			}

			Hairline(.rule)

			MenuBarStatus(
				tests: AllowanceSummary(draft: session.quickDraft, service: service, showsCredits: false),
				schedules: SchedulesGlance(schedules, runner: scheduleRunner),
				onOpenAccount: { show(.account) },
				onOpenSchedules: { show(.schedule($0)) }
			)

			Hairline(.rule)

			footer
		}
		.padding(Spacing.large)
		.frame(width: Self.width)
		.gpEndsEditingOnClick()
		.gpAnimation(Motion.reveal, value: session.quickRun?.id)
		.gpAnimation(Motion.reveal, value: session.failure(from: .quickMeasure))
		.gpAnimation(Motion.reveal, value: session.quickRun?.probeRows.count)
		.background {
			Color.gpPage
		}
		.clipShape(.rect(cornerRadius: Self.cornerRadius))
		.overlay {
			RoundedRectangle(cornerRadius: Self.cornerRadius)
				.strokeBorder(.gpCardBorder)
		}
		.onExitCommand(perform: panel.close)
		.task {
			await service.loadProbes()
		}
		.refreshesAllowance(service, on: panel.presentations)
	}

	private var footer: some View {
		HStack(spacing: Spacing.xSmall) {
			Button("Open Globalping", systemImage: "macwindow") {
				show(nil)
			}
			.keyboardShortcut("o")
			.help("Open the main window (⌘O)")

			Button("Settings", systemImage: "gearshape") {
				panel.close()
				DockIconPolicy.activateForWindow()
				openSettings()
			}
			.keyboardShortcut(",")
			.help("Open Settings (⌘,)")

			Spacer()

			Button("Quit", systemImage: "power") {
				NSApp.terminate(nil)
			}
			.keyboardShortcut("q")
			.help("Quit Globalping (⌘Q)")
		}
		.gpGhostButtonStyle()
		// The ghost buttons' wash reaches past the text, to the panel's padding.
		.padding(.horizontal, -Spacing.small)
	}

	private func run() {
		session.start(from: .quickMeasure)
	}

	/// Closes the panel and brings up the main window, on `route` if given.
	private func show(_ route: MainWindowRoute?) {
		panel.close()
		router.show(route)
	}
}

/// The hour's tests with their meter, the credits once signed in, and the schedules. While the account needs signing
/// in again, that shows instead of the tests, with the way to the Account screen.
private struct MenuBarStatus: View {
	/// The hour's tests for the quick measurement, which turn the meter red when they aren't enough for it.
	let tests: AllowanceSummary
	let schedules: SchedulesGlance
	var onOpenAccount: () -> Void
	/// Opens a schedule's page, or the list for `nil`.
	var onOpenSchedules: (UUID?) -> Void

	/// The height of the small buttons some rows have, so every row is as tall, with a button or without.
	private static let rowHeight = ControlMetrics.height(for: .small)

	var body: some View {
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.medium, verticalSpacing: Spacing.xSmall) {
			GridRow {
				label("Tests")

				HStack(spacing: Spacing.small) {
					if tests.allowance == nil && tests.signInProblem == nil && !tests.isOffline {
						Text("–")
							.font(.gpCaption)
							.foregroundStyle(.gpTextTertiary)
					} else {
						tests
					}

					Spacer(minLength: 0)

					if tests.signInProblem != nil {
						Button("Open Account", action: onOpenAccount)
							.gpSecondaryButtonStyle()
							.controlSize(.small)
					}
				}
				.frame(minHeight: Self.rowHeight)
			}

			if let credits = tests.allowance?.credits {
				GridRow {
					label("Credits")

					Text(credits.formatted())
						.font(.gpCaption)
						.monospacedDigit()
						.foregroundStyle(.gpTextSecondary)
						.frame(minHeight: Self.rowHeight)
				}
			}

			GridRow {
				label("Schedules")

				schedulesSummary
			}
		}
	}

	/// How many schedules run and when the next one is due, and the ones that need attention.
	@ViewBuilder
	private var schedulesSummary: some View {
		if schedules.count == 0 {
			Text("None")
				.font(.gpCaption)
				.foregroundStyle(.gpTextTertiary)
				.frame(minHeight: Self.rowHeight)
		} else {
			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				// Centred like the Tests row.
				HStack(spacing: Spacing.small) {
					TimelineView(.periodic(from: .now, by: 30)) { context in
						Text(schedules.overview(now: context.date))
							.foregroundStyle(.gpTextSecondary)
					}

					Spacer(minLength: 0)

					Button("Show") {
						onOpenSchedules(schedules.attentionID)
					}
					.gpGhostButtonStyle()
					.controlSize(.small)
					.help(schedules.attentionID == nil ? "Open the schedules" : "Open the schedule that needs attention")
				}
				.frame(minHeight: Self.rowHeight)

				if let attention = schedules.attention {
					HStack(spacing: Spacing.xSmall) {
						FailureDot()

						Text(attention)
							.foregroundStyle(.gpTextPrimary)
							.lineLimit(1)
							.truncationMode(.middle)
					}
				}
			}
			.font(.gpCaption)
			.monospacedDigit()
		}
	}

	private func label(_ title: String) -> some View {
		Text(title)
			.font(.gpFieldLabel)
			.foregroundStyle(.gpTextSecondary)
			.gridColumnAlignment(.leading)
	}
}

