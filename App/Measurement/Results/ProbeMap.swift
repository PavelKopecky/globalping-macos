import GlobalpingKit
import SwiftUI

/// The probes on a flat world map in the palette's own colours, each a dot in the colour of its result for the
/// overview target, as on the globalping.io map. Probes sit at their city's coordinates, so several often share a
/// dot, which takes the colour of their worst result. The map is cropped to the probes and takes no scroll or drag
/// gestures. A dot's card, with each of its probes' results for every target, network and place, shows while the
/// pointer is over the dot; clicking a dot pins its card, listing all of the dot's probes, until a click elsewhere
/// on the map.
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

	/// The dot under the pointer and the pinned one, by their group's id.
	@State private var hoveredGroup: Int?
	@State private var pinnedGroup: Int?
	/// Where the pinned card shows, in the map's coordinates: the pointer and clicks there are the card's, not the
	/// dots' under it.
	@State private var pinnedCardFrame: CGRect?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private nonisolated static let coordinateSpace = "ProbeMap"

	var body: some View {
		GeometryReader { geometry in
			let groups = groups
			let viewport = MapViewport(fitting: groups.map(\.point), in: geometry.size)
			let dots = groups.map { group in
				ProbeDots.Dot(id: group.id, tone: tone(of: group.markers[0]), position: viewport.position(of: group.point))
			}
			// The pointer's dot goes before the pinned one, so hovering another dot shows its card for as long.
			let shownGroup = hoveredGroup ?? pinnedGroup

			ZStack(alignment: .topLeading) {
				MapLand(viewport: viewport)
					.equatable()

				ProbeDots(dots: dots)
					.equatable()

				if let dot = dots.first(where: { $0.id == shownGroup }) {
					ProbeDot(tone: dot.tone, diameter: ProbeDots.emphasisedDiameter)
						.position(dot.position)
						.id(dot.id)
						.transition(.opacity)
				}

				ProbeCardLayout {
					if let group = groups.first(where: { $0.id == shownGroup }) {
						let isPinned = group.id == pinnedGroup

						ProbeCard(group: group, targets: targets, type: type, showsAll: isPinned)
							// Also reported when the card under the pointer gets pinned without changing its frame.
							.onGeometryChange(for: CGRect?.self) { proxy in
								isPinned ? proxy.frame(in: .named(Self.coordinateSpace)) : nil
							} action: { frame in
								if let frame {
									pinnedCardFrame = frame
								}
							}
							.layoutValue(key: ProbeCardAnchor.self, value: viewport.position(of: group.point))
							// A card for another dot fades in where it belongs rather than sliding over from the last one.
							.id(group.id)
							.transition(.opacity)
					}
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
			.coordinateSpace(.named(Self.coordinateSpace))
			// One hover and one click for the whole map, finding the dot under the pointer, rather than one per dot:
			// a measurement has up to hundreds of probes, and the pointer would be hit-tested against each.
			.contentShape(.rect)
			.onContinuousHover { phase in
				switch phase {
					case .active(let location): hover(isOnPinnedCard(location) ? nil : ProbeDots.dot(at: location, in: dots))
					case .ended: hover(nil)
				}
			}
			.gesture(SpatialTapGesture().onEnded { tap in
				if !isOnPinnedCard(tap.location) {
					pin(ProbeDots.dot(at: tap.location, in: dots))
				}
			})
		}
		.clipShape(.rect(cornerRadius: CornerRadius.control))
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Map of \(markers.count) probes")
		.accessibilityValue(places)
		.accessibilityHint("The table lists each probe’s result.")
	}

	/// The markers by their position on the map, in the order of each position's first probe, with the worst result
	/// first within each.
	private var groups: [MarkerGroup] {
		var indices: [MapPoint: Int] = [:]
		var groups: [[Marker]] = []

		for marker in markers {
			if let index = indices[marker.point] {
				groups[index].append(marker)
			} else {
				indices[marker.point] = groups.count
				groups.append([marker])
			}
		}

		return groups.map { markers in
			MarkerGroup(id: markers[0].id, place: markers[0].location.placeName, markers: markers.sorted { severity(of: $0) > severity(of: $1) })
		}
	}

	private func summary(of marker: Marker) -> ResultSummary? {
		marker.summaries.indices.contains(overviewTarget) ? marker.summaries[overviewTarget] : nil
	}

	private func tone(of marker: Marker) -> LatencyScale.Tone {
		summary(of: marker).map { LatencyScale.tone(for: $0, type: type) } ?? .pending
	}

	/// How bad a probe's result is, by its tone: a failure, then an error status, then the slowest latency, and last
	/// a probe that has not reported yet.
	private func severity(of marker: Marker) -> (Int, Double) {
		switch tone(of: marker) {
			case .pending: (0, 0)
			case .latency: (1, summary(of: marker)?.latency ?? 0)
			case .error: (2, 0)
			case .unavailable: (3, 0)
		}
	}

	private func hover(_ id: Int?) {
		guard hoveredGroup != id else {
			return
		}

		withAnimation(Motion.reduced(Motion.hover, reduceMotion)) {
			hoveredGroup = id
		}
	}

	private func pin(_ id: Int?) {
		// The same card stays pinned, and keeps its frame, when its dot is clicked again.
		if id != pinnedGroup {
			pinnedCardFrame = nil
		}

		withAnimation(Motion.reduced(Motion.hover, reduceMotion)) {
			pinnedGroup = id
		}
	}

	private func isOnPinnedCard(_ location: CGPoint) -> Bool {
		pinnedGroup != nil && pinnedCardFrame?.contains(location) == true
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

/// The probes at one position on the map, which share a dot and a card.
private struct MarkerGroup: Identifiable {
	/// The position's first probe's id and place, which stay the same as its probes report.
	let id: Int
	let place: String
	/// At least one, the worst result first.
	let markers: [ProbeMap.Marker]

	var point: MapPoint {
		markers[0].point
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

/// Every position's dot on the map, drawn at once. They are drawn again only when a dot's place or colour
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

	/// The dot under `location`: the topmost, as later dots are drawn over earlier ones.
	static func dot(at location: CGPoint, in dots: [Dot]) -> Int? {
		dots.last { dot in
			hypot(dot.position.x - location.x, dot.position.y - location.y) <= diameter / 2
		}?.id
	}
}

/// One dot, the one whose card shows.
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

/// The probes of a dot with their results, networks and places, as in the globalping.io map's popup. For one probe
/// and a single target, its result first and largest; for one probe when comparing, the network and place first,
/// then each target's result on a row of its own. Several probes share their place above a row for each, worst
/// result first, with each target's result in a column of its own: as many as the map has room for while the
/// pointer is over the dot, and all of them, scrolling within that room, once the card is pinned.
private struct ProbeCard: View {
	let group: MarkerGroup
	let targets: [String]
	let type: MeasurementType
	/// Whether the card lists every probe, rather than the first few and how many more there are.
	let showsAll: Bool

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: CornerRadius.control)

		Group {
			if group.markers.count > 1 {
				list
			} else if targets.count > 1 {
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

	/// The only probe of a card for one.
	private var marker: ProbeMap.Marker {
		group.markers[0]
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

	/// The most probes a card lists before it is pinned: more than the tallest map has room for.
	static let maximumHoverRows = 12

	private var list: some View {
		let markers = group.markers

		return VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(spacing: Spacing.xSmall) {
				Text(group.place)
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)
					.lineLimit(1)

				Text("· \(markers.count) probes")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
					.fixedSize()
			}

			ViewThatFits(in: .vertical) {
				if showsAll {
					// Every probe, scrolling only where the map has no room for all of them.
					rows(markers[...])

					ScrollView {
						rows(markers[...])
					}
					.scrollBounceBehavior(.basedOnSize)
					.scrollIndicatorsFlash(onAppear: true)
				} else {
					// As many probes as the map has room for, and how to see the rest.
					ForEach((1...min(markers.count, Self.maximumHoverRows)).reversed(), id: \.self) { count in
						VStack(alignment: .leading, spacing: Spacing.small) {
							rows(markers.prefix(count))

							if count < markers.count {
								Text("and \(markers.count - count) more · click to see all")
									.font(.gpSubLabel)
									.foregroundStyle(.gpTextSecondary)
							}
						}
					}
				}
			}
		}
	}

	private func rows(_ markers: ArraySlice<ProbeMap.Marker>) -> some View {
		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: Spacing.xSmall) {
			// When comparing, rows span the grid, with each target's results in a column of their own width.
			if targets.count > 1 {
				HStack(spacing: Spacing.large) {
					Spacer(minLength: 0)

					ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
						Text(target)
							.font(.gpColumnHeader)
							.foregroundStyle(.gpTextTertiary)
							.lineLimit(1)
							.truncationMode(.middle)
							.frame(width: ProbeCardRow.resultWidth, alignment: .trailing)
					}
				}
			}

			ForEach(markers) { marker in
				ProbeCardRow(marker: marker, place: marker.location.placeName == group.place ? nil : marker.location.placeName, type: type)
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

/// One probe on a card for several, in the card's grid: its network, its place when it differs from the card's, and
/// each target's result. With a single target they share a grid row; when comparing, the probe spans the grid and
/// its network has a line of its own, so that it stays readable, above the place and the results under their
/// targets.
private struct ProbeCardRow: View {
	let marker: ProbeMap.Marker
	let place: String?
	let type: MeasurementType

	/// The width of a target's results and its name above them when comparing: room for `Probe offline`.
	static let resultWidth: CGFloat = 88

	var body: some View {
		if marker.summaries.count > 1 {
			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				network

				HStack(alignment: .firstTextBaseline, spacing: Spacing.large) {
					if let place {
						placeText(place)
					}

					Spacer(minLength: 0)

					results
						.frame(width: Self.resultWidth, alignment: .trailing)
				}
			}
			// Apart from the probe above, closer to its own results.
			.padding(.top, Spacing.xSmall)
		} else {
			GridRow {
				VStack(alignment: .leading, spacing: 1) {
					network

					if let place {
						placeText(place)
					}
				}

				results
					.fixedSize()
					.gridColumnAlignment(.trailing)
			}
		}
	}

	private var network: some View {
		Text(marker.location.networkName)
			.font(.gpBody)
			.foregroundStyle(.gpTextPrimary)
			.lineLimit(1)
	}

	private func placeText(_ place: String) -> some View {
		Text(place)
			.font(.gpSubLabel)
			.foregroundStyle(.gpTextSecondary)
			.lineLimit(1)
	}

	private var results: some View {
		ForEach(Array(marker.summaries.enumerated()), id: \.offset) { _, summary in
			ProbeCardTiming(summary: summary, type: type)
				.font(.gpBodyMedium)
		}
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

/// Places each card above its dot, or below it where the map has no room above, or where a tall card has room
/// neither above nor below, beside it on the side with more room, narrowed to fit there if it can; always within
/// the map's edges so that its clipping never cuts the card.
private struct ProbeCardLayout: Layout {
	static let maximumWidth: CGFloat = 320
	/// The narrowest a card gets to fit beside its dot; any narrower would cut its networks short, so it covers the
	/// dot instead.
	static let minimumBesideWidth: CGFloat = 240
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
			// A card that can scroll takes no more than the map's height.
			let height = max(bounds.height - 2 * Self.margin, 0)
			var size = subview.sizeThatFits(ProposedViewSize(width: width, height: height))
			let above = anchor.y - Self.gap - size.height
			let below = anchor.y + Self.gap
			let origin: CGPoint

			if above >= Self.margin || below + size.height <= bounds.height - Self.margin {
				origin = CGPoint(x: anchor.x - size.width / 2, y: above >= Self.margin ? above : below)
			} else {
				let right = anchor.x + Self.gap
				let rightRoom = bounds.width - Self.margin - right
				let leftRoom = anchor.x - Self.gap - Self.margin

				size = subview.sizeThatFits(ProposedViewSize(width: min(width, max(rightRoom, leftRoom, Self.minimumBesideWidth)), height: height))
				origin = CGPoint(x: rightRoom >= leftRoom ? right : anchor.x - Self.gap - size.width, y: anchor.y - size.height / 2)
			}

			let x = min(max(origin.x, Self.margin), bounds.width - Self.margin - size.width)
			let y = min(max(origin.y, Self.margin), bounds.height - Self.margin - size.height)

			subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(size))
		}
	}
}

/// The centre of the dot a card belongs to, in the map's coordinates.
private struct ProbeCardAnchor: LayoutValueKey {
	static let defaultValue = CGPoint.zero
}

/// A place on the map.
private struct MapPoint: Hashable {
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
