import GlobalpingKit
import SwiftUI

/// The probes on a flat world map in the palette's own colours, each a dot in the colour of its result for the
/// overview target, as on the globalping.io map. The map is cropped to the probes and takes no scroll or drag
/// gestures. A probe's card, with its result for every target, its network and its place, shows while the pointer
/// is over its dot; clicking a dot pins its card until a click elsewhere on the map.
struct ProbeMap: View {
	struct Marker: Identifiable {
		let id: Int
		let location: ProbeLocation
		/// The result of each target, in target order; `nil` while a target has not reported the probe yet.
		let summaries: [ResultSummary?]

		fileprivate var point: MapPoint {
			MapPoint(latitude: location.latitude, longitude: location.longitude)
		}
	}

	let markers: [Marker]
	/// The targets' names, in the order of the markers' summaries.
	let targets: [String]
	/// The target whose results colour the dots.
	let overviewTarget: Int
	let type: MeasurementType

	@State private var hoveredMarker: Int?
	@State private var pinnedMarker: Int?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		GeometryReader { geometry in
			let viewport = MapViewport(fitting: markers.map(\.point), in: geometry.size)
			let dots = markers.map { marker in
				ProbeDots.Dot(id: marker.id, tone: tone(of: marker), position: viewport.position(of: marker.point))
			}
			// The pointer's probe goes before the pinned one, so hovering another dot shows its card for as long.
			let shownMarker = hoveredMarker ?? pinnedMarker

			ZStack(alignment: .topLeading) {
				MapLand(viewport: viewport)
					.equatable()

				ProbeDots(dots: dots)
					.equatable()

				if let dot = dots.first(where: { $0.id == shownMarker }) {
					ProbeDot(tone: dot.tone, diameter: ProbeDots.emphasisedDiameter)
						.position(dot.position)
						.id(dot.id)
						.transition(.opacity)
				}

				ProbeCardLayout {
					if let marker = markers.first(where: { $0.id == shownMarker }) {
						ProbeCard(marker: marker, targets: targets, type: type)
							.layoutValue(key: ProbeCardAnchor.self, value: viewport.position(of: marker.point))
							// A card for another probe fades in where it belongs rather than sliding over from the last one.
							.id(marker.id)
							.transition(.opacity)
					}
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
			// One hover and one click for the whole map, finding the dot under the pointer, rather than one per dot:
			// a measurement has up to hundreds of probes, and the pointer would be hit-tested against each.
			.contentShape(.rect)
			.onContinuousHover { phase in
				switch phase {
					case .active(let location): hover(ProbeDots.dot(at: location, in: dots))
					case .ended: hover(nil)
				}
			}
			.gesture(SpatialTapGesture().onEnded { tap in
				pin(ProbeDots.dot(at: tap.location, in: dots))
			})
		}
		.clipShape(.rect(cornerRadius: CornerRadius.control))
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Map of \(markers.count) probes")
		.accessibilityValue(places)
		.accessibilityHint("The table lists each probe’s result.")
	}

	private func tone(of marker: Marker) -> LatencyScale.Tone {
		let summary = marker.summaries.indices.contains(overviewTarget) ? marker.summaries[overviewTarget] : nil

		return summary.map { LatencyScale.tone(for: $0, type: type) } ?? .pending
	}

	private func hover(_ id: Int?) {
		guard hoveredMarker != id else {
			return
		}

		withAnimation(Motion.reduced(Motion.hover, reduceMotion)) {
			hoveredMarker = id
		}
	}

	private func pin(_ id: Int?) {
		withAnimation(Motion.reduced(Motion.hover, reduceMotion)) {
			pinnedMarker = id
		}
	}

	/// The probes' places, most probes first: `Frankfurt 3, Ashburn 2, Tokyo`.
	private var places: String {
		let counts = Dictionary(grouping: markers, by: \.location.placeName).mapValues(\.count)
		let places = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(10).map { place, count in
			count > 1 ? "\(place) \(count)" : place
		}

		return ListFormatter.localizedString(byJoining: places) + (counts.count > 10 ? ", and \(counts.count - 10) more places" : "")
	}
}

/// The water and the land of the part of the world a viewport shows. It is drawn again only when the viewport or
/// the appearance changes, not with every result or hovered dot.
private struct MapLand: View, Equatable {
	let viewport: MapViewport

	// Read so that the colours are resolved again when the appearance changes.
	@Environment(\.colorScheme) private var colorScheme

	nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.viewport == rhs.viewport
	}

	var body: some View {
		Canvas { context, size in
			context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.gpWash))

			// A view over the map's west edge shows the end of one copy of the world and the start of the next.
			for offset in viewport.worldOffsets {
				let land = WorldMap.land.applying(viewport.transform(worldOffset: offset))

				context.fill(land, with: .color(.gpMapLand))
				// Closes the hairline gaps between neighbouring countries, whose outlines were simplified apart.
				context.stroke(land, with: .color(.gpMapLand), lineWidth: 0.75)
			}
		}
		.id(colorScheme)
	}
}

/// Every probe's dot at its place on the map, drawn at once. They are drawn again only when a dot's place or colour
/// changes, not when the pointer moves between them.
private struct ProbeDots: View, Equatable {
	struct Dot: Equatable {
		let id: Int
		let tone: LatencyScale.Tone
		let position: CGPoint
	}

	nonisolated static let diameter: CGFloat = 12
	/// The dot whose card shows, drawn over the others.
	nonisolated static let emphasisedDiameter: CGFloat = 16

	let dots: [Dot]

	// Read so that the colours are resolved again when the appearance changes.
	@Environment(\.colorScheme) private var colorScheme

	nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
		lhs.dots == rhs.dots
	}

	var body: some View {
		Canvas { context, _ in
			for dot in dots {
				let frame = CGRect(x: dot.position.x - Self.diameter / 2, y: dot.position.y - Self.diameter / 2, width: Self.diameter, height: Self.diameter)

				// The ring, in the card's colour, separates dots that overlap.
				context.fill(Path(ellipseIn: frame), with: .color(.gpCard))
				context.fill(Path(ellipseIn: frame.insetBy(dx: 2, dy: 2)), with: .color(Color(tone: dot.tone)))
			}
		}
		.id(colorScheme)
		.accessibilityHidden(true)
	}

	/// The probe whose dot is under `location`: the topmost, as later dots are drawn over earlier ones.
	static func dot(at location: CGPoint, in dots: [Dot]) -> Int? {
		dots.last { dot in
			hypot(dot.position.x - location.x, dot.position.y - location.y) <= diameter / 2
		}?.id
	}
}

/// One dot, for the probe whose card shows.
private struct ProbeDot: View {
	let tone: LatencyScale.Tone
	let diameter: CGFloat

	var body: some View {
		Circle()
			.fill(Color(tone: tone))
			.padding(2)
			.background(.gpCard, in: .circle)
			.frame(width: diameter, height: diameter)
			.allowsHitTesting(false)
	}
}

/// A probe's result, network and place, as in the globalping.io map's popup: for a single target its result first
/// and largest; when comparing, the network and place first, then each target's result on a row of its own.
private struct ProbeCard: View {
	let marker: ProbeMap.Marker
	let targets: [String]
	let type: MeasurementType

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

		Group {
			if targets.count > 1 {
				comparison
			} else {
				single
			}
		}
		.padding(.horizontal, Spacing.medium)
		.padding(.vertical, Spacing.small + Spacing.xxSmall)
		.background {
			shape
				.fill(.gpCard)
				.overlay { shape.strokeBorder(.gpCardBorder) }
				.shadow(color: .gpShadow.opacity(0.18), radius: 8, y: 3)
		}
	}

	private var single: some View {
		VStack(alignment: .leading, spacing: Spacing.xxSmall) {
			ProbeCardTiming(summary: marker.summaries.first ?? nil, type: type)
				.font(.gpCardTitle)
				.padding(.bottom, Spacing.xxSmall)

			network
			place
		}
	}

	private var comparison: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				network
				place
			}

			Grid(alignment: .leading, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.xSmall) {
				ForEach(Array(zip(targets, marker.summaries).enumerated()), id: \.offset) { _, item in
					GridRow {
						Text(item.0)
							.font(.gpBody)
							.foregroundStyle(.gpTextSecondary)
							.lineLimit(1)
							.truncationMode(.middle)

						ProbeCardTiming(summary: item.1, type: type)
							.font(.gpBodyMedium)
							.gridColumnAlignment(.trailing)
					}
				}
			}
		}
	}

	private var network: some View {
		Text(marker.location.networkName)
			.font(.gpBody)
			.foregroundStyle(.gpTextPrimary)
			.lineLimit(1)
	}

	private var place: some View {
		Text(marker.location.placeName)
			.font(.gpSubLabel)
			.foregroundStyle(.gpTextSecondary)
			.lineLimit(1)
	}
}

/// A target's result on a probe's card, worded as the website's map popup words it (`getMarkerTimingText`) and the
/// probe table its reasons: `23.4 ms` in its latency colour, or in secondary text `HTTP 404`, `NXDOMAIN`,
/// `Timed out`, `Target error`, `Probe offline` or `In progress`.
private struct ProbeCardTiming: View {
	let summary: ResultSummary?
	let type: MeasurementType

	var body: some View {
		if let summary, summary.errorStatus == nil, let latency = summary.latency {
			Text(latency.formattedLatency + " ms")
				.monospacedDigit()
				.gpLatencyForeground(latency, type: type)
		} else {
			Text(summary.map(Self.text(of:)) ?? "In progress")
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
		}
	}

	/// A result without a latency to show, or with an error status that matters more.
	private static func text(of summary: ResultSummary) -> String {
		switch summary.errorStatus {
			case .http:
				if let code = summary.httpStatusCode {
					return "HTTP \(code)"
				}
			case .dns:
				// As the probe table's answers say it.
				if let problem = DnsAnswersText.problem(of: summary) {
					return problem
				}
			case nil:
				break
		}

		return switch summary.headline {
			case .inProgress: "In progress"
			case .latency(let latency, _): latency.formattedLatency + " ms"
			case .noTiming: "Timed out"
			case .failed(let source): source.failureText
			case .offline: "Probe offline"
		}
	}
}

/// Places each probe's card above its dot, or below it where the map has no room above, and within the map's edges
/// so that its clipping never cuts the card.
private struct ProbeCardLayout: Layout {
	static let maximumWidth: CGFloat = 280
	/// From the dot's centre to the card: half an emphasised dot and a small gap.
	static let gap = ProbeDots.emphasisedDiameter / 2 + Spacing.xSmall + Spacing.xxSmall
	static let margin = Spacing.small

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		proposal.replacingUnspecifiedDimensions()
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for subview in subviews {
			let anchor = subview[ProbeCardAnchor.self]
			let width = min(subview.sizeThatFits(.unspecified).width, Self.maximumWidth, max(bounds.width - 2 * Self.margin, 0))
			let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
			let above = anchor.y - Self.gap - size.height
			let y = above >= Self.margin ? above : anchor.y + Self.gap
			let x = min(max(anchor.x - size.width / 2, Self.margin), bounds.width - Self.margin - size.width)

			subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(size))
		}
	}
}

/// The centre of the dot a card belongs to, in the map's coordinates.
private struct ProbeCardAnchor: LayoutValueKey {
	static let defaultValue = CGPoint.zero
}

/// A place on the map.
private struct MapPoint {
	/// Mercator coordinates in radians: x grows eastwards from `WorldMap.westEdge`, y southwards from the equator.
	let x: CGFloat
	let y: CGFloat

	init(latitude: Double, longitude: Double) {
		x = WorldMap.x(longitude: longitude)
		y = WorldMap.y(latitude: latitude)
	}
}

/// The part of the world a map of a given size shows: the given points with a margin around them, at least a
/// quarter of the way around the world wide and at most once around it, and never past the map's top and bottom
/// edges unless everything fits anyway. Points on both sides of the map's west edge that are closer across it are
/// fitted across it.
private struct MapViewport: Equatable {
	/// Points per radian.
	private let scale: CGFloat
	/// The view position of the map's origin, the equator at its west edge.
	private let origin: CGPoint
	private let size: CGSize
	/// Points up to this x are shown one world further east, across the map's west edge.
	private let wrapsUpTo: CGFloat?

	/// The margin around the points, as a share of their extent, and the smallest extent to show, in radians: 90°
	/// of longitude, so that a single probe still has recognisable land around it.
	private static let margin: CGFloat = 0.3
	private static let minimumSpan = CGFloat.pi / 2

	init(fitting points: [MapPoint], in size: CGSize) {
		// Before layout the view has no size; any scale will do then.
		let size = CGSize(width: max(size.width, 1), height: max(size.height, 1))
		self.size = size

		let sorted = points.map(\.x).sorted()
		var wrapsUpTo: CGFloat?

		// The widest gap between neighbouring points is where the view should not look. It usually spans the
		// map's edge; when it lies inside the map, the points west of it are closer across the edge.
		if let first = sorted.first, let last = sorted.last {
			var widest = first + WorldMap.width - last

			for (west, east) in zip(sorted, sorted.dropFirst()) where east - west > widest {
				widest = east - west
				wrapsUpTo = west
			}
		}

		self.wrapsUpTo = wrapsUpTo

		let xs = points.map { point in point.x + (wrapsUpTo.map { point.x <= $0 } ?? false ? WorldMap.width : 0) }
		let ys = points.map(\.y)
		let center = CGPoint(
			x: ((xs.min() ?? 0) + (xs.max() ?? WorldMap.width)) / 2,
			y: ((ys.min() ?? WorldMap.top) + (ys.max() ?? WorldMap.bottom)) / 2
		)
		let width = max(((xs.max() ?? WorldMap.width) - (xs.min() ?? 0)) * (1 + Self.margin), Self.minimumSpan)
		let height = max(((ys.max() ?? WorldMap.bottom) - (ys.min() ?? WorldMap.top)) * (1 + Self.margin), Self.minimumSpan * size.height / size.width)

		// At most one world wide, so no place shows twice.
		scale = max(min(size.width / width, size.height / height), size.width / WorldMap.width)

		// Keeps the view between the map's top and bottom edges; a view taller than the map centres it.
		let visibleHeight = size.height / scale
		let mapHeight = WorldMap.bottom - WorldMap.top
		let centerY = visibleHeight >= mapHeight
			? (WorldMap.top + WorldMap.bottom) / 2
			: min(max(center.y, WorldMap.top + visibleHeight / 2), WorldMap.bottom - visibleHeight / 2)

		origin = CGPoint(x: size.width / 2 - center.x * scale, y: size.height / 2 - centerY * scale)
	}

	func position(of point: MapPoint) -> CGPoint {
		let x = point.x + (wrapsUpTo.map { point.x <= $0 } ?? false ? WorldMap.width : 0)

		return CGPoint(x: origin.x + x * scale, y: origin.y + point.y * scale)
	}

	/// How many world widths to shift the land by so that copies of it cover the whole view.
	var worldOffsets: [Int] {
		let worldWidth = WorldMap.width * scale
		let first = Int((-origin.x / worldWidth).rounded(.down))
		let last = Int(((size.width - origin.x) / worldWidth).rounded(.up)) - 1

		return Array(first...max(first, last))
	}

	func transform(worldOffset: Int) -> CGAffineTransform {
		CGAffineTransform(translationX: origin.x + CGFloat(worldOffset) * WorldMap.width * scale, y: origin.y).scaledBy(x: scale, y: scale)
	}
}

/// The world's land in a Mercator projection, from `Resources/WorldMap.bin` (see `Scripts/generate-world-map.cjs`
/// for the format): Natural Earth outlines, without Antarctica.
private enum WorldMap {
	/// The longitude of the map's west edge, which lies in the Bering Strait so that no land crosses it.
	static let westEdge = -169.36
	/// The map's extent in Mercator radians: 360° wide, from 84°N to 57°S.
	static let width = 2 * CGFloat.pi
	static let top = y(latitude: 84)
	static let bottom = y(latitude: -57)

	static func x(longitude: Double) -> CGFloat {
		let degrees = longitude < westEdge ? longitude + 360 : longitude

		return CGFloat((degrees - westEdge) * .pi / 180)
	}

	static func y(latitude: Double) -> CGFloat {
		let clamped = min(max(latitude, -85), 85)

		return CGFloat(-log(tan(.pi / 4 + clamped * .pi / 360)))
	}

	/// Every ring of land as one path in Mercator radians.
	static let land: Path = {
		guard let url = Bundle.main.url(forResource: "WorldMap", withExtension: "bin"), let data = try? Data(contentsOf: url) else {
			fatalError("WorldMap.bin is missing from the app bundle")
		}

		var offset = 0

		func read<Integer: FixedWidthInteger>(_ type: Integer.Type) -> Integer {
			defer { offset += MemoryLayout<Integer>.size }

			return Integer(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) })
		}

		var path = Path()

		for _ in 0..<read(UInt32.self) {
			let points = (0..<read(UInt32.self)).map { _ in
				let longitude = Double(read(Int16.self)) / 100
				let latitude = Double(read(Int16.self)) / 100

				// Longitudes are stored eastwards from the west edge, already unwrapped.
				return CGPoint(x: CGFloat((longitude - westEdge) * .pi / 180), y: y(latitude: latitude))
			}

			path.addLines(points)
			path.closeSubpath()
		}

		return path
	}()
}
