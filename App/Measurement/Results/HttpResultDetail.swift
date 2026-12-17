import GlobalpingKit
import SwiftUI

/// An HTTP result's sections: the timing waterfall beside the TLS certificate where both fit, the response headers and
/// a preview of the body. The table row shows the status, the size, the total time and the address.
struct HttpResultDetail: View {
	let result: HttpResult

	/// Where the target resolved to and the TLS connection's protocol and cipher, with a red dot when the certificate
	/// isn't trusted.
	static func facts(of result: HttpResult) -> [DetailFact] {
		var facts = DetailFact.resolvedTarget(address: result.resolvedAddress, hostname: nil)

		if let tls = result.tls {
			facts.append(DetailFact("TLS", "\(tls.protocol) · \(tls.cipherName)", isProblem: !tls.authorized))
		}

		return facts
	}

	var body: some View {
		// Side by side where both fit, the certificate taking the width the timings leave.
		ViewThatFits(in: .horizontal) {
			HStack(alignment: .top, spacing: Spacing.xLarge) {
				timings
					.frame(minWidth: 340, maxWidth: result.tls == nil ? .infinity : 460, alignment: .leading)

				if let tls = result.tls {
					Hairline(.rule, axis: .vertical)

					TLSCertificateDetail(certificate: tls)
						.frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
				}
			}
			// Lets the hairline reach the bottom of the taller side.
			.fixedSize(horizontal: false, vertical: true)

			DetailSections {
				timings

				if let tls = result.tls {
					TLSCertificateDetail(certificate: tls)
				}
			}
		}

		subsection("Headers") {
			HttpHeaderTable(headers: result.headers)
		}

		subsection("Body", summary: result.truncated ? "First 10 kB" : nil) {
			if let body = result.rawBody, !body.isEmpty {
				HttpBodyPreview(text: body)
			} else {
				Text("No body")
					.font(.gpBody)
					.foregroundStyle(.gpTextTertiary)
			}
		}
	}

	private var timings: some View {
		subsection("Timings") {
			HttpWaterfall(timings: result.timings)
		}
	}

	private func subsection(_ title: String, summary: String? = nil, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			DetailHeading(title, summary: summary)

			content()
		}
	}
}

/// A response body in a monospaced, selectable block, straight on the open row. A long one shows its first
/// lines fading out, with a button that shows all of it; the block never scrolls on its own inside the page.
private struct HttpBodyPreview: View {
	let text: String

	@State private var showsAll = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private static let previewLineCount = 12

	/// Whether the body is longer than the preview, give or take lines that wrap.
	private var isLong: Bool {
		text.count { $0.isNewline } >= Self.previewLineCount || text.count > Self.previewLineCount * 100
	}

	var body: some View {
		let isCut = isLong && !showsAll

		VStack(alignment: .leading, spacing: Spacing.xSmall) {
			Text(text)
				.font(.gpRawOutput)
				.foregroundStyle(.gpTextPrimary)
				.textSelection(.enabled)
				.lineLimit(isCut ? Self.previewLineCount : nil)
				.truncationMode(.tail)
				.fixedSize(horizontal: false, vertical: true)
				.frame(maxWidth: .infinity, alignment: .leading)
				// Fades into the open row the detail sits on.
				.overlay(alignment: .bottom) {
					if isCut {
						LinearGradient(colors: [.gpOpenRow.opacity(0), .gpOpenRow], startPoint: .top, endPoint: .bottom)
							.frame(height: 56)
							.allowsHitTesting(false)
					}
				}
				// The whole body is drawn at once; it shows as its frame grows to it, rather than over the button.
				.gpRevealBounds()

			if isLong {
				Button(showsAll ? "Show Less" : "Show All", systemImage: showsAll ? "chevron.up" : "chevron.down") {
					// The body sits in a row of the lazy probe table, which moves the rows below a shrinking view on
					// their own: rows it builds as they scroll into view would slide across the body. Only growing, which
					// builds none, animates.
					withAnimation(showsAll ? nil : Motion.reduced(Motion.reveal, reduceMotion)) {
						showsAll.toggle()
					}
				}
				.gpGhostButtonStyle()
				.controlSize(.small)
				.padding(.leading, -Spacing.small)
				.help(showsAll ? "Show only the first lines of the body" : "Show the whole body")
			}
		}
	}
}

/// The phases of an HTTP request.
private enum HttpPhase: CaseIterable, Identifiable {
	case dns
	case tcp
	case tls
	case firstByte
	case download

	var id: Self { self }

	var title: String {
		switch self {
			case .dns: "DNS"
			case .tcp: "TCP"
			case .tls: "TLS"
			case .firstByte: "First byte"
			case .download: "Download"
		}
	}

	var color: Color {
		switch self {
			case .dns: .gpPhaseDNS
			case .tcp: .gpPhaseTCP
			case .tls: .gpPhaseTLS
			case .firstByte: .gpPhaseFirstByte
			case .download: .gpPhaseDownload
		}
	}

	func duration(in timings: HttpResult.Timings) -> Int? {
		switch self {
			case .dns: timings.dns
			case .tcp: timings.tcp
			case .tls: timings.tls
			case .firstByte: timings.firstByte
			case .download: timings.download
		}
	}
}

/// The phases of a request one after another, each a bar starting where the previous one ended, on a track that
/// stands for the total time.
private struct HttpWaterfall: View {
	let timings: HttpResult.Timings

	var body: some View {
		let phases = HttpPhase.allCases.compactMap { phase in phase.duration(in: timings).map { (phase, $0) } }
		let total = max(timings.total ?? phases.reduce(0) { $0 + $1.1 }, 1)

		Grid(alignment: .leading, horizontalSpacing: Spacing.medium, verticalSpacing: 6) {
			ForEach(Array(phases.enumerated()), id: \.element.0) { index, item in
				let (phase, duration) = item
				let start = phases.prefix(index).reduce(0) { $0 + $1.1 }

				GridRow {
					Text(phase.title)
						.foregroundStyle(.gpTextSecondary)

					RangeBar(start: Double(start) / Double(total), end: Double(start + duration) / Double(total), fill: phase.color)

					Text("\(duration) ms")
						.monospacedDigit()
						.foregroundStyle(.gpTextPrimary)
						.gridColumnAlignment(.trailing)
				}
			}
		}
		.font(.gpBody)
		.accessibilityElement(children: .combine)
	}
}

/// The phases of a request as one stacked bar on a full-width track that stands for `scale` milliseconds, for
/// result rows. A 1 pt gap in the card's colour parts neighbouring phases.
struct HttpPhaseBar: View {
	let timings: HttpResult.Timings
	let scale: Double

	var body: some View {
		let phases = HttpPhase.allCases.compactMap { phase in phase.duration(in: timings).map { (phase, Double($0)) } }
		let total = phases.reduce(0) { $0 + $1.1 }
		let scale = max(scale, 1)

		Capsule()
			.fill(.gpBarTrack)
			.overlay {
				ZStack {
					ForEach(Array(phases.enumerated()), id: \.element.0) { index, item in
						let start = phases.prefix(index).reduce(0) { $0 + $1.1 }

						BarSpan(start: start / scale, end: (start + item.1) / scale, minimumWidth: 0, isRound: false)
							.fill(item.0.color)

						if index > 0 {
							BarSpan(start: start / scale, end: start / scale, minimumWidth: 1, isRound: false)
								.fill(.gpCard)
						}
					}
				}
				// Rounds both ends of the stack.
				.clipShape(BarSpan(start: 0, end: total / scale))
				// The track alone takes the pointer for the tooltip, one view per table row.
				.allowsHitTesting(false)
			}
			.frame(height: RangeBar<Color>.height)
			.help(phases.map { "\($0.0.title) \(Int($0.1)) ms" }.joined(separator: " · "))
			.accessibilityHidden(true)
	}
}

/// What the colours of an `HttpPhaseBar` mean, on one line.
struct HttpPhaseLegend: View {
	var body: some View {
		HStack(spacing: Spacing.large) {
			ForEach(HttpPhase.allCases) { phase in
				HStack(spacing: Spacing.iconGap) {
					RoundedRectangle(cornerRadius: 2)
						.fill(phase.color)
						.frame(width: 8, height: 8)

					Text(phase.title)
				}
			}
		}
		.font(.gpSubLabel)
		.foregroundStyle(.gpTextTertiary)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("The bars show DNS, TCP, TLS, first byte and download time")
	}
}

/// Response headers: lowercase name and value, one row per value.
private struct HttpHeaderTable: View {
	let headers: [String: HttpHeaderValue]

	var body: some View {
		let rows = headers.sorted { $0.key < $1.key }.flatMap { name, value in value.values.map { (name, $0) } }

		Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: 6) {
			ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
				GridRow {
					Text(row.0)
						.foregroundStyle(.gpTextSecondary)
						.fixedSize()
					Text(row.1)
						.foregroundStyle(.gpTextPrimary)
						.lineLimit(4)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
		}
		.font(.gpBody)
		.textSelection(.enabled)
	}
}

/// The server's TLS certificate: whether it is trusted, who it was issued to and by, its validity, its key and its
/// serial number and fingerprint.
private struct TLSCertificateDetail: View {
	let certificate: TlsCertificate

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			DetailHeading("Certificate", summary: certificate.authorized ? "Trusted" : "Not trusted", isProblem: !certificate.authorized)

			if let error = certificate.error {
				Text(error)
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}

			Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.large, verticalSpacing: 6) {
				DetailRow("Issued to", certificate.subjectCommonName ?? "–")

				if !certificate.subjectAlternativeNames.isEmpty {
					DetailRow("Also for", certificate.subjectAlternativeNames.joined(separator: ", "), style: .wrapping)
				}

				DetailRow("Issued by", issuer)
				DetailRow("Valid from", certificate.createdAt.formatted(date: .abbreviated, time: .shortened))
				DetailRow("Valid until", certificate.expiresAt.formatted(date: .abbreviated, time: .shortened))

				if let keyType = certificate.keyType {
					DetailRow("Key", [keyType.rawValue, certificate.keyBits.map { "\($0) bits" }].compactMap(\.self).joined(separator: " · "))
				}

				DetailRow("Serial number", certificate.serialNumber, style: .compact)
				DetailRow("SHA-256", certificate.fingerprint256, style: .compact)
			}
		}
		.textSelection(.enabled)
	}

	/// The issuer's name, organization and country, such as `R11 · Let's Encrypt · United States`.
	private var issuer: String {
		let country = certificate.issuer["C"].map { LocationCatalog.countryName(code: $0) ?? $0 }

		return [certificate.issuerCommonName, certificate.issuerOrganization, country].compactMap(\.self).joined(separator: " · ")
	}
}
