import GlobalpingKit
import SwiftUI

/// The expanded result of one probe for one target: a strip of the facts the table row doesn't show, the type's own
/// and `extraFacts`, with `accessory` at its trailing end, then the type's sections. Without facts the accessory
/// stands beside the sections. A failed test shows its raw output, after the reason with `showsReason`, for a
/// compared target whose row has no room for it.
struct ProbeResultDetail<Accessory: View>: View {
	let result: TestResult?
	let type: MeasurementType
	/// Facts to show after the type's own, such as the figures of the columns the table has no room for.
	var extraFacts: [DetailFact] = []
	var showsReason = false
	@ViewBuilder var accessory: Accessory

	private var facts: [DetailFact] {
		let typeFacts: [DetailFact] = switch result {
			case .finished(.ping(let ping)): PingResultDetail.facts(of: ping)
			case .finished(.dns(let dns)): DnsResultDetail.facts(of: dns)
			case .finished(.http(let http)): HttpResultDetail.facts(of: http)
			default: []
		}

		return typeFacts + extraFacts
	}

	var body: some View {
		let facts = facts

		if facts.isEmpty {
			HStack(alignment: .top, spacing: Spacing.medium) {
				DetailSections {
					sections
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				accessory
			}
		} else {
			DetailSections {
				HStack(alignment: .top, spacing: Spacing.medium) {
					DetailFactStrip(facts: facts)
						.frame(maxWidth: .infinity, alignment: .leading)

					accessory
				}

				sections
			}
		}
	}

	@ViewBuilder
	private var sections: some View {
		switch result {
			case .finished(.ping(let ping)):
				PingResultDetail(result: ping)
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

	private func note(_ text: String) -> some View {
		Text(text)
			.font(.gpBody)
			.foregroundStyle(.gpTextSecondary)
	}
}

extension ProbeResultDetail where Accessory == EmptyView {
	init(result: TestResult?, type: MeasurementType, extraFacts: [DetailFact] = [], showsReason: Bool = false) {
		self.init(result: result, type: type, extraFacts: extraFacts, showsReason: showsReason) {
			EmptyView()
		}
	}
}

/// A ping result's section: the per-packet round-trip times across the detail. The table row shows the figures.
private struct PingResultDetail: View {
	let result: PingResult

	/// What the table row doesn't show: where the target resolved to, the packets' TTL and how many came back.
	static func facts(of result: PingResult) -> [DetailFact] {
		var facts: [DetailFact] = []

		if let address = result.resolvedAddress {
			facts.append(DetailFact("Address", address))
		}

		if let hostname = result.resolvedHostname, hostname != result.resolvedAddress {
			facts.append(DetailFact("Hostname", hostname))
		}

		if let ttl = result.timings.first?.ttl {
			facts.append(DetailFact("TTL", "\(ttl)"))
		}

		facts.append(DetailFact("Received", "\(result.stats.rcv) of \(result.stats.total)"))

		return facts
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			DetailHeading("Packets")

			RTTSparkline(rtts: result.packetRTTs)
				.frame(maxWidth: .infinity)
				.frame(height: 56)
		}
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

/// The parts of a probe's detail, one under the other, `Spacing.large` apart with a hairline between them. Every
/// view of the content is a part, including those of a type's detail view whose body lists several.
struct DetailSections<Content: View>: View {
	@ViewBuilder var content: Content

	var body: some View {
		Group(subviews: content) { sections in
			VStack(alignment: .leading, spacing: Spacing.large) {
				ForEach(sections) { section in
					if section.id != sections.first?.id {
						Hairline(.rule)
					}

					section
				}
			}
		}
	}
}

/// The heading of a part of a probe's detail.
struct DetailHeading: View {
	let title: String

	init(_ title: String) {
		self.title = title
	}

	var body: some View {
		Text(title)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
			.accessibilityAddTraits(.isHeader)
	}
}

/// A named value in a grid of a probe's detail.
struct DetailRow: View {
	let title: String
	let value: String
	/// A smaller monospaced value that wraps as often as it needs, for long values such as a fingerprint.
	var isCompact = false

	init(_ title: String, _ value: String, isCompact: Bool = false) {
		self.title = title
		self.value = value
		self.isCompact = isCompact
	}

	var body: some View {
		GridRow {
			Text(title)
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.fixedSize()

			Text(value)
				.font(isCompact ? .system(size: 11, design: .monospaced) : .gpBody)
				.monospacedDigit()
				.foregroundStyle(.gpTextPrimary)
				.lineLimit(isCompact ? nil : 3)
				.fixedSize(horizontal: false, vertical: true)
		}
	}
}
