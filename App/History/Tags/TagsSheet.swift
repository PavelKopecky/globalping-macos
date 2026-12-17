import SwiftData
import SwiftUI

/// The sheet that manages the tags: each with its colour and how many runs and schedules carry it, renamed and
/// recoloured in place, deleted, and new ones made. A change to a tag reaches everything that carries it.
struct TagsSheet: View {
	@Environment(\.dismiss) private var dismiss
	@Environment(MeasurementHistory.self) private var history
	@Query(sort: \RecordTag.name) private var tags: [RecordTag]
	@State private var usage: [String: Int] = [:]
	@State private var draft: TagDraft?
	@State private var pendingDeletion: RecordTag?

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			VStack(alignment: .leading, spacing: Spacing.xSmall) {
				Text("Tags")
					.font(.gpCardTitle)
					.foregroundStyle(.gpTextPrimary)

				Text("Renaming or recolouring a tag updates every run and schedule that carries it.")
					.font(.gpCaption)
					.foregroundStyle(.gpTextSecondary)
			}
			.padding(.horizontal, Spacing.card)
			.padding(.top, Spacing.card)
			.padding(.bottom, Spacing.small)

			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					ForEach(tags) { tag in
						if draft?.tag === tag {
							editor
						} else {
							TagRow(tag: tag, count: usage[tag.name] ?? 0) {
								edit(TagDraft(tag: tag))
							} onDelete: {
								delete(tag)
							}
						}
					}

					if let draft, draft.tag == nil {
						editor
					} else if tags.isEmpty {
						Text("No tags yet.")
							.font(.gpBody)
							.foregroundStyle(.gpTextSecondary)
							.frame(height: TagRow.height)
					}
				}
				.padding(.horizontal, Spacing.card)
				.padding(.bottom, Spacing.small)
			}
			.frame(maxHeight: 360)
			.fixedSize(horizontal: false, vertical: true)

			Hairline(.rule)

			HStack {
				Button("New Tag", systemImage: "plus") {
					edit(TagDraft(tag: nil, name: "", color: TagColor.allCases[tags.count % TagColor.allCases.count]))
				}
				.gpGhostButtonStyle()

				Spacer()

				Button("Done") {
					if commit() {
						dismiss()
					}
				}
				.gpSecondaryButtonStyle()
				.keyboardShortcut(.cancelAction)
			}
			.padding(.horizontal, Spacing.card)
			.padding(.vertical, Spacing.medium)
		}
		.frame(width: 440)
		.background(.gpCard)
		.gpEndsEditingOnClick()
		.environment(\.gpIsOnCard, true)
		.onChange(of: tags.map(\.name), initial: true) {
			usage = history.tagUsage()
		}
		.confirmationDialog(
			"Delete “\(pendingDeletion?.name ?? "")”?",
			isPresented: Binding { pendingDeletion != nil } set: { if !$0 { pendingDeletion = nil } },
			presenting: pendingDeletion
		) { tag in
			Button("Delete Tag", role: .destructive) {
				history.delete(tag)
			}
		} message: { tag in
			let count = usage[tag.name] ?? 0

			Text(count == 1 ? "It will be taken off the run or schedule that carries it." : "It will be taken off the \(count) runs and schedules that carry it.")
		}
	}

	@ViewBuilder
	private var editor: some View {
		if let draft {
			TagEditor(draft: Binding { draft } set: { self.draft = $0 }) {
				commit()
			} onCancel: {
				self.draft = nil
			}
		}
	}

	/// Starts editing a tag or a new one, once the tag being edited is saved.
	private func edit(_ next: TagDraft) {
		if commit() {
			draft = next
		}
	}

	/// Saves the draft and ends editing; `false` leaves it open with why its name can't be used. A new tag without a
	/// name is dropped.
	@discardableResult
	private func commit() -> Bool {
		guard var draft else {
			return true
		}

		let name = draft.name.trimmingCharacters(in: .whitespaces)

		if let tag = draft.tag {
			// An emptied name keeps the tag's own.
			guard name.isEmpty || history.rename(tag, to: name) else {
				draft.problem = "Another tag has this name"
				self.draft = draft

				return false
			}

			tag.color = draft.color
			history.save()
		} else if !name.isEmpty, history.createTag(named: name, color: draft.color) == nil {
			draft.problem = "Another tag has this name"
			self.draft = draft

			return false
		}

		self.draft = nil

		return true
	}

	private func delete(_ tag: RecordTag) {
		if (usage[tag.name] ?? 0) > 0 {
			pendingDeletion = tag
		} else {
			history.delete(tag)
		}
	}
}

/// A tag being edited, or a new one (`tag` is `nil`), before it is saved.
private struct TagDraft {
	var tag: RecordTag?
	var name: String
	var color: TagColor
	/// Why the name can't be used, once saving it failed.
	var problem: String?

	init(tag: RecordTag?, name: String, color: TagColor) {
		self.tag = tag
		self.name = name
		self.color = color
	}

	init(tag: RecordTag) {
		self.init(tag: tag, name: tag.name, color: tag.color)
	}
}

private struct TagRow: View {
	static let height: CGFloat = 34

	let tag: RecordTag
	let count: Int
	let onEdit: () -> Void
	let onDelete: () -> Void

	@State private var isHovered = false

	var body: some View {
		HStack(spacing: Spacing.small) {
			TagDot(color: tag.color, size: 10)

			Text(tag.name)
				.font(.gpBody)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(1)

			Spacer(minLength: Spacing.medium)

			Text(count, format: .number)
				.accessibilityLabel(count == 1 ? "On 1 run or schedule" : "On \(count) runs and schedules")
				.help("Runs and schedules that carry this tag")
				.font(.gpCaption)
				.monospacedDigit()
				.foregroundStyle(.gpTextTertiary)

			HStack(spacing: Spacing.xSmall) {
				Button("Rename or Recolour \(tag.name)", systemImage: "pencil", action: onEdit)
					.gpIconButtonStyle(width: 24, height: 24)
					.help("Rename or recolour")

				Button("Delete \(tag.name)", systemImage: "trash", action: onDelete)
					.gpIconButtonStyle(width: 24, height: 24)
					.help("Delete this tag")
			}
			.font(.system(size: 12))
			// Shown under the pointer; always there for the keyboard and VoiceOver.
			.opacity(isHovered ? 1 : 0)
		}
		.padding(.horizontal, RowMetrics.outset)
		.frame(height: Self.height)
		.gpRowHighlight(isHovered: isHovered)
		.padding(.horizontal, -RowMetrics.outset)
		.contentShape(.rect)
		.gpHover($isHovered)
		.onTapGesture(count: 2, perform: onEdit)
	}
}

/// A tag's row while it is edited: its name in a field and the swatches below. Return saves, Escape gives up.
private struct TagEditor: View {
	@Binding var draft: TagDraft
	let onCommit: () -> Void
	let onCancel: () -> Void

	@FocusState private var isEditingName: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(spacing: Spacing.small) {
				TagDot(color: draft.color, size: 10)

				TextField("Tag name", text: $draft.name)
					.controlSize(.small)
					.gpFieldWell(isInvalid: draft.problem != nil)
					.focused($isEditingName)
					.onSubmit(onCommit)
					.onExitCommand(perform: onCancel)
			}

			HStack(spacing: Spacing.medium) {
				TagColorSwatches(selection: $draft.color)

				if let problem = draft.problem {
					Text(problem)
						.font(.gpSubLabel)
						.foregroundStyle(.gpFailure)
						.lineLimit(1)
				}
			}
			.padding(.leading, 10 + Spacing.small - 3)
		}
		.padding(.horizontal, RowMetrics.outset)
		.padding(.vertical, Spacing.small)
		.background(.gpHover, in: .rect(cornerRadius: CornerRadius.control))
		.padding(.horizontal, -RowMetrics.outset)
		.onAppear {
			isEditingName = true
		}
		.onChange(of: draft.name) {
			draft.problem = nil
		}
	}
}
