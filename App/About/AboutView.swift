import SwiftUI

/// The About window, opened from the app menu in place of the standard About panel: the app, its version and
/// copyright, a link to globalping.io, and the full licences of the third-party work it ships.
struct AboutView: View {
	static let width: CGFloat = 600

	var body: some View {
		VStack(spacing: Spacing.xLarge) {
			AboutHeader()

			AcknowledgementsCard()
		}
		.padding([.horizontal, .bottom], Spacing.xLarge)
		.padding(.top, Spacing.small)
		.frame(width: Self.width)
		.background {
			Color.gpPage
				.ignoresSafeArea()
		}
	}
}

/// The icon, name, version, link and copyright, centred like the standard About panel.
private struct AboutHeader: View {
	private let bundle = Bundle.main

	var body: some View {
		VStack(spacing: Spacing.small) {
			Image(nsImage: NSApp.applicationIconImage)
				.resizable()
				.frame(width: 96, height: 96)
				.accessibilityHidden(true)

			Text("Globalping")
				.font(.gpPageTitle)
				.foregroundStyle(.gpTextPrimary)
				.accessibilityAddTraits(.isHeader)

			Text(version)
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.textSelection(.enabled)

			Text("Ping, traceroute, DNS, MTR and HTTP measurements from probes worldwide.")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.multilineTextAlignment(.center)
				.padding(.top, Spacing.xSmall)

			Link(destination: URL(string: "https://globalping.io")!) {
				Label("globalping.io", systemImage: "arrow.up.right")
			}
			.gpGhostButtonStyle()
			.help("https://globalping.io")

			if let copyright {
				Text(copyright)
					.font(.gpSubLabel)
					.foregroundStyle(.gpTextTertiary)
			}
		}
		.frame(maxWidth: .infinity)
	}

	private var version: String {
		let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

		return "Version \(bundle.appVersion) (build \(build))"
	}

	private var copyright: String? {
		bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
	}
}

/// The third-party work the app ships: one at a time, with what it is used for, its website and its full licence.
private struct AcknowledgementsCard: View {
	@State private var selection = Acknowledgement.lexend

	var body: some View {
		SectionCard("Acknowledgements") {
			VStack(alignment: .leading, spacing: Spacing.medium) {
				SegmentedControl(
					title: "Acknowledgement",
					selection: $selection,
					options: Acknowledgement.allCases.map { .init(value: $0, title: $0.name) }
				)

				HStack(alignment: .center, spacing: Spacing.medium) {
					VStack(alignment: .leading, spacing: Spacing.xxSmall) {
						Text("\(selection.name) · \(selection.licence)")
							.font(.gpBodyMedium)
							.foregroundStyle(.gpTextPrimary)

						Text(selection.role)
							.font(.gpSubLabel)
							.foregroundStyle(.gpTextSecondary)
					}
					.accessibilityElement(children: .combine)

					Spacer(minLength: Spacing.small)

					Link(destination: selection.website) {
						Label("Website", systemImage: "arrow.up.right")
					}
					.gpGhostButtonStyle()
					.help(selection.website.absoluteString)
					.accessibilityLabel("\(selection.name) website")
				}

				ScrollView {
					Text(selection.licenceText)
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextSecondary)
						.textSelection(.enabled)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(Spacing.medium)
				}
				// Each licence starts at its top.
				.id(selection)
				.frame(height: 240)
				.gpCard(in: .rect(cornerRadius: CornerRadius.control))
				.accessibilityElement(children: .contain)
				.accessibilityLabel("\(selection.name) licence")
			}
		}
	}
}

#Preview("About") {
	AboutView()
}
