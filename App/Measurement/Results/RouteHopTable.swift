import GlobalpingKit
import SwiftUI

/// A traceroute or MTR path as a table: hop number, host, ASN, loss and latency, plus standard deviation and jitter
/// for MTR. Each hop charts its packets on a scale shared by the path, as the probe table charts a probe's, so the
/// slow segment of the path stands out. A red dot marks the loss of a hop that answered some packets but not all,
/// and of the last hop whenever it lost any: a hop that never answers is just one that doesn't reply to probes. The
/// host takes the spare width. Where the full table would not fit, the standard deviation, jitter and packets give
/// way, so it never reaches past its card.
struct RouteHopTable: View {
	let hops: [RouteHop]
	let type: MeasurementType

	private static let rowHeight: CGFloat = 36

	private var isMtr: Bool {
		type == .mtr
	}

	var body: some View {
		ViewThatFits(in: .horizontal) {
			table(isCompact: false)
			table(isCompact: true)
		}
	}

	private func table(isCompact: Bool) -> some View {
		let scale = max(hops.compactMap(\.worst).max() ?? 1, 1)

		return Grid(alignment: .leading, horizontalSpacing: Spacing.medium, verticalSpacing: 0) {
			GridRow {
				header("#").gridColumnAlignment(.trailing)
				header("Host")

				if isMtr {
					header("ASN")
				}

				header("Loss %").gridColumnAlignment(.trailing)
				header("Min ms").gridColumnAlignment(.trailing)
				header("Avg ms").gridColumnAlignment(.trailing)
				header("Max ms").gridColumnAlignment(.trailing)

				if isMtr && !isCompact {
					header("StDev ms").gridColumnAlignment(.trailing)
					header("Jitter ms").gridColumnAlignment(.trailing)
				}

				if !isCompact {
					header("Packets")
				}
			}
			.padding(.bottom, Spacing.small)

			Hairline(.rule)
				.gridCellUnsizedAxes(.horizontal)

			ForEach(hops) { hop in
				if hop.id != hops.first?.id {
					Hairline(.row)
						.gridCellUnsizedAxes(.horizontal)
				}

				GridRow {
					Text(hop.number, format: .number)
						.foregroundStyle(.gpTextTertiary)
						.frame(height: Self.rowHeight)
						.accessibilityHidden(true)

					// The row reads as one element, from its widest cell.
					host(hop)
						.accessibilityElement(children: .ignore)
						.accessibilityLabel(Self.spokenHop(hop))

					Group {
						if isMtr {
							Text(hop.asns.isEmpty ? "–" : hop.asns.map { "AS\($0)" }.joined(separator: ", "))
								.foregroundStyle(.gpTextSecondary)
								.lineLimit(1)
						}

						HStack(spacing: Spacing.iconGap) {
							if marksLoss(hop) {
								FailureDot()
							}

							Text(hop.loss.map(\.formattedPercent) ?? "–")
						}

						Text(hop.best.latencyText)
						Text(hop.average.latencyText)
							.fontWeight(.medium)
						Text(hop.worst.latencyText)

						if isMtr && !isCompact {
							Text(hop.standardDeviation.latencyText)
							Text(hop.jitter.latencyText)
						}

						if !isCompact {
							PacketBars(packets: hop.packetRTTs, scale: scale, type: type)
								.opacity(hop.isSilent ? 0 : 1)
						}
					}
					.accessibilityHidden(true)
				}
				.font(.gpBody.monospacedDigit())
				.foregroundStyle(.gpTextPrimary)
			}
		}
		.textSelection(.enabled)
	}

	/// Whether a hop's loss gets a red dot: it answered some packets but not all, or it is the last hop and lost any.
	private func marksLoss(_ hop: RouteHop) -> Bool {
		hop.received < hop.sent && (hop.received > 0 || hop.id == hops.last?.id)
	}

	/// A hop in words, as `Hop 6, chi-bb2-link.ip.twelve99.net, 62.115.141.183, loss 33 percent, average 12.7
	/// milliseconds`, or `Hop 3, no reply`.
	private static func spokenHop(_ hop: RouteHop) -> String {
		guard !(hop.isSilent && hop.address == nil) else {
			return "Hop \(hop.number), no reply"
		}

		let names = [hop.hostname, hop.address == hop.hostname ? nil : hop.address].compactMap(\.self)
		let figures = [
			hop.loss.map { "loss \($0.formattedPercent) percent" },
			hop.average.map { "average \($0.formattedLatency) milliseconds" },
		]

		return (["Hop \(hop.number)"] + names + figures.compactMap(\.self)).joined(separator: ", ")
	}

	private func header(_ title: String) -> some View {
		Text(title)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
			.lineLimit(1)
	}

	@ViewBuilder
	private func host(_ hop: RouteHop) -> some View {
		if hop.isSilent && hop.address == nil {
			Text("No reply")
				.foregroundStyle(.gpTextTertiary)
		} else {
			VStack(alignment: .leading, spacing: 1) {
				Text(hop.hostname ?? hop.address ?? "–")
					.lineLimit(1)
					.truncationMode(.middle)
					.help(hop.hostname ?? hop.address ?? "")

				if let address = hop.address, let hostname = hop.hostname, address != hostname {
					Text(address)
						.font(.gpSubLabel.monospacedDigit())
						.foregroundStyle(.gpTextTertiary)
				}
			}
			// A long hostname truncates rather than counting towards the width the full table needs.
			.frame(minWidth: 120, idealWidth: 180, maxWidth: .infinity, alignment: .leading)
		}
	}
}
