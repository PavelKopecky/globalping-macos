import SwiftData
import SwiftUI

/// The dropdown that tags a run or a schedule: a field that finds a tag or names a new one, the tags it carries and
/// then every other tag with how many runs and schedules carry it, each put on or taken off with a click, and the way
/// to the tags' own sheet. A name no tag has offers to make it, in a colour chosen below it.
struct TagPicker: View {
	/// The names of the tags put on.
	let tags: [String]
	/// Puts a tag on, or takes it off.
	let onToggle: (RecordTag) -> Void
	let onEditTags: () -> Void

	@Environment(MeasurementHistory.self) private var history
	@Query(sort: \RecordTag.name) private var allTags: [RecordTag]
	@State private var query = ""
	/// The new tag's colour, once the user chose one; until then the next in the colours' order.
	@State private var chosenColor: TagColor?
	@State private var usage: [String: Int] = [:]
	@FocusState private var isSearching: Bool

	var body: some View {
		let matches = matches
		let newName = newName

		VStack(spacing: 0) {
			HStack(spacing: Spacing.small) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 12))
					.foregroundStyle(.gpTextTertiary)
					.accessibilityHidden(true)

				TextField("Find or create a tag", text: $query)
					.textFieldStyle(.plain)
					.font(.gpBody)
					.focused($isSearching)
					.onSubmit {
						submit(matches: matches, newName: newName)
					}
			}
			.padding(.horizontal, Spacing.medium)
			.frame(height: 36)

			Hairline(.rule)

			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					ForEach(matches) { tag in
						TagPickerRow(tag: tag, isOn: tags.contains(tag.name), count: usage[tag.name] ?? 0) {
							onToggle(tag)
						}
					}

					if let newName {
						creation(of: newName, isOnReturn: matches.isEmpty)
					} else if matches.isEmpty {
						Text("No tags yet. Type a name to make one.")
							.font(.gpBody)
							.foregroundStyle(.gpTextSecondary)
							.padding(.vertical, Spacing.small)
					}
				}
				.padding(.horizontal, Spacing.xSmall + RowMetrics.outset)
				.padding(.vertical, Spacing.xSmall)
			}
			.frame(maxHeight: 264)
			.fixedSize(horizontal: false, vertical: true)

			Hairline(.rule)

			Button("Edit Tags…", systemImage: "pencil", action: onEditTags)
				.gpGhostButtonStyle()
				.controlSize(.small)
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(Spacing.xSmall)
		}
		.frame(width: 264)
		.onAppear {
			isSearching = true
		}
		.onChange(of: tags, initial: true) {
			usage = history.tagUsage()
		}
	}

	/// - Parameter isOnReturn: Whether Return makes the tag, as the query finds no other.
	private func creation(of name: String, isOnReturn: Bool) -> some View {
		let color = Binding { newColor } set: { chosenColor = $0 }

		return VStack(alignment: .leading, spacing: Spacing.xSmall) {
			Button {
				create(name)
			} label: {
				HStack(spacing: Spacing.small) {
					TagDot(color: newColor)
						.padding(.leading, TagPickerRow.checkWidth + Spacing.small)

					Text("Create “\(name)”")
						.font(.gpBody)
						.foregroundStyle(.gpTextPrimary)
						.lineLimit(1)

					Spacer(minLength: Spacing.small)

					if isOnReturn {
						Image(systemName: "return")
							.font(.system(size: 10))
							.foregroundStyle(.gpTextTertiary)
							.accessibilityHidden(true)
					}
				}
				.gpListRow(height: TagPickerRow.height)
			}
			.gpRowButtonStyle()

			TagColorSwatches(selection: color)
				.padding(.leading, TagPickerRow.checkWidth + Spacing.small - 3)
				.padding(.bottom, Spacing.xSmall)
		}
	}

	/// The tags the query finds, those put on first.
	private var matches: [RecordTag] {
		let query = query.trimmingCharacters(in: .whitespaces)
		let found = query.isEmpty ? allTags : allTags.filter { $0.name.localizedCaseInsensitiveContains(query) }

		return found.filter { tags.contains($0.name) } + found.filter { !tags.contains($0.name) }
	}

	/// The query as a new tag's name, when no tag has it.
	private var newName: String? {
		let name = query.trimmingCharacters(in: .whitespaces)

		return name.isEmpty || allTags.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame } ? nil : name
	}

	private var newColor: TagColor {
		chosenColor ?? TagColor.allCases[allTags.count % TagColor.allCases.count]
	}

	/// Return makes the new tag when the query finds no other, and else puts on or takes off the first one found.
	/// Without a query it does nothing.
	private func submit(matches: [RecordTag], newName: String?) {
		guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
			return
		}

		if let tag = matches.first {
			onToggle(tag)
			query = ""
		} else if let newName {
			create(newName)
		}
	}

	private func create(_ name: String) {
		guard let tag = history.createTag(named: name, color: newColor) else {
			return
		}

		onToggle(tag)
		query = ""
		chosenColor = nil
	}
}

private struct TagPickerRow: View {
	static let height: CGFloat = 28
	static let checkWidth: CGFloat = 14

	let tag: RecordTag
	let isOn: Bool
	let count: Int
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: Spacing.small) {
				Image(systemName: "checkmark")
					.font(.system(size: 10, weight: .semibold))
					.foregroundStyle(.gpTextPrimary)
					.frame(width: Self.checkWidth)
					.opacity(isOn ? 1 : 0)
					.accessibilityHidden(true)

				TagDot(color: tag.color)

				Text(tag.name)
					.font(.gpBody)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)

				Spacer(minLength: Spacing.small)

				Text(count, format: .number)
					.font(.gpCaption)
					.monospacedDigit()
					.foregroundStyle(.gpTextTertiary)
					.accessibilityLabel(count == 1 ? "On 1 run or schedule" : "On \(count) runs and schedules")
			}
			.gpListRow(height: Self.height)
		}
		.gpRowButtonStyle()
		.accessibilityAddTraits(isOn ? .isSelected : [])
	}
}
