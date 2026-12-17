import GlobalpingKit
import SwiftData
import SwiftUI

/// Creates or edits a schedule in a sheet: the measurement with the composer's fields, how often it runs and on
/// which probes, its alert rules, and what it costs against the hourly allowance. Saving asks for permission to
/// notify, the first time.
struct ScheduleEditor: View {
	/// The editor's own typed settings, for the message of a value out of range; in the order the editor shows them.
	enum Setting: CaseIterable {
		case interval
		case lossThreshold
		case latencyThreshold
	}

	private static let intervalRange = ScheduleInterval.minimumMinutes...ScheduleInterval.maximumMinutes
	/// Loss is never above 100 %, so a threshold of 100 % or more would never alert.
	private static let lossRange = 0...99
	/// A threshold of 0 ms or less would alert on every run.
	private static let latencyRange = 1...60_000

	let request: ScheduleEditorRequest
	/// The tallest the sheet may be, to stay within its window; it scrolls what does not fit.
	let maximumHeight: CGFloat
	/// Called with the saved schedule's ID.
	let onSaved: (UUID) -> Void

	@Environment(GlobalpingService.self) private var service
	@Environment(MeasurementHistory.self) private var history
	@Environment(ScheduleRunner.self) private var runner
	@Environment(\.dismiss) private var dismiss
	@Query(.allSchedules) private var schedules: [Schedule]

	@State private var draft: MeasurementDraft
	@State private var name = ""
	@State private var intervalMinutes = 15
	@State private var isCustomInterval = false
	@State private var reusesProbes = false
	@State private var rules = ScheduleAlertRules()
	@State private var lossThreshold = 5
	@State private var latencyThreshold = 200
	@State private var failure: RunFailure?
	/// The settings out of range when saving was last tried.
	@State private var settingMessages: [Setting: String] = [:]
	@State private var showsAdvanced = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	init(request: ScheduleEditorRequest, maximumHeight: CGFloat = .infinity, onSaved: @escaping (UUID) -> Void) {
		self.request = request
		self.maximumHeight = maximumHeight
		self.onSaved = onSaved
		_draft = State(initialValue: request.draft)
		// Reusing the probes of the result a schedule is made from is what "schedule this" most often means.
		_reusesProbes = State(initialValue: request.anchorMeasurementID != nil)
	}

	private var editedSchedule: Schedule? {
		request.scheduleID.flatMap { id in schedules.first { $0.id == id } }
	}

	private var interval: ScheduleInterval {
		ScheduleInterval(minutes: intervalMinutes)
	}

	var body: some View {
		VStack(spacing: 0) {
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.card) {
					Text(request.scheduleID == nil ? "New Schedule" : "Edit Schedule")
						.font(.gpPageTitle)
						.foregroundStyle(.gpTextPrimary)

					measurementCard
						.zIndex(1)

					scheduleCard

					alertsCard

					ScheduleCostReadout(
						cost: ScheduleCost(draft: draft, interval: interval),
						othersPerHour: otherSchedulesPerHour,
						hourlyLimit: service.hourlyTestLimit,
						allowance: service.allowance,
						isSignedIn: service.account.isSignedIn
					)
				}
				.padding(Spacing.xLarge)
			}

			footer
		}
		.frame(width: 760, height: min(720, maximumHeight))
		.background(.gpPage)
		.gpEndsEditingOnClick()
		.onAppear(perform: load)
		.gpAnnouncesFailure(spokenText: saveAnnouncement)
		.onChange(of: lossThreshold) {
			if rules.lossAbove != nil {
				rules.lossAbove = Double(lossThreshold)
			}
		}
		.onChange(of: latencyThreshold) {
			if rules.latencyAbove != nil {
				rules.latencyAbove = Double(latencyThreshold)
			}
		}
		.task {
			await service.loadProbes()
			await runner.notifier.refreshStatus()
		}
	}

	// MARK: - Cards

	private var measurementCard: some View {
		let messages = failure?.fieldMessages ?? [:]

		return VStack(alignment: .leading, spacing: FormFieldMetrics.rowSpacing) {
			SegmentedControl(
				title: "Measurement type",
				// The options below change with the type, and the card's height and the form below it follow.
				selection: $draft.type.animation(Motion.reduced(Motion.reveal, reduceMotion)),
				options: MeasurementType.allCases.map { .init(value: $0, title: $0.title, systemImage: $0.systemImage, help: $0.summary) }
			)
			.padding(.bottom, Spacing.card - FormFieldMetrics.rowSpacing)

			HStack(alignment: .top, spacing: Spacing.medium) {
				FormField(title: draft.isComparison ? "Targets · compared on the same probes" : MeasurementDraft.Field.target.title, message: messages[.target]) {
					TextField("Target", text: $draft.target, prompt: Text("Hostname or IP").foregroundStyle(.gpTextTertiary))
						.labelsHidden()
						.gpFieldWell(isInvalid: messages[.target] != nil)
						.onSubmit(save)
				}

				FormField(title: MeasurementDraft.Field.location.title, message: messages[.location]) {
					LocationField(text: $draft.location, index: service.suggestionIndex, isInvalid: messages[.location] != nil, onSubmit: save)
				}

				FormField(title: MeasurementDraft.Field.limit.title, message: messages[.limit]) {
					NumberField(title: MeasurementDraft.Field.limit.title, value: $draft.limit, range: 1...service.maximumProbeLimit, message: messages[.limit])
				}
			}
			.zIndex(1)

			MeasurementOptionsForm(draft: $draft, messages: messages, showsAdvanced: $showsAdvanced)

			if let failure, let banner = FailureBanner.Content(failure) {
				FailureBanner(content: banner)
					.padding(.bottom, FormFieldMetrics.messageSlotHeight)
			}
		}
		.controlSize(.large)
		.padding([.horizontal, .top], Spacing.card)
		.padding(.bottom, Spacing.card - FormFieldMetrics.messageSlotHeight)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
	}

	private var scheduleCard: some View {
		SectionCard("Schedule") {
			Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.large) {
				GridRow {
					rowLabel("Name")

					TextField("Name", text: $name, prompt: Text(draft.targets.joined(separator: " vs ")).foregroundStyle(.gpTextTertiary))
						.labelsHidden()
						.gpFieldWell()
						.frame(maxWidth: 320)
				}

				GridRow {
					rowLabel("Runs")

					withMessage(of: .interval) {
						HStack(spacing: Spacing.small) {
							MenuField(
								title: title(of: .interval),
								selection: intervalSelection,
								options: ScheduleInterval.presets.map { .init(value: $0.minutes, title: $0.title) } + [.init(value: 0, title: "Custom…")]
							)

							if isCustomInterval {
								Text("Every")
									.font(.gpBody)
									.foregroundStyle(.gpTextSecondary)

								NumberField(title: title(of: .interval), value: $intervalMinutes, range: Self.intervalRange, message: settingMessages[.interval])

								Text("min")
									.font(.gpBody)
									.foregroundStyle(.gpTextSecondary)
							}
						}
					}
				}

				GridRow {
					rowLabel("Probes")

					VStack(alignment: .leading, spacing: Spacing.xSmall) {
						Toggle("Run on the same probes each time", isOn: $reusesProbes)
							.toggleStyle(.gpCheckbox)

						Text(probesNote)
							.font(.gpSubLabel)
							.foregroundStyle(.gpTextTertiary)
							.fixedSize(horizontal: false, vertical: true)
					}
				}
			}
		}
	}

	private var alertsCard: some View {
		SectionCard("Alerts") {
			VStack(alignment: .leading, spacing: Spacing.medium) {
				if draft.type.measuresPacketLoss {
					withMessage(of: .lossThreshold) {
						thresholdRule(.lossThreshold, isOn: lossBinding, value: $lossThreshold, range: Self.lossRange, unit: "%")
					}
				}

				withMessage(of: .latencyThreshold) {
					HStack(spacing: Spacing.small) {
						thresholdRule(.latencyThreshold, isOn: latencyBinding, value: $latencyThreshold, range: Self.latencyRange, unit: "ms")

						MenuField(
							title: "Which latency",
							selection: $rules.latencyScope,
							options: [.init(value: .median, title: "at the median"), .init(value: .anyProbe, title: "on any probe")]
						)
						.disabled(rules.latencyAbove == nil)
					}
				}

				if draft.type == .http {
					Toggle("A probe gets an HTTP status other than 2xx", isOn: $rules.httpStatusNotOK)
						.toggleStyle(.gpCheckbox)
				}

				if draft.type == .dns {
					VStack(alignment: .leading, spacing: Spacing.xSmall) {
						Toggle("The DNS answers change from the previous run", isOn: dnsAnswersBinding)
							.toggleStyle(.gpCheckbox)
							.disabled(!reusesProbes)

						if !reusesProbes {
							// Probes elsewhere, such as near another CDN node, get other answers, which would alert every run.
							Text("Needs “Run on the same probes each time”, so that runs compare the same probes’ answers.")
								.font(.gpSubLabel)
								.foregroundStyle(.gpTextTertiary)
						}
					}
				}

				Toggle("A run fails, or a probe fails or is offline", isOn: $rules.runFailed)
					.toggleStyle(.gpCheckbox)

				Text("Globalping notifies you when a run starts meeting a rule and when the runs are back to normal, not on every run.")
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)

				if runner.notifier.isDenied {
					HStack(spacing: Spacing.small) {
						FailureDot()

						Text("Notifications are off for Globalping.")
							.font(.gpBody)
							.foregroundStyle(.gpTextSecondary)

						Button("Open System Settings") {
							if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
								NSWorkspace.shared.open(url)
							}
						}
						.gpGhostButtonStyle()
					}
				}
			}
		}
	}

	private var footer: some View {
		HStack(spacing: Spacing.small) {
			Text("Schedules run while Globalping is open and your Mac is awake.")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextTertiary)

			Spacer()

			Button("Cancel", role: .cancel) {
				dismiss()
			}
			.gpSecondaryButtonStyle()
			.keyboardShortcut(.cancelAction)

			Button(request.scheduleID == nil ? "Create Schedule" : "Save", action: save)
				.gpPrimaryButtonStyle()
				.keyboardShortcut(.return, modifiers: .command)
		}
		.controlSize(.large)
		.padding(.horizontal, Spacing.xLarge)
		.padding(.vertical, Spacing.large)
		.overlay(alignment: .top) {
			Hairline(.rule)
		}
	}

	private func rowLabel(_ title: String) -> some View {
		Text(title)
			.font(.gpFieldLabel)
			.foregroundStyle(.gpTextSecondary)
			.gridColumnAlignment(.trailing)
	}

	private func thresholdRule(_ setting: Setting, isOn: Binding<Bool>, value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
		let title = self.title(of: setting)

		return HStack(spacing: Spacing.small) {
			Toggle(title, isOn: isOn)
				.toggleStyle(.gpCheckbox)

			NumberField(title: title, value: value, range: range, message: settingMessages[setting], width: 80)
				.disabled(!isOn.wrappedValue)

			Text(unit)
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
		}
	}

	/// The setting's name, as its control is labelled.
	private func title(of setting: Setting) -> String {
		switch setting {
			case .interval: "Interval"
			case .lossThreshold: "Packet loss above"
			case .latencyThreshold: "\(draft.type.latencyName.capitalizedFirst) above"
		}
	}

	/// `content` with the message of `setting` below it, while saving refuses the setting; the setting's number field
	/// reads the message to VoiceOver.
	private func withMessage(of setting: Setting, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: FormFieldMetrics.messageSpacing) {
			content()

			if let message = settingMessages[setting] {
				FieldMessage(message: message)
					.transition(.opacity)
			}
		}
		.gpAnimation(Motion.state, value: settingMessages[setting])
	}

	// MARK: - State

	private var intervalSelection: Binding<Int> {
		Binding {
			isCustomInterval ? 0 : intervalMinutes
		} set: { minutes in
			isCustomInterval = minutes == 0

			if minutes > 0 {
				intervalMinutes = minutes
			}
		}
	}

	private var lossBinding: Binding<Bool> {
		Binding { rules.lossAbove != nil } set: { rules.lossAbove = $0 ? Double(lossThreshold) : nil }
	}

	private var dnsAnswersBinding: Binding<Bool> {
		Binding { reusesProbes && rules.dnsAnswersChanged } set: { rules.dnsAnswersChanged = $0 }
	}

	private var latencyBinding: Binding<Bool> {
		Binding { rules.latencyAbove != nil } set: { rules.latencyAbove = $0 ? Double(latencyThreshold) : nil }
	}

	private var probesNote: String {
		guard reusesProbes else {
			return "Each run selects probes in the locations anew, so results come from different probes over time."
		}

		if anchorID != nil {
			return "Runs keep to the probes of \(request.scheduleID == nil ? "this result" : "earlier runs"). If they expire or go offline, a run selects new ones."
		}

		return "The first run selects the probes, and later runs reuse them. If they expire or go offline, a run selects new ones."
	}

	/// The measurement whose probes the schedule would keep: dropped when the locations or the probe count changed,
	/// since those probes no longer match them.
	private var anchorID: String? {
		let original = editedSchedule?.template ?? request.draft
		let anchor = editedSchedule?.anchorMeasurementID ?? request.anchorMeasurementID

		return draft.location == original.location && draft.limit == original.limit ? anchor : nil
	}

	private var otherSchedulesPerHour: Double {
		schedules
			.filter { $0.isEnabled && $0.id != request.scheduleID }
			.compactMap(\.cost?.testsPerHour)
			.reduce(0, +)
	}

	private func load() {
		guard let schedule = editedSchedule else {
			return
		}

		name = schedule.name
		intervalMinutes = schedule.intervalMinutes
		isCustomInterval = !schedule.interval.isPreset
		reusesProbes = schedule.reusesProbes
		rules = schedule.alertRules
		lossThreshold = Int(rules.lossAbove ?? 5)
		latencyThreshold = Int(rules.latencyAbove ?? 200)
	}

	/// The settings in use that are out of range, with what to choose instead.
	private var settingIssues: [Setting: String] {
		Self.settingIssues(
			customInterval: isCustomInterval ? intervalMinutes : nil,
			lossThreshold: draft.type.measuresPacketLoss && rules.lossAbove != nil ? lossThreshold : nil,
			latencyThreshold: rules.latencyAbove != nil ? latencyThreshold : nil
		)
	}

	/// The settings out of range, with what to choose instead, of those in use: `nil` for the preset interval and for
	/// the thresholds of rules that are off or don't apply.
	static func settingIssues(customInterval: Int?, lossThreshold: Int?, latencyThreshold: Int?) -> [Setting: String] {
		var issues: [Setting: String] = [:]

		if let customInterval, !intervalRange.contains(customInterval) {
			issues[.interval] = "Choose between \(intervalRange.lowerBound) and \(intervalRange.upperBound.formatted()) minutes (\(intervalRange.upperBound / 60) hours)."
		}

		if let lossThreshold, !lossRange.contains(lossThreshold) {
			issues[.lossThreshold] = "Choose between \(lossRange.lowerBound) and \(lossRange.upperBound) %."
		}

		if let latencyThreshold, !latencyRange.contains(latencyThreshold) {
			issues[.latencyThreshold] = "Choose between \(latencyRange.lowerBound) and \(latencyRange.upperBound.formatted()) ms."
		}

		return issues
	}

	/// What saving reads out when it is refused: the measurement's problem, or else the first setting's message after the
	/// setting's name.
	private var saveAnnouncement: String? {
		if let failure {
			return failure.formAnnouncement
		}

		return Setting.allCases.lazy.compactMap { setting in
			settingMessages[setting].map { FieldMessage.spokenText($0, of: title(of: setting)) }
		}
		.first
	}

	private func save() {
		settingMessages = settingIssues

		do {
			_ = try draft.requests(maximumLimit: service.maximumProbeLimit)
			failure = nil
		} catch {
			failure = RunFailure(error, accountKind: service.account.kind)
		}

		guard failure == nil, settingMessages.isEmpty else {
			return
		}

		let now = Date.now
		let schedule = editedSchedule ?? Schedule(createdAt: now)

		if editedSchedule == nil {
			history.container.mainContext.insert(schedule)
		}

		schedule.applyEdit(
			name: name.trimmingCharacters(in: .whitespaces),
			template: draft,
			interval: interval,
			reusesProbes: reusesProbes,
			anchorMeasurementID: anchorID,
			alertRules: rules,
			now: now
		)

		history.save()
		runner.update()

		Task {
			await runner.notifier.requestAuthorization()
		}

		dismiss()
		onSaved(schedule.id)
	}
}

extension ScheduleEditorRequest {
	/// The editor for an existing schedule, with a blank measurement if its own cannot be read.
	static func editing(_ schedule: Schedule) -> Self {
		Self(draft: schedule.template ?? MeasurementDraft(), scheduleID: schedule.id)
	}
}

/// What a schedule costs: the tests a run, an hour and a day, how all running schedules together compare with the
/// hourly allowance, and a warning when they, or one run alone, would spend credits or go over it.
struct ScheduleCostReadout: View {
	let cost: ScheduleCost
	/// The tests an hour of the other running schedules.
	let othersPerHour: Double
	let hourlyLimit: Int
	let allowance: GlobalpingService.Allowance?
	let isSignedIn: Bool

	var body: some View {
		let budget = cost.budget(withOthers: othersPerHour, hourlyLimit: hourlyLimit)

		VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
				figure(Double(cost.testsPerRun), "a run")
				figure(cost.testsPerHour, "an hour")
				figure(cost.testsPerDay, "a day")

				Spacer(minLength: 0)
			}

			Text(shareText(budget))
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.fixedSize(horizontal: false, vertical: true)

			if budget.isOverLimit {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
					Image(systemName: "exclamationmark.triangle.fill")
						.foregroundStyle(.gpFailure)
						.accessibilityHidden(true)

					Text(warningText(budget))
						.font(.gpBody)
						.foregroundStyle(.gpTextPrimary)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		}
		.padding(Spacing.card)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
		.accessibilityElement(children: .combine)
	}

	private func figure(_ value: Double, _ unit: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
			Text(Self.count(value))
				.font(.gpBodyMedium)
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)

			Text(value == 1 ? "test \(unit)" : "tests \(unit)")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
		}
	}

	private func shareText(_ budget: ScheduleCost.Budget) -> String {
		let all = othersPerHour > 0 ? "With your other schedules, \(Self.count(budget.testsPerHour))" : Self.count(budget.testsPerHour)
		let percent = (budget.shareOfLimit * 100).formatted(.number.precision(.fractionLength(0)))

		return "\(all) of the \(budget.hourlyLimit.formatted()) tests you can run an hour (\(percent) %), before measurements you run yourself. Each run uses up to one test per probe and target."
	}

	private func warningText(_ budget: ScheduleCost.Budget) -> String {
		let over = Self.count(budget.overflowPerHour)
		let runOver = budget.overflowPerRun.formatted()

		guard isSignedIn else {
			let hour = budget.overflowPerHour > 0 ? "That is \(over) tests an hour more than you can run without an account. " : ""
			let run = budget.overflowPerRun > 0 ? "One run alone uses \(runOver) tests more than you can run in an hour without an account. " : ""

			return "\(hour)\(run)Runs over the limit are refused, and the schedule pauses. Sign in for \(GlobalpingService.signedInHourlyTests) tests an hour and credits."
		}

		let hour = budget.overflowPerHour > 0 ? "That is \(over) tests an hour over your allowance, about \(Self.count(budget.overflowPerDay)) credits a day. " : ""
		let run = budget.overflowPerRun > 0 ? "One run alone uses \(runOver) tests more than your hourly allowance, so each run spends at least \(runOver) credits. " : ""
		let credits = allowance?.credits.map { "You have \($0.formatted()). " } ?? ""

		return "\(hour)\(run)\(credits)When the credits run out, the schedule pauses."
	}

	/// Whole numbers, and one decimal below ten, such as a daily schedule's 0.4 tests an hour.
	static func count(_ value: Double) -> String {
		value.formatted(.number.precision(.fractionLength(value < 10 && value.rounded() != value ? 1 : 0)))
	}
}
