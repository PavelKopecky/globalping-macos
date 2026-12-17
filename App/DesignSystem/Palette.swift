import GlobalpingKit
import SwiftUI

/// Globalping colours, named by role. Each one is an asset-catalog colour with light and dark variants; the light
/// neutrals follow globalping.io's results (hairlines `#e7e7ee`, pills `#f3f5f6`, hovers `#f9fafb`) and the dark
/// values the Globalping dashboard's dark mode. Text, borders, tracks, washes and the brand teal also have
/// variants for Increase Contrast.
extension ShapeStyle where Self == Color {
	/// Brand teal. Use for the brand mark, selection and focus, the live indicator and latency data marks; never
	/// behind text, as body text or on decorative icons.
	static var gpBrand: Color { Color("Brand") }

	/// The fill of the screen's main action: deep navy, or near-white in dark mode, so it stands out without a hue.
	static var gpPrimaryFill: Color { Color("PrimaryFill") }
	/// Text and symbols on `gpPrimaryFill`: white, or deep navy in dark mode.
	static var gpOnPrimary: Color { Color("OnPrimary") }

	/// The flat page behind content: off-white, or the dashboard's slate navy in dark mode. Put it behind a screen with
	/// `.background { Color.gpPage.ignoresSafeArea() }`, so it also runs under the toolbar.
	static var gpPage: Color { Color("Page") }

	/// The sidebar beside the page: a step lighter than the page, a lighter navy in dark mode.
	static var gpSidebar: Color { Color("Sidebar") }

	/// The opaque fill of cards on the page: white, or a navy a step lighter than the page. See `gpCard(in:)`.
	static var gpCard: Color { Color("Card") }
	/// The hairline that defines a card, and the separators inside it.
	static var gpCardBorder: Color { Color("CardBorder") }
	/// The fill of text fields and other controls that take input: white, or recessed navy in dark mode.
	static var gpFieldFill: Color { Color("FieldFill") }
	/// The fill of insets on a card that are not fields, such as raw output: a grey just off the card's white in light
	/// mode, set apart mostly by its hairline, and recessed navy in dark mode.
	static var gpInsetFill: Color { Color("InsetFill") }
	/// An open row of a table with its detail: a neutral step off the card, lighter than the card in dark mode, so the
	/// row and its detail read as one group.
	static var gpOpenRow: Color { Color("OpenRow") }
	/// The outline of fields and outlined controls, a step stronger than a card's hairline.
	static var gpControlBorder: Color { Color("ControlBorder") }
	/// The outline of a control under the pointer.
	static var gpControlBorderHover: Color { Color("ControlBorderHover") }
	/// The track of a segmented control: the website's switch grey, or recessed navy in dark mode.
	static var gpTrackFill: Color { Color("TrackFill") }
	/// The pill of the chosen segment in a segmented control.
	static var gpSelectedFill: Color { Color("SelectedFill") }
	/// Selected rows of a list, and the open run among its siblings: a teal tint, apart from the hover wash.
	static var gpSelectedRow: Color { Color("SelectedRow") }
	/// A translucent neutral wash: chips and pills, segmented tracks, the selected sidebar row and suggestion, and
	/// controls while pressed. On a white card it is the website's pill grey.
	static var gpWash: Color { Color("Wash") }
	/// Rows and borderless controls under the pointer: fainter than `gpWash` in both appearances, so a pressed control
	/// still deepens past it. Apply rows' with `gpRowHighlight(isHovered:isSelected:)`.
	static var gpHover: Color { Color("Hover") }
	/// Behind the words a search found in a text, as Find marks them: a pale amber, translucent in dark mode.
	static var gpSearchMatch: Color { Color("SearchMatch") }
	/// The unfilled part of bars and meters.
	static var gpBarTrack: Color { Color("BarTrack") }
	/// Land on the probe map; its water is `gpInsetFill`.
	static var gpMapLand: Color { Color("MapLand") }

	/// The shadow under raised surfaces, drawn at a low opacity.
	static var gpShadow: Color { Color("Shadow") }

	static var gpTextPrimary: Color { Color("TextPrimary") }
	static var gpTextSecondary: Color { Color("TextSecondary") }
	/// Column headers, units, sub-labels and axis ticks.
	static var gpTextTertiary: Color { Color("TextTertiary") }

	/// Marks and short text that report a problem, such as a failed probe or an invalid field: red.
	static var gpFailure: Color { Color("Failure") }

	static var gpStatusPending: Color { Color("StatusPending") }
	static var gpStatusUnavailable: Color { Color("StatusUnavailable") }
	static var gpStatusError: Color { Color("StatusError") }

	/// The phases of an HTTP request, in order: a categorical ramp from teal through blue and violet to pink, apart
	/// from the latency colours so a phase is never read as fast or slow.
	static var gpPhaseDNS: Color { Color("PhaseDNS") }
	static var gpPhaseTCP: Color { Color("PhaseTCP") }
	static var gpPhaseTLS: Color { Color("PhaseTLS") }
	static var gpPhaseFirstByte: Color { Color("PhaseFirstByte") }
	static var gpPhaseDownload: Color { Color("PhaseDownload") }

	/// The dots of the user's tags (`TagColor`): seven hues told apart at a glance, never used for anything else.
	static var gpTagTeal: Color { Color("TagTeal") }
	static var gpTagBlue: Color { Color("TagBlue") }
	static var gpTagViolet: Color { Color("TagViolet") }
	static var gpTagPink: Color { Color("TagPink") }
	static var gpTagAmber: Color { Color("TagAmber") }
	static var gpTagRed: Color { Color("TagRed") }
	static var gpTagSlate: Color { Color("TagSlate") }
}

extension Color {
	init(_ color: SRGBColor) {
		self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
	}

	/// The colour for a latency tone. Latencies use the website's scale; the other tones use adaptive colours
	/// because the website's navy and grey would disappear on dark surfaces.
	init(tone: LatencyScale.Tone) {
		switch tone {
			case .pending: self = .gpStatusPending
			case .unavailable: self = .gpStatusUnavailable
			case .error: self = .gpStatusError
			case .latency(let color): self.init(color)
		}
	}

	/// The colour of a latency on the scale of a measurement type.
	init(latency: Double, type: MeasurementType) {
		self.init(LatencyScale.color(forLatency: latency, maximum: LatencyScale.maximumLatency(for: type)))
	}
}

extension View {
	/// Colours a latency figure on the type's scale. The scale's light greens and yellows are too faint for text with
	/// Increase Contrast, which shows the figure in the primary text colour instead; the number says it all.
	func gpLatencyForeground(_ latency: Double?, type: MeasurementType) -> some View {
		modifier(LatencyForeground(latency: latency, type: type))
	}
}

private struct LatencyForeground: ViewModifier {
	let latency: Double?
	let type: MeasurementType

	@Environment(\.colorSchemeContrast) private var contrast

	func body(content: Content) -> some View {
		content.foregroundStyle(latency.map { contrast == .increased ? .gpTextPrimary : Color(latency: $0, type: type) } ?? .gpTextTertiary)
	}
}

/// Spacing steps on a 4-point grid.
enum Spacing {
	static let xxSmall: CGFloat = 2
	static let xSmall: CGFloat = 4
	/// Between an icon or a marker dot and its label: off the grid, as 4 pt crowds the icon and 8 pt detaches it.
	static let iconGap: CGFloat = 6
	static let small: CGFloat = 8
	static let medium: CGFloat = 12
	static let large: CGFloat = 16
	/// Card padding, and the gap between cards and between a form's rows.
	static let card: CGFloat = 20
	static let xLarge: CGFloat = 24
	static let xxLarge: CGFloat = 32
	/// Between the composer and the results.
	static let section: CGFloat = 40
}

enum CornerRadius {
	/// Controls, fields and insets.
	static let control: CGFloat = 8
	/// Cards.
	static let card: CGFloat = 12
}

enum RowMetrics {
	/// How far a row's highlight reaches past its content on both sides, so the content lines up with the card's while
	/// the hover wash and the selection tint keep a margin around it.
	static let outset = Spacing.small
}
