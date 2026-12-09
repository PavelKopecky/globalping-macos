import AppKit
import SwiftUI

extension View {
	/// Tracks whether the pointer is over the view, animating whatever that changes, such as a fill, an outline or a
	/// text colour, with `Motion.hover`, or at once with Reduce Motion. Every control and row that reacts to the
	/// pointer goes through it, so they all fade the same way. While `isEnabled` is false, or the page scrolls, it
	/// stays false.
	func gpHover(_ isHovered: Binding<Bool>, isEnabled: Bool = true) -> some View {
		modifier(HoverTracking(isHovered: isHovered, isEnabled: isEnabled))
	}

	/// The fill behind a list row: the selection's teal tint, the hover wash under the pointer, or nothing. Rows reach
	/// `RowMetrics.outset` past their content on both sides, so their text lines up with the card's.
	func gpRowHighlight(isHovered: Bool, isSelected: Bool = false) -> some View {
		background {
			RoundedRectangle(cornerRadius: CornerRadius.control)
				.fill(isSelected ? Color.gpSelectedRow : isHovered ? .gpHover : .clear)
		}
	}

	/// The hover wash behind a list row, while the pointer is over it and `isEnabled`. The pointer state stays with the
	/// wash rather than the row, so the pointer crossing a row, as it does row after row while a list scrolls under it,
	/// redraws the wash alone and not the row's content.
	func gpRowHover(isEnabled: Bool = true) -> some View {
		modifier(RowHover(isEnabled: isEnabled))
	}

	/// Sets a list row at `height` with its highlight: the selection's tint, or the hover wash while the pointer is
	/// anywhere over the row, its gaps included. The content keeps its place, the highlight reaching
	/// `RowMetrics.outset` past it on both sides.
	func gpListRow(height: CGFloat, isSelected: Bool = false) -> some View {
		modifier(ListRow(height: height, isSelected: isSelected))
	}
}

private struct ListRow: ViewModifier {
	let height: CGFloat
	let isSelected: Bool

	func body(content: Content) -> some View {
		content
			.padding(.horizontal, RowMetrics.outset)
			.frame(height: height)
			.modifier(RowHover(isSelected: isSelected))
			.padding(.horizontal, -RowMetrics.outset)
			.contentShape(.rect)
	}
}

private struct RowHover: ViewModifier {
	var isEnabled = true
	var isSelected = false

	@State private var isHovered = false

	func body(content: Content) -> some View {
		content
			.gpRowHighlight(isHovered: isHovered, isSelected: isSelected)
			.gpHover($isHovered, isEnabled: isEnabled)
	}
}

extension EnvironmentValues {
	/// Whether the view sits in the window's toolbar row, as page headers do. SwiftUI's own hover tracking loses the
	/// pointer to the toolbar over the page there, so hover goes through an AppKit tracking area instead.
	@Entry var gpIsInToolbarRow = false

	/// Whether the page is scrolling. Nothing reacts to the pointer meanwhile, as in AppKit's lists, so rows passing
	/// under it don't fade in and out, each redrawing the page on every frame; what is under it when the page stops
	/// lights up then.
	@Entry var gpIsScrolling = false
}

private struct HoverTracking: ViewModifier {
	@Binding var isHovered: Bool
	let isEnabled: Bool

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.gpIsInToolbarRow) private var isInToolbarRow
	@Environment(\.gpIsScrolling) private var isScrolling
	@State private var isPointerOver = false

	func body(content: Content) -> some View {
		Group {
			if isInToolbarRow {
				content.background {
					HoverTrackingArea { isOver in
						isPointerOver = isOver
					}
				}
			} else {
				content.onHover { isOver in
					isPointerOver = isOver
				}
			}
		}
		.onChange(of: isPointerOver && isEnabled && !isScrolling) { _, isHovered in
			set(isHovered)
		}
	}

	private func set(_ value: Bool) {
		guard isHovered != value else {
			return
		}

		withAnimation(Motion.reduced(Motion.hover, reduceMotion)) {
			isHovered = value
		}
	}
}

/// Reports the pointer entering and leaving the view's visible area. Clicks go to what is under it.
private struct HoverTrackingArea: NSViewRepresentable {
	let onChange: (Bool) -> Void

	func makeNSView(context: Context) -> TrackingView {
		TrackingView()
	}

	func updateNSView(_ view: TrackingView, context: Context) {
		view.onChange = onChange
	}

	final class TrackingView: NSView {
		var onChange: (Bool) -> Void = { _ in }

		override func hitTest(_ point: NSPoint) -> NSView? {
			nil
		}

		override func updateTrackingAreas() {
			super.updateTrackingAreas()
			trackingAreas.forEach(removeTrackingArea)
			addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
		}

		override func mouseEntered(with event: NSEvent) {
			onChange(true)
		}

		override func mouseExited(with event: NSEvent) {
			onChange(false)
		}
	}
}

/// A row's leading symbol on a small tile, in the brand colour, as it names the row's measurement type. The tile is the
/// card's fill inside a hairline, so it looks the same on the card, under the hover wash and on a selected row.
struct RowIconTile: View {
	let systemImage: String
	/// The tile's side: 32 pt, or 28 pt in the compact rows of the menu bar.
	var size: CGFloat = 32

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

		Image(systemName: systemImage)
			.font(.system(size: size > 28 ? 14 : 12, weight: .medium))
			.foregroundStyle(.gpBrand)
			.frame(width: size, height: size)
			.background(.gpCard, in: shape)
			.overlay {
				shape.strokeBorder(.gpCardBorder)
			}
			.accessibilityHidden(true)
	}
}

/// A row's second line, `Ping · World · 3 probes`: the measurement type leads, a step stronger than the details after it,
/// so the kind of each row reads at a glance down the list.
struct RowDetails: View {
	let type: String?
	let details: [String]

	var body: some View {
		let rest = details.filter { !$0.isEmpty }.joined(separator: " · ")

		Group {
			if let type, !type.isEmpty {
				Text("\(Text(type).fontWeight(.semibold).foregroundStyle(.gpTextSecondary))\(rest.isEmpty ? "" : " · " + rest)")
			} else {
				Text(rest)
			}
		}
		.font(.gpSubLabel)
		.foregroundStyle(.gpTextTertiary)
		.lineLimit(1)
	}
}
