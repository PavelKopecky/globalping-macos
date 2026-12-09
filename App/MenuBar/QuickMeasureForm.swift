import GlobalpingKit
import SwiftUI

/// The menu bar panel's measurement form: the type, the target with the Run button, and the location with the
/// composer's suggestions beside the probe count. Return in any field runs it, as does ⌘↩. Problems with a field show
/// in one line beneath the fields; others in a banner.
struct QuickMeasureForm: View {
	@Binding var draft: MeasurementDraft
	let failure: RunFailure?
	let runPhase: RunButton.Phase
	let suggestionIndex: LocationSuggestionIndex?
	let maximumProbes: Int
	/// Changes each time the target field should take the keyboard, such as when the panel opens.
	let focusTrigger: Int
	var onRun: () -> Void
	var onStop: () -> Void
	var onDismissFailure: () -> Void

	@FocusState private var isTargetFocused: Bool

	var body: some View {
		let messages = failure?.fieldMessages ?? [:]

		VStack(alignment: .leading, spacing: Spacing.small) {
			SegmentedControl(
				title: "Measurement type",
				selection: $draft.type,
				options: MeasurementType.allCases.map { .init(value: $0, title: $0.title, help: $0.summary) }
			)
			.padding(.bottom, Spacing.xSmall)

			HStack(spacing: Spacing.small) {
				TextField("Target", text: $draft.target, prompt: Text("Hostname or IP").foregroundStyle(.gpTextTertiary))
					.labelsHidden()
					.focused($isTargetFocused)
					.gpFieldWell(isInvalid: messages[.target] != nil)
					.onSubmit(onRun)
					.help(MeasurementFieldHelp.target)

				RunButton(phase: runPhase, width: 88, onRun: onRun, onStop: onStop)
			}

			HStack(spacing: Spacing.small) {
				LocationField(text: $draft.location, index: suggestionIndex, isInvalid: messages[.location] != nil, suggestionsMaxHeight: 240, onSubmit: onRun)
					.help(MeasurementFieldHelp.location)

				Text("Probes")
					.font(.gpFieldLabel)
					.foregroundStyle(.gpTextSecondary)
					.accessibilityHidden(true)

				NumberField(title: "Probes", value: $draft.limit, range: 1...maximumProbes, isInvalid: messages[.limit] != nil, width: 64)
					.onSubmit(onRun)
					.help(MeasurementFieldHelp.probes(upTo: maximumProbes))
			}
			// Lets the location suggestions open over what follows.
			.zIndex(1)

			if let message = MeasurementDraft.Field.allCases.lazy.compactMap({ messages[$0] }).first {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
					FailureDot()

					Text(message)
						.font(.gpSubLabel)
						.foregroundStyle(.gpFailure)
						.fixedSize(horizontal: false, vertical: true)
				}
				.gpRevealTransition()
			}

			if let failure, let banner = FailureBanner.Content(failure) {
				FailureBanner(content: banner, onDismiss: onDismissFailure)
					.padding(.top, Spacing.xSmall)
					.gpRevealTransition()
			}
		}
		.controlSize(.regular)
		.gpAnnouncesFailure(failure.flatMap(FailureBanner.Content.init))
		.onChange(of: focusTrigger, initial: true) {
			isTargetFocused = true
		}
	}
}
