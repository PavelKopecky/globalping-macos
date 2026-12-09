import SwiftUI

/// A menu that looks like a ghost button: its title and icon in secondary text, washed while hovered, with a small
/// chevron after the title. With `isIconOnly` it is a square that shows only the icon. Its entries open in the app's
/// dropdown. A menu whose items copy shows that they did with `isCopied`, as `CopyButton` does.
struct GhostMenu: View {
	let title: String
	let systemImage: String
	var isIconOnly = false
	var isCopied = false
	let entries: [DropdownEntry]

	@State private var isOpen = false

	var body: some View {
		Button {
			isOpen.toggle()
		} label: {
			HStack(spacing: Spacing.xSmall) {
				Label {
					CopiedTitle(title: title, isCopied: isCopied)
				} icon: {
					CopiedIcon(systemImage: systemImage, isCopied: isCopied)
				}
				.accessibilityLabel(title)

				if !isIconOnly {
					Image(systemName: "chevron.down")
						.font(.system(size: 9, weight: .semibold))
						.accessibilityHidden(true)
				}
			}
		}
		.gpGhostButtonStyle(iconOnly: isIconOnly)
		.fixedSize()
		.gpDropdown(isPresented: $isOpen) {
			DropdownMenu(entries: entries)
		}
	}
}

#Preview("Ghost menu") {
	HStack(spacing: Spacing.medium) {
		GhostMenu(title: "Share", systemImage: "square.and.arrow.up", entries: [
			.action("Copy Link", systemImage: "link") {},
			.action("Copy Markdown", systemImage: "text.document") {},
		])

		GhostMenu(title: "Share", systemImage: "square.and.arrow.up", isIconOnly: true, entries: [
			.action("Copy Link", systemImage: "link") {},
		])
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
