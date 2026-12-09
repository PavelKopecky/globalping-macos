import AppKit
import SwiftUI

/// A screen's scrolling page: its content in one column, centred and at most `maximumWidth` wide. When the window
/// keeps its toolbar's height clear above the page, the page runs under it and its header sits in the toolbar's
/// row, a little below the window buttons; otherwise the page pads its own top.
struct PageScrollView<Content: View>: View {
	@ViewBuilder var content: Content

	/// The height of the window's toolbar area above the page.
	@State private var topInset: CGFloat = 0
	@State private var isScrolling = false

	static var maximumWidth: CGFloat { 1080 }

	var body: some View {
		// The stack keeps the toolbar's safe area, so it can measure it, while the scroll view runs under it.
		ZStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					content
				}
				.frame(maxWidth: Self.maximumWidth)
				.padding(.horizontal, Spacing.xxLarge)
				.padding(.top, PageHeaderMetrics.top(topInset: topInset))
				.padding(.bottom, Spacing.section)
				.frame(maxWidth: .infinity)
				.environment(\.gpIsScrolling, isScrolling)
			}
			.onScrollPhaseChange { _, phase in
				isScrolling = phase.isScrolling
			}
			.gpSoftScrollEdge()
			.gpEndsEditingOnClick()
			.ignoresSafeArea(.container, edges: .top)
		}
		.onGeometryChange(for: CGFloat.self) { geometry in
			geometry.safeAreaInsets.top
		} action: { inset in
			topInset = inset
		}
	}
}

/// The row page headers sit in, which the sidebar's logo shares.
enum PageHeaderMetrics {
	/// The height of a header's row.
	static let height: CGFloat = 30
	/// How far the header's centre sits below the window buttons' centre, so the title has room above it rather
	/// than hugging the window's top edge.
	static let dropBelowButtons = Spacing.large

	/// Where the row starts, from the top of the window, below a toolbar area of `topInset`. Without one, as in full
	/// screen, where the toolbar slides in over the page, it starts a little below the top.
	static func top(topInset: CGFloat) -> CGFloat {
		topInset > 0 ? (topInset - height) / 2 + dropBelowButtons : Spacing.xxLarge
	}
}

/// The title of a screen with an accessory at the trailing edge, in a row of fixed height that `PageScrollView`
/// places in the window's toolbar row. It brings the gap to the page's content below it.
struct PageHeader<Leading: View, Accessory: View>: View {
	let title: String
	/// Before the title, such as a back button.
	@ViewBuilder var leading: Leading
	@ViewBuilder var accessory: Accessory

	var body: some View {
		HStack(spacing: Spacing.large) {
			HStack(spacing: Spacing.small) {
				leading

				Text(title)
					.font(.gpPageTitle)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)
					.accessibilityAddTraits(.isHeader)
					// Lets the window drag from the title too.
					.allowsHitTesting(false)
			}

			Spacer(minLength: Spacing.large)

			accessory
		}
		.frame(height: PageHeaderMetrics.height)
		.environment(\.gpIsInToolbarRow, true)
		// The page's content starts a little below the toolbar's row the header sits in.
		.padding(.bottom, Spacing.xLarge)
		// The header sits in the toolbar's row, over the page's scroll view, which would not move the window. The
		// area reaches over the toolbar's full height; the header's controls keep their own clicks.
		.background {
			Color.clear
				.contentShape(.rect)
				.padding(.vertical, -Spacing.medium)
				.gesture(WindowDragGesture())
				.allowsWindowActivationEvents(true)
		}
	}
}

extension PageHeader where Leading == EmptyView {
	init(title: String, @ViewBuilder accessory: () -> Accessory) {
		self.init(title: title, leading: { EmptyView() }, accessory: accessory)
	}
}

extension View {
	/// Escape goes back from a page opened from a list. The page takes focus as it appears, as what had focus, such as
	/// the list it was opened from, is often gone; without it, Escape would reach the window and leave full screen.
	func gpBackOnEscape(perform action: @escaping () -> Void) -> some View {
		modifier(BackOnEscape(action: action))
	}
}

private struct BackOnEscape: ViewModifier {
	let action: () -> Void

	@FocusState private var isFocused: Bool

	func body(content: Content) -> some View {
		content
			// A click outside a field hands focus back to the page, so Escape still goes back.
			.environment(\.gpEndEditing, EndEditingAction {
				isFocused = true
			})
			.focusable()
			.focusEffectDisabled()
			.focused($isFocused)
			.onAppear {
				isFocused = true
			}
			.onExitCommand(perform: action)
	}
}

extension EnvironmentValues {
	/// Ends text editing for `gpEndsEditingOnClick`: by default the window's field gives up focus; a page that goes
	/// back on Escape takes the focus itself instead.
	@Entry var gpEndEditing = EndEditingAction {
		NSApp.keyWindow?.makeFirstResponder(nil)
	}
}

/// How a click outside a field ends editing, called as a function, like SwiftUI's own actions.
struct EndEditingAction: Equatable {
	let action: @MainActor () -> Void

	@MainActor
	func callAsFunction() {
		action()
	}

	// A place keeps one way to end editing for as long as it shows, so its readers need no update for a new one.
	static func == (lhs: Self, rhs: Self) -> Bool {
		true
	}
}

extension View {
	/// A click on the view that no control inside it takes, such as on the page's background, a card or its text,
	/// ends text editing, as in a browser. Clicks on buttons, rows and fields work as before.
	func gpEndsEditingOnClick() -> some View {
		modifier(EndEditingOnClick())
	}
}

private struct EndEditingOnClick: ViewModifier {
	@Environment(\.gpEndEditing) private var endEditing

	func body(content: Content) -> some View {
		content
			.contentShape(.rect)
			.onTapGesture {
				endEditing()
			}
	}
}
