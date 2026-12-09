import SwiftUI

/// A button that copies something, then for a moment shows a check and "Copied" in place of its icon and title, and
/// tells VoiceOver. Both titles keep their room, so the button doesn't change width. Style it like any button,
/// usually with `gpGhostButtonStyle()`.
struct CopyButton: View {
	let title: String
	var systemImage = "doc.on.doc"
	/// Puts the text on the pasteboard.
	let copy: () -> Void

	@State private var copies = 0
	@State private var isCopied = false

	var body: some View {
		Button {
			copy()
			copies += 1
		} label: {
			Label {
				CopiedTitle(title: title, isCopied: isCopied)
			} icon: {
				CopiedIcon(systemImage: systemImage, isCopied: isCopied)
			}
		}
		.accessibilityLabel(title)
		.gpCopiedFeedback(after: copies, isCopied: $isCopied)
	}
}

/// A title that gives way to "Copied", in the room of the longer of the two.
struct CopiedTitle: View {
	let title: String
	let isCopied: Bool

	var body: some View {
		ZStack(alignment: .leading) {
			Text(title)
				.opacity(isCopied ? 0 : 1)

			Text("Copied")
				.opacity(isCopied ? 1 : 0)
		}
	}
}

/// An icon that turns into a check while `isCopied`.
struct CopiedIcon: View {
	let systemImage: String
	let isCopied: Bool

	var body: some View {
		Image(systemName: isCopied ? "checkmark" : systemImage)
			.contentTransition(.symbolEffect(.replace))
	}
}

extension View {
	/// Sets `isCopied` for a moment each time `copies` grows, animated with `Motion.state`, and announces "Copied" to
	/// VoiceOver. Another copy in the meantime starts the moment over.
	func gpCopiedFeedback(after copies: Int, isCopied: Binding<Bool>) -> some View {
		modifier(CopiedFeedback(copies: copies, isCopied: isCopied))
	}
}

private struct CopiedFeedback: ViewModifier {
	let copies: Int
	@Binding var isCopied: Bool

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// How long "Copied" shows.
	private static let duration = Duration.seconds(1.5)

	func body(content: Content) -> some View {
		content
			.accessibilityValue(isCopied ? "Copied" : "")
			.task(id: copies) {
				guard copies > 0 else {
					return
				}

				withAnimation(Motion.reduced(Motion.state, reduceMotion)) {
					isCopied = true
				}

				AccessibilityNotification.Announcement("Copied").post()

				do {
					try await Task.sleep(for: Self.duration)
				} catch {
					return
				}

				withAnimation(Motion.reduced(Motion.state, reduceMotion)) {
					isCopied = false
				}
			}
	}
}
