import GlobalpingKit
import SwiftUI

/// The location field: free text sent as magic locations, with suggestions from the probes currently online for the
/// part being typed. ↑ and ↓ move through the suggestions, Tab or Return accepts one, Escape closes them; Return
/// without a new suggestion to accept submits the measurement.
struct LocationField: View {
	@Binding var text: String
	let index: LocationSuggestionIndex?
	var isInvalid = false
	/// The suggestion list's height before it scrolls; the menu bar panel has less room below the field.
	var suggestionsMaxHeight: CGFloat = 340
	var onSubmit: () -> Void

	@State private var isFocused = false
	@State private var fieldHeight: CGFloat = ControlMetrics.height(for: .large)
	/// Closed with Escape or after accepting a suggestion, until the text changes again.
	@State private var isDismissed = false
	@State private var highlighted: String?
	/// The open suggestions; empty while the list is closed. Kept in state so hovering does not rank them again.
	@State private var groups: [LocationSuggestionGroup] = []
	/// The candidates for the location's earlier `+` parts in the index they came from, kept so typing the current part
	/// only ranks them.
	@State private var candidates: (indexID: LocationSuggestionIndex.ID, value: LocationSuggestionIndex.Candidates)?

	private var trigger: SuggestionTrigger {
		SuggestionTrigger(text: text, isOpen: isFocused && !isDismissed, indexID: index?.id)
	}

	var body: some View {
		let suggestions = groups.flatMap(\.suggestions)

		CompletingTextField(text: $text, placeholder: LocationQuery.world, isFocused: $isFocused) { key in
			handle(key, suggestions: suggestions)
		}
		.gpFieldWell(isFocused: isFocused, isInvalid: isInvalid)
		.overlay(alignment: .topLeading) {
			if !groups.isEmpty {
				SuggestionPanel(groups: groups, highlighted: $highlighted, maxHeight: suggestionsMaxHeight) { suggestion in
					accept(suggestion)
				}
				.transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
				// Below the field. Padding rather than an alignment guide, which the overlay ignores inside an `if` and
				// so left the list over the text being typed.
				.padding(.top, fieldHeight + Spacing.xSmall)
			}
		}
		.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fieldHeight = $0 }
		.gpAnimation(Motion.state, value: groups.isEmpty)
		.onChange(of: text) {
			isDismissed = false
		}
		.onChange(of: trigger, initial: true) {
			groups = trigger.isOpen ? suggestionGroups() : []
		}
		.onChange(of: suggestions.map(\.id)) { _, ids in
			// The website highlights the best suggestion while the user types, so Tab completes it.
			let typed = !LocationQuery.EditContext(text: text).currentPart.isEmpty

			if highlighted.map({ !ids.contains($0) }) ?? true {
				highlighted = typed ? ids.first : nil
			}
		}
		.onChange(of: isFocused) {
			if !isFocused {
				highlighted = nil
			}
		}
	}

	/// The suggestions for `text`, ranking the kept candidates unless an earlier `+` part or the index changed.
	private func suggestionGroups() -> [LocationSuggestionGroup] {
		guard let index else {
			return []
		}

		let context = LocationQuery.EditContext(text: text)

		if let candidates, candidates.indexID == index.id, candidates.value.conditions == context.conditions {
			return candidates.value.suggestions(for: context)
		}

		let narrowed = index.candidates(matching: context.conditions)
		candidates = (index.id, narrowed)

		return narrowed.suggestions(for: context)
	}

	private func handle(_ key: CompletingTextField.Key, suggestions: [LocationSuggestion]) -> Bool {
		let position = highlighted.flatMap { id in suggestions.firstIndex { $0.id == id } }

		switch key {
			case .down, .up:
				guard !suggestions.isEmpty else {
					return false
				}

				let step = key == .down ? 1 : -1
				let next = position.map { ($0 + step + suggestions.count) % suggestions.count } ?? (step > 0 ? 0 : suggestions.count - 1)
				highlighted = suggestions[next].id
				// Focus stays in the field, so VoiceOver would not say which suggestion Tab now accepts.
				AccessibilityNotification.Announcement(suggestions[next].spokenText).post()

				return true
			case .tab, .return:
				// Accepting a suggestion that changes nothing would swallow Return, so it submits instead.
				guard let position, suggestions[position].completion != text else {
					if key == .return {
						isDismissed = true
						onSubmit()
						return true
					}

					return false
				}

				accept(suggestions[position])

				return true
			case .escape:
				guard !suggestions.isEmpty else {
					return false
				}

				isDismissed = true

				return true
		}
	}

	private func accept(_ suggestion: LocationSuggestion) {
		text = suggestion.completion
		highlighted = nil
		// After the text change, which re-opens the list.
		Task { @MainActor in
			isDismissed = true
		}
	}
}

/// What the suggestions depend on.
private struct SuggestionTrigger: Equatable {
	let text: String
	let isOpen: Bool
	/// Which index the suggestions come from, so an open list follows a newly loaded one.
	let indexID: LocationSuggestionIndex.ID?
}

/// The list of suggestions under the location field, grouped by category, with each suggestion's probe count.
private struct SuggestionPanel: View {
	let groups: [LocationSuggestionGroup]
	@Binding var highlighted: String?
	let maxHeight: CGFloat
	var onAccept: (LocationSuggestion) -> Void

	var body: some View {
		ScrollViewReader { proxy in
			ScrollView {
				VStack(alignment: .leading, spacing: Spacing.xSmall) {
					ForEach(groups) { group in
						Text(group.category.title)
							.font(.gpColumnHeader)
							.foregroundStyle(.gpTextSecondary)
							.padding(.horizontal, Spacing.small)
							.padding(.top, Spacing.xSmall)

						ForEach(group.suggestions) { suggestion in
							row(suggestion)
								.id(suggestion.id)
						}
					}
				}
				.padding(Spacing.small)
			}
			.scrollBounceBehavior(.basedOnSize)
			.frame(maxHeight: maxHeight)
			.fixedSize(horizontal: false, vertical: true)
			.onChange(of: highlighted) {
				if let highlighted {
					proxy.scrollTo(highlighted)
				}
			}
		}
		.frame(minWidth: 300, maxWidth: .infinity)
		.gpFloatingPanel(in: .rect(cornerRadius: CornerRadius.card - 2))
	}

	private func row(_ suggestion: LocationSuggestion) -> some View {
		let isHighlighted = suggestion.id == highlighted

		return Button {
			onAccept(suggestion)
		} label: {
			HStack(spacing: Spacing.small) {
				Image(systemName: suggestion.category.systemImage)
					.foregroundStyle(.gpTextSecondary)
					.frame(width: 16)
					.accessibilityHidden(true)

				Text(suggestion.title)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)

				if let detail = suggestion.detail {
					Text(detail)
						.foregroundStyle(.gpTextSecondary)
						.lineLimit(1)
				}

				Spacer(minLength: Spacing.medium)

				Text(suggestion.probeCount, format: .number)
					.font(.gpSubLabel)
					.monospacedDigit()
					.foregroundStyle(.gpTextTertiary)
					.accessibilityLabel("\(suggestion.probeCount) probes")
			}
			.font(.gpBody)
			.padding(.horizontal, Spacing.small)
			.frame(minHeight: 28)
			.contentShape(.rect)
			.background {
				RoundedRectangle(cornerRadius: CornerRadius.control - 2)
					// The highlight follows the pointer and the arrow keys at once, as in a native completion list.
					.fill(isHighlighted ? Color.gpWash : .clear)
			}
		}
		.gpRowButtonStyle()
		.onHover { isHovering in
			if isHovering {
				highlighted = suggestion.id
			}
		}
		.accessibilityAddTraits(isHighlighted ? .isSelected : [])
	}
}

extension LocationSuggestion {
	/// `Berlin, Germany (DE), 12 probes`.
	var spokenText: String {
		[title, detail, "\(probeCount) \(probeCount == 1 ? "probe" : "probes")"].compactMap(\.self).joined(separator: ", ")
	}
}

extension LocationSuggestion.Category {
	var title: String {
		switch self {
			case .tag: "Tags"
			case .country: "Countries"
			case .continent: "Continents"
			case .city: "Cities"
			case .region: "Regions"
			case .state: "US states"
			case .network: "Networks"
		}
	}

	var systemImage: String {
		switch self {
			case .tag: "tag"
			case .country: "flag"
			case .continent: "globe.europe.africa"
			case .city: "building.2"
			case .region: "map"
			case .state: "mappin.and.ellipse"
			case .network: "network"
		}
	}
}
