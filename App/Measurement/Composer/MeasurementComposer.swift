import GlobalpingKit
import SwiftUI

/// The measurement form on one card: type, target (a second one compares), location with suggestions, probe count
/// and the type's options. ⌘↩ runs it, or stops a running measurement, and Return in a text field runs it. The screen
/// around it animates `failure` coming and going, so that what is below the card moves with it.
struct MeasurementComposer: View {
	@Binding var draft: MeasurementDraft
	let failure: RunFailure?
	let runPhase: RunButton.Phase
	let suggestionIndex: LocationSuggestionIndex?
	let maximumProbes: Int
	var onRun: () -> Void
	var onStop: () -> Void
	/// Runs the form on the latest run's probes; `nil` while there is none.
	var onRunOnSameProbes: (() -> Void)?
	var onDismissFailure: () -> Void

	@State private var showsAdvanced = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let messages = failure?.fieldMessages ?? [:]

		// Every row of fields ends with its message slot, which is most of the gap to the next row.
		VStack(alignment: .leading, spacing: FormFieldMetrics.rowSpacing) {
			typePicker
				.padding(.bottom, Spacing.card - FormFieldMetrics.rowSpacing)

			mainFields(messages: messages)
				// Lets the location suggestions open over the options below.
				.zIndex(1)

			MeasurementOptionsForm(draft: $draft, messages: messages, showsAdvanced: $showsAdvanced)

			if let failure, let banner = FailureBanner.Content(failure) {
				FailureBanner(content: banner, onDismiss: onDismissFailure)
					.padding(.top, -FormFieldMetrics.rowSpacing)
					.padding(.bottom, FormFieldMetrics.messageSlotHeight)
					.gpRevealTransition()
			}
		}
		.controlSize(.large)
		.padding([.horizontal, .top], Spacing.card)
		// The last row's message slot is most of the card's bottom padding.
		.padding(.bottom, Spacing.card - FormFieldMetrics.messageSlotHeight)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
		.gpAnnouncesFailure(spokenText: failure?.formAnnouncement)
	}

	private var typePicker: some View {
		SegmentedControl(
			title: "Measurement type",
			// The options below change with the type, and the card's height and the page below it follow.
			selection: $draft.type.animation(Motion.reduced(Motion.reveal, reduceMotion)),
			options: MeasurementType.allCases.map { .init(value: $0, title: $0.title, systemImage: $0.systemImage, help: $0.summary) }
		)
		.controlSize(.extraLarge)
	}

	private func mainFields(messages: [MeasurementDraft.Field: String]) -> some View {
		WeightedRow(spacing: Spacing.medium) {
			FormField(title: draft.isComparison ? "Targets · compared on the same probes" : MeasurementDraft.Field.target.title, message: messages[.target]) {
				TextField("Target", text: $draft.target, prompt: Text("Hostname or IP — add a second after a comma to compare").foregroundStyle(.gpTextTertiary))
					.labelsHidden()
					.gpFieldWell(isInvalid: messages[.target] != nil)
					.onSubmit(onRun)
					.help(MeasurementFieldHelp.target)
			}
			.layoutValue(key: WeightedRow.Weight.self, value: 5)

			FormField(title: MeasurementDraft.Field.location.title, message: messages[.location]) {
				LocationField(text: $draft.location, index: suggestionIndex, isInvalid: messages[.location] != nil, onSubmit: onRun)
					.help(MeasurementFieldHelp.location)
			}
			.layoutValue(key: WeightedRow.Weight.self, value: 4)

			FormField(title: MeasurementDraft.Field.limit.title, message: messages[.limit]) {
				NumberField(title: MeasurementDraft.Field.limit.title, value: $draft.limit, range: 1...maximumProbes, message: messages[.limit])
					.onSubmit(onRun)
			}
			.help(MeasurementFieldHelp.probes(upTo: maximumProbes))

			FormField {
				RunButton(phase: runPhase, width: 120, onRun: onRun, onStop: onStop, onRunOnSameProbes: onRunOnSameProbes)
			}
		}
	}
}

/// A row that gives its weighted children the width its other children leave, in proportion to their weights. All
/// children start at the top.
private struct WeightedRow: Layout {
	/// A child's share of the spare width; children without one keep their ideal width.
	struct Weight: LayoutValueKey {
		static let defaultValue: CGFloat? = nil
	}

	var spacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let widths = widths(of: subviews, in: proposal.width ?? 720)
		let height = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0

		return CGSize(width: widths.reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)), height: height)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		var x = bounds.minX

		for (subview, width) in zip(subviews, widths(of: subviews, in: bounds.width)) {
			subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: nil))
			x += width + spacing
		}
	}

	private func widths(of subviews: Subviews, in width: CGFloat) -> [CGFloat] {
		let fixed = subviews.map { $0[Weight.self] == nil ? $0.sizeThatFits(.unspecified).width : 0 }
		let totalWeight = subviews.compactMap { $0[Weight.self] }.reduce(0, +)
		let spare = max(width - fixed.reduce(0, +) - spacing * CGFloat(max(subviews.count - 1, 0)), 0)

		return zip(subviews, fixed).map { subview, fixed in
			subview[Weight.self].map { spare * $0 / max(totalWeight, 1) } ?? fixed
		}
	}
}

/// The tooltips of the measurement fields, for the composer and the menu bar's quick measure alike.
enum MeasurementFieldHelp {
	static let target = "A hostname or IP address. Add a second one after a comma to compare both on the same probes."
	static let location = "Countries, cities, regions, networks, ASNs or tags. Combine filters with “+”; separate locations with commas."

	static func probes(upTo maximum: Int) -> String {
		"How many probes to measure from, up to \(maximum)"
	}
}

extension MeasurementDraft.Field {
	/// The field's name, as the forms label it and VoiceOver reads it with the field's message.
	var title: String {
		switch self {
			case .target: "Target"
			case .location: "Location"
			case .limit: "Probes"
			case .packets: "Packets"
			case .protocol: "Protocol"
			case .port: "Port"
			case .ipVersion: "IP version"
			case .queryType: "Query"
			case .resolver: "Resolver"
			case .trace: "Trace"
			case .method: "Method"
			case .host: "Host header"
			case .path: "Path"
			case .query: "Query"
			case .headers: "Headers"
		}
	}
}
