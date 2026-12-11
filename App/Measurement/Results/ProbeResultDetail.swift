import GlobalpingKit
import SwiftUI

/// The expanded result of one probe for one target: a strip of the facts the table row doesn't show, `extraFacts`
/// first and then the type's own, over the type's sections. It draws no surface and no padding: the open row it sits
/// in does. A failed test shows its raw output, after the reason with `showsReason`, for a compared target whose row
/// has no room for it.
struct ProbeResultDetail: View {
	let result: TestResult?
	let type: MeasurementType
	/// Facts to show before the type's own, such as the figures of the columns the table has no room for.
	var extraFacts: [DetailFact] = []
	var showsReason = false

	private var facts: [DetailFact] {
		let typeFacts: [DetailFact] = switch result {
			case .finished(.ping(let ping)): Self.facts(of: ping)
			case .finished(.traceroute(let traceroute)): DetailFact.resolvedTarget(address: traceroute.resolvedAddress, hostname: traceroute.resolvedHostname)
			case .finished(.mtr(let mtr)): DetailFact.resolvedTarget(address: mtr.resolvedAddress, hostname: mtr.resolvedHostname)
			case .finished(.dns(let dns)): DnsResultDetail.facts(of: dns)
			case .finished(.http(let http)): HttpResultDetail.facts(of: http)
			default: []
		}

		return extraFacts + typeFacts
	}

	var body: some View {
		let facts = facts

		DetailSections {
			if !facts.isEmpty {
				DetailFactStrip(facts: facts)
			}

			sections
		}
	}

	@ViewBuilder
	private var sections: some View {
		switch result {
			case .finished(.ping):
				// Its facts say it all; the row's graph charts the packets.
				EmptyView()
			case .finished(.traceroute(let traceroute)):
				RouteHopTable(hops: traceroute.routeHops, type: type)
			case .finished(.mtr(let mtr)):
				RouteHopTable(hops: mtr.routeHops, type: type)
			case .finished(.dns(let dns)):
				DnsResultDetail(result: dns)
			case .finished(.http(let http)):
				HttpResultDetail(result: http)
			case .failed(let rawOutput, let source):
				VStack(alignment: .leading, spacing: Spacing.small) {
					if showsReason {
						ProbeResultReason(text: ResultText.failureDescription(source: source, rawOutput: rawOutput), isFailure: true)
					}

					RawOutputText(text: rawOutput)
				}
			case .offline:
				if showsReason {
					ProbeResultReason(text: "Probe offline", isFailure: false)
				}
			case .inProgress(let rawOutput):
				if rawOutput.isEmpty {
					note("Waiting for the probe…")
				} else {
					RawOutputText(text: rawOutput)
				}
			case nil:
				note("Waiting for this target’s measurement…")
		}
	}

	/// Where the target resolved to, the packets' TTL, how many came back and every packet's round-trip time, as
	/// ping printed it, or `Lost`.
	private static func facts(of result: PingResult) -> [DetailFact] {
		var facts = DetailFact.resolvedTarget(address: result.resolvedAddress, hostname: result.resolvedHostname)

		if let ttl = result.timings.first?.ttl {
			facts.append(DetailFact("TTL", "\(ttl)"))
		}

		facts.append(DetailFact("Received", "\(result.stats.rcv) of \(result.stats.total)", isProblem: result.stats.rcv < result.stats.total))

		if !result.packetRTTs.isEmpty {
			facts.append(DetailFact("Packets ms", result.packetRTTs.map { $0?.formattedPacketRTT ?? "Lost" }.joined(separator: " · ")))
		}

		return facts
	}

	private func note(_ text: String) -> some View {
		Text(text)
			.font(.gpBody)
			.foregroundStyle(.gpTextSecondary)
	}
}

/// A named value of a probe's detail, for a `DetailFactStrip`.
struct DetailFact: Identifiable {
	let label: String
	let value: String
	/// Puts a red dot before the value.
	var isProblem = false

	var id: String {
		label
	}

	init(_ label: String, _ value: String, isProblem: Bool = false) {
		self.label = label
		self.value = value
		self.isProblem = isProblem
	}

	/// Where the target resolved to: its address and, when it says something else, its hostname.
	static func resolvedTarget(address: String?, hostname: String?) -> [DetailFact] {
		var facts: [DetailFact] = []

		if let address {
			facts.append(DetailFact("Address", address))
		}

		if let hostname, hostname != address {
			facts.append(DetailFact("Hostname", hostname))
		}

		return facts
	}
}

/// Facts in a row, each its label over its value, wrapping onto more lines where they don't fit.
private struct DetailFactStrip: View {
	let facts: [DetailFact]

	var body: some View {
		FactFlowLayout(spacing: Spacing.xLarge, lineSpacing: Spacing.medium) {
			ForEach(facts) { fact in
				VStack(alignment: .leading, spacing: Spacing.xxSmall) {
					Text(fact.label)
						.font(.gpColumnHeader)
						.foregroundStyle(.gpTextTertiary)
						.lineLimit(1)

					HStack(spacing: Spacing.iconGap) {
						if fact.isProblem {
							FailureDot()
						}

						Text(fact.value)
							.font(.gpBody)
							.monospacedDigit()
							.foregroundStyle(.gpTextPrimary)
							.lineLimit(2)
							.truncationMode(.middle)
							.textSelection(.enabled)
					}
				}
				// Read as "Address, 104.16.85.20".
				.accessibilityElement(children: .combine)
			}
		}
	}
}

/// Places its subviews at their ideal sizes in reading order, `spacing` apart, starting a new line where the next one
/// doesn't fit. A subview wider than a line gets the line's width.
private struct FactFlowLayout: Layout {
	let spacing: CGFloat
	let lineSpacing: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		arrange(subviews, in: proposal.width ?? .infinity).size
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		for (subview, frame) in zip(subviews, arrange(subviews, in: bounds.width).frames) {
			subview.place(
				at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
				proposal: ProposedViewSize(width: frame.width, height: frame.height)
			)
		}
	}

	private func arrange(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
		var frames: [CGRect] = []
		var x: CGFloat = 0
		var y: CGFloat = 0
		var lineHeight: CGFloat = 0
		var maxX: CGFloat = 0

		for subview in subviews {
			var size = subview.sizeThatFits(.unspecified)

			if size.width > width {
				size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
			}

			if x > 0 && x + size.width > width {
				x = 0
				y += lineHeight + lineSpacing
				lineHeight = 0
			}

			frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
			maxX = max(maxX, x + size.width)
			x += size.width + spacing
			lineHeight = max(lineHeight, size.height)
		}

		return (frames, CGSize(width: maxX, height: y + lineHeight))
	}
}

/// The parts of a probe's detail, one under the other, `Spacing.card` apart. Every view of the content is a part,
/// including those of a type's detail view whose body lists several.
struct DetailSections<Content: View>: View {
	@ViewBuilder var content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.card) {
			content
		}
	}
}

/// The heading of a part of a probe's detail, optionally followed on its baseline by a summary, such as how many
/// packets came back, with a red dot before it when the summary reports a problem.
struct DetailHeading: View {
	let title: String
	var summary: String?
	var isProblem = false

	init(_ title: String, summary: String? = nil, isProblem: Bool = false) {
		self.title = title
		self.summary = summary
		self.isProblem = isProblem
	}

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 0) {
			Text(title)
				.font(.gpBodySemibold)
				.foregroundStyle(.gpTextPrimary)

			if let summary {
				if isProblem {
					FailureDot()
						// Centred on the summary's digits rather than standing on its baseline.
						.alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
						.padding(.leading, Spacing.small)
				}

				Text(summary)
					.font(.gpCaption)
					.foregroundStyle(.gpTextSecondary)
					.padding(.leading, isProblem ? Spacing.iconGap : Spacing.small)
			}
		}
		// Read as "Packets, 3 of 3 received".
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}
}

/// A named value in a grid of a probe's detail.
struct DetailRow: View {
	enum Style {
		/// Body text over up to three lines.
		case regular
		/// Body text over as many lines as it needs, such as a list of names.
		case wrapping
		/// Smaller monospaced text over as many lines as it needs, for long values such as a fingerprint.
		case compact
	}

	let title: String
	let value: String
	var style = Style.regular

	init(_ title: String, _ value: String, style: Style = .regular) {
		self.title = title
		self.value = value
		self.style = style
	}

	var body: some View {
		GridRow {
			Text(title)
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.fixedSize()

			Text(value)
				.font(style == .compact ? .system(size: 11, design: .monospaced) : .gpBody)
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(style == .regular ? 3 : nil)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}
