import SwiftUI

/// A problem that stopped the measurement or its results, on a neutral inset with a hairline: only the symbol is
/// red. It can offer a way to dismiss it. Its owner reads it out with `gpAnnouncesFailure(_:)`. A `RunFailure` words
/// its own content (`RunFailure.swift`).
struct FailureBanner: View {
	struct Content: Equatable {
		var title: String
		var message: String?
		var systemImage: String

		init(title: String, message: String?, systemImage: String) {
			self.title = title
			self.message = message
			self.systemImage = systemImage
		}

		/// The title and message as one text.
		var spokenText: String {
			[title, message].compactMap(\.self).joined(separator: ". ")
		}
	}

	let content: Content
	var onDismiss: (() -> Void)?

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.medium) {
			Image(systemName: content.systemImage)
				.font(.system(size: 14, weight: .medium))
				.foregroundStyle(.gpFailure)
				.frame(width: 18, height: 18)
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				Text(content.title)
					.font(.gpBodySemibold)
					.foregroundStyle(.gpTextPrimary)

				if let message = content.message {
					Text(message)
						.font(.gpBody)
						.foregroundStyle(.gpTextSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.textSelection(.enabled)
				}
			}
			.accessibilityElement(children: .combine)

			Spacer(minLength: Spacing.small)

			if let onDismiss {
				Button("Dismiss", systemImage: "xmark", action: onDismiss)
					.gpGhostButtonStyle(iconOnly: true)
					.controlSize(.small)
					.help("Dismiss")
					// The 28 pt box is taller than a line of text; it must not push the title down.
					.padding(.vertical, -5)
			}
		}
		.padding(Spacing.large)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background {
			let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

			shape
				.fill(.gpInsetFill)
				.overlay { shape.strokeBorder(.gpCardBorder) }
		}
	}
}

extension View {
	/// Reads a failure out to VoiceOver when it comes up or changes while the view is shown, as an answer to what the
	/// user just did; one the view already shows when it appears, such as on opening a page, stays part of the page.
	func gpAnnouncesFailure(_ content: FailureBanner.Content?) -> some View {
		gpAnnouncesFailure(spokenText: content?.spokenText)
	}

	/// Reads out a failure worded for speech, such as a form's (`RunFailure.formAnnouncement`), in the same way.
	func gpAnnouncesFailure(spokenText: String?) -> some View {
		onChange(of: spokenText) { _, text in
			if let text {
				AccessibilityNotification.Announcement(text).post()
			}
		}
	}
}
