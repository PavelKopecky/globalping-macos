import SwiftUI

/// A pull-down menu that looks like a ghost button: its title and icon in secondary text, washed while hovered,
/// with a small chevron after the title. With `isIconOnly` it is a square that shows only the icon. A menu whose
/// items copy shows that they did with `isCopied`, as `CopyButton` does.
struct GhostMenu<Content: View>: View {
	let title: String
	let systemImage: String
	var isIconOnly = false
	var isCopied = false
	@ViewBuilder var content: Content

	var body: some View {
		Menu {
			content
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
		.menuStyle(.button)
		.menuIndicator(.hidden)
		.gpGhostButtonStyle(iconOnly: isIconOnly)
		.fixedSize()
	}
}

#Preview("Ghost menu") {
	HStack(spacing: Spacing.medium) {
		GhostMenu(title: "Share", systemImage: "square.and.arrow.up") {
			Button("Copy Link") {}
			Button("Copy Markdown") {}
		}

		GhostMenu(title: "Share", systemImage: "square.and.arrow.up", isIconOnly: true) {
			Button("Copy Link") {}
		}
	}
	.padding(Spacing.xLarge)
	.background { Color.gpPage }
}
