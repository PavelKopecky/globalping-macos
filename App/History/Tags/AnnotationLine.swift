import SwiftData
import SwiftUI

/// What the user added to a recorded run or a schedule, on one line under its header: its tags, with the button that
/// opens the tag picker, and its note, which is edited in place and saved when editing ends. When the tags leave the
/// note too little room, the note moves to a line of its own.
struct AnnotationLine<Item: Annotated>: View {
	let item: Item

	/// The hairline between the tags and the note, with the space around it.
	private static var dividerWidth: CGFloat { 1 + 2 * Spacing.medium }

	@Environment(MeasurementHistory.self) private var history
	@State private var notes = ""
	@State private var width: CGFloat = 0
	@State private var tagsWidth: CGFloat = 0
	@State private var isPickingTags = false
	@State private var isEditingTags = false
	@FocusState private var isEditingNotes: Bool

	var body: some View {
		// One layout that turns, rather than two views to choose from, so the tags stay the same view, and their open
		// picker stays open, when a tag more moves the note to its own line.
		let isOnOneLine = tagsWidth + Self.dividerWidth + AnnotationMetrics.minimumNoteWidth <= width
		let layout = isOnOneLine ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))

		layout {
			tags
				.onGeometryChange(for: CGFloat.self, of: \.size.width) { tagsWidth = $0 }

			if isOnOneLine {
				Hairline(.rule, axis: .vertical)
					.frame(height: 14)
					.padding(.horizontal, Spacing.medium)
					.frame(height: AnnotationMetrics.rowHeight)
			}

			note
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
		.onAppear {
			notes = item.notes
		}
		.onChange(of: isEditingNotes) {
			if !isEditingNotes {
				saveNotes()
			}
		}
		.onDisappear(perform: saveNotes)
		.sheet(isPresented: $isEditingTags) {
			TagsSheet()
		}
	}

	private var tags: some View {
		HStack(spacing: Spacing.iconGap) {
			ForEach(item.tags, id: \.self) { tag in
				TagChip(tag, size: .regular)
			}

			Button {
				isPickingTags = true
			} label: {
				Label(item.tags.isEmpty ? "Tag" : "Tags", systemImage: "plus")
			}
			.buttonStyle(AddTagButtonStyle(showsTitle: item.tags.isEmpty, isOpen: isPickingTags))
			.help("Add or remove tags")
			.gpDropdown(isPresented: $isPickingTags) {
				TagPicker(tags: item.tags) { tag in
					history.toggle(tag, on: item)
				} onEditTags: {
					isPickingTags = false
					isEditingTags = true
				}
			}
		}
		.fixedSize()
	}

	private var note: some View {
		HStack(alignment: .top, spacing: Spacing.small) {
			Image(systemName: "text.alignleft")
				.font(.system(size: 12))
				.foregroundStyle(.gpTextSecondary)
				.frame(height: AnnotationMetrics.rowHeight)
				.accessibilityHidden(true)

			// The prompt in the colour of the `+ Tag` button beside it, rather than the system's lighter one.
			TextField("Note", text: $notes, prompt: Text("Add a note").foregroundStyle(.gpTextSecondary), axis: .vertical)
				.textFieldStyle(.plain)
				.font(.gpBody)
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(isEditingNotes ? 1 ... 8 : 1 ... 2)
				.focused($isEditingNotes)
				.onSubmit(saveNotes)
				.padding(.vertical, 3)
				.frame(minHeight: AnnotationMetrics.rowHeight)
				.accessibilityLabel("Note")
		}
	}

	private func saveNotes() {
		// The item may be gone, such as when Delete was chosen while editing.
		guard !item.isDeleted, item.modelContext != nil else {
			return
		}

		let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)

		guard trimmed != item.notes else {
			return
		}

		item.notes = trimmed
		item.annotationsChanged()
		history.save()
	}
}

/// The button after the tags: a round plus, or `+ Tag` while there are none. It wears the focus outline while
/// its picker is open.
private struct AddTagButtonStyle: ButtonStyle {
	let showsTitle: Bool
	let isOpen: Bool

	@State private var isHovered = false

	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: Spacing.xSmall) {
			Image(systemName: "plus")
				.font(.system(size: 9, weight: .semibold))

			if showsTitle {
				Text("Tag")
					.font(.gpCaption)
			}
		}
		.foregroundStyle(isHovered || isOpen ? .gpTextPrimary : .gpTextSecondary)
		.padding(.horizontal, showsTitle ? 8 : 0)
		.frame(minWidth: AnnotationMetrics.rowHeight, minHeight: AnnotationMetrics.rowHeight)
		.background {
			Capsule()
				.fill(isOpen ? Color.gpCard : configuration.isPressed ? .gpWash : isHovered ? .gpHover : .clear)
				.overlay {
					Capsule().strokeBorder(isOpen ? Color.gpBrand : isHovered ? .gpControlBorderHover : .gpControlBorder, lineWidth: isOpen ? 1.5 : 1)
				}
		}
		.contentShape(.capsule)
		.gpHover($isHovered)
	}
}
