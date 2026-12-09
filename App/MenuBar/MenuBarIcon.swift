import AppKit

/// The menu bar item's image: the Globalping mark as a template image, with a small dot cut into its corner while a
/// quick measurement runs.
@MainActor
enum MenuBarIcon {
	static let idle = image(isMeasuring: false)
	static let measuring = image(isMeasuring: true)

	private static let size = NSSize(width: 18, height: 18)
	private static let dotDiameter: CGFloat = 6
	/// The clear ring around the dot that separates it from the mark.
	private static let dotGap: CGFloat = 1.5

	private static func image(isMeasuring: Bool) -> NSImage {
		let mark = NSImage(named: "MenuBarIcon")

		let image = NSImage(size: size, flipped: false) { rect in
			mark?.draw(in: rect)

			guard isMeasuring, let context = NSGraphicsContext.current else {
				return true
			}

			let dot = NSRect(x: rect.maxX - dotDiameter, y: rect.minY, width: dotDiameter, height: dotDiameter)

			context.compositingOperation = .destinationOut
			NSBezierPath(ovalIn: dot.insetBy(dx: -dotGap, dy: -dotGap)).fill()
			context.compositingOperation = .sourceOver
			NSColor.black.setFill()
			NSBezierPath(ovalIn: dot).fill()

			return true
		}
		image.isTemplate = true

		return image
	}
}
