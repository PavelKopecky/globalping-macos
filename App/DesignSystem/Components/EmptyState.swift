import SwiftUI

/// A symbol on a disc with a title and description, and optionally actions below, for screens without content yet.
/// A banner, when given, stays at the top, where a page's content starts, and the block is centred in the rest.
///
/// The block is centred as a whole for a typical, two-line description, and the actual description flows below
/// the title, so screens with descriptions of different lengths keep the disc and title in the same place. It is
/// centred in the full height including the toolbar area, which the page runs under, a little above the middle,
/// where it looks centred, but never placed under the toolbar. When the space is too short, the block moves up just
/// enough to fit, and scrolls as a last resort; nothing is truncated.
struct EmptyState<Actions: View>: View {
	let title: String
	let systemImage: String
	let description: String
	var banner: FailureBanner.Content?
	@ViewBuilder var actions: Actions

	@ScaledMetric(relativeTo: .largeTitle) private var discSize = 76
	/// The height of the toolbar area above the view.
	@State private var topInset: CGFloat = 0

	var body: some View {
		VStack(spacing: 0) {
			if let banner {
				FailureBanner(content: banner)
					.frame(maxWidth: PageScrollView<EmptyView>.maximumWidth)
					.padding(.horizontal, Spacing.xxLarge)
					.padding(.top, Spacing.xLarge)
			}

			block
		}
	}

	private var block: some View {
		ViewThatFits(in: .vertical) {
			HeaderAnchoredLayout(spacing: Spacing.small, topInset: topInset) {
				header
				descriptionText
				// Measured, never shown: the height of a typical description in the description's font.
				Text(verbatim: "A\nA")
					.hidden()
					.accessibilityHidden(true)
			}
			.padding(Spacing.xxLarge)

			ScrollView {
				VStack(spacing: Spacing.small) {
					header
					descriptionText
				}
				.frame(maxWidth: .infinity)
				.padding(Spacing.xxLarge)
			}
			.gpSoftScrollEdge()
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.onGeometryChange(for: CGFloat.self) { geometry in
			geometry.safeAreaInsets.top
		} action: { inset in
			topInset = inset
		}
	}

	private var header: some View {
		VStack(spacing: Spacing.large) {
			Image(systemName: systemImage)
				.font(.largeTitle.weight(.medium))
				.foregroundStyle(.gpTextSecondary)
				.frame(width: discSize, height: discSize)
				.gpCard(in: .circle)
				.accessibilityHidden(true)

			Text(title)
				.font(.gpResultTitle)
				.foregroundStyle(.gpTextPrimary)
				.multilineTextAlignment(.center)
				.accessibilityAddTraits(.isHeader)
		}
		.frame(maxWidth: 380)
	}

	private var descriptionText: some View {
		VStack(spacing: Spacing.xLarge) {
			Text(description)
				.foregroundStyle(.gpTextSecondary)
				.multilineTextAlignment(.center)
				.frame(maxWidth: 380)

			actions
		}
	}
}

extension EmptyState where Actions == EmptyView {
	init(title: String, systemImage: String, description: String) {
		self.init(title: title, systemImage: systemImage, description: description, banner: nil) {
			EmptyView()
		}
	}
}

/// Stacks a header and a description, centred horizontally, and places the header where it would be if the
/// stack were vertically centred with a reference description instead of the actual one. The header therefore
/// stays put whatever the description's length. The centre counts `topInset` of space above the bounds as part of
/// the height, but the stack never moves into it, and sits `opticalLift` of that height above the middle. If the
/// actual description would overflow the bottom, the stack moves up just enough to fit. Its ideal height is the
/// stacked content, so `ViewThatFits` can fall back when even that does not fit.
///
/// Subviews: the header, the description, and a hidden reference whose height stands for a typical description.
private struct HeaderAnchoredLayout: Layout {
	var spacing: CGFloat
	var topInset: CGFloat

	/// A block centred exactly looks low.
	private let opticalLift: CGFloat = 0.05

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let (header, description, _) = sizes(of: subviews, width: proposal.width)
		let contentHeight = header.height + spacing + description.height

		return CGSize(
			width: proposal.width ?? max(header.width, description.width),
			height: max(proposal.height ?? contentHeight, contentHeight)
		)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		let (header, description, reference) = sizes(of: subviews, width: bounds.width)
		let fullHeight = bounds.height + topInset
		let centre = bounds.maxY - fullHeight / 2 - fullHeight * opticalLift
		let centredTop = centre - (header.height + spacing + reference.height) / 2
		let fittingTop = bounds.maxY - (header.height + spacing + description.height)
		let top = max(bounds.minY, min(centredTop, fittingTop))

		subviews[0].place(at: CGPoint(x: bounds.midX, y: top), anchor: .top, proposal: ProposedViewSize(width: bounds.width, height: header.height))
		subviews[1].place(
			at: CGPoint(x: bounds.midX, y: top + header.height + spacing),
			anchor: .top,
			proposal: ProposedViewSize(width: bounds.width, height: description.height)
		)
		subviews[2].place(at: CGPoint(x: bounds.midX, y: top), anchor: .top, proposal: .zero)
	}

	private func sizes(of subviews: Subviews, width: CGFloat?) -> (header: CGSize, description: CGSize, reference: CGSize) {
		precondition(subviews.count == 3, "Expected a header, a description and a reference description")

		let proposal = ProposedViewSize(width: width, height: nil)

		return (subviews[0].sizeThatFits(proposal), subviews[1].sizeThatFits(proposal), subviews[2].sizeThatFits(.unspecified))
	}
}

#Preview("Empty state") {
	EmptyState(
		title: "History",
		systemImage: "clock.arrow.circlepath",
		description: "Measurements you run are kept on this Mac so you can revisit and compare them."
	)
	.frame(width: 640, height: 420)
	.background { Color.gpPage }
}
