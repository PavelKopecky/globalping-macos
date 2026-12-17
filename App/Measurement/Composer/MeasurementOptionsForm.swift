import GlobalpingKit
import SwiftUI

/// The options of the draft's measurement type: the common ones in a row with the Advanced button at its trailing
/// edge, and the rest revealed under it. Switching the type replaces the options in place at once, Advanced staying
/// open; only the form's height animates, with everything below it, when the type picker sets the type with
/// `Motion.reveal`.
struct MeasurementOptionsForm: View {
	@Binding var draft: MeasurementDraft
	let messages: [MeasurementDraft.Field: String]
	@Binding var showsAdvanced: Bool

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		VStack(alignment: .leading, spacing: FormFieldMetrics.rowSpacing) {
			HStack(alignment: .top, spacing: Spacing.medium) {
				HStack(alignment: .top, spacing: Spacing.medium) {
					commonOptions
				}
				.replacedAtOnce(onChangeOf: draft.type)

				Spacer(minLength: Spacing.medium)

				advancedToggle
			}

			if showsAdvanced {
				VStack(alignment: .leading, spacing: FormFieldMetrics.rowSpacing) {
					advancedOptions
				}
				.replacedAtOnce(onChangeOf: draft.type)
				.frame(maxWidth: .infinity, alignment: .leading)
				// Only Advanced itself opening and closing reveals; a type switch keeps this container in place.
				.gpRevealTransition()
			}
		}
		.gpRevealBounds()
		// An error on a field under Advanced would otherwise stay hidden.
		.onChange(of: Set(messages.keys), initial: true) { _, fields in
			if !fields.isDisjoint(with: advancedFields) {
				withAnimation(Motion.reduced(Motion.reveal, reduceMotion)) {
					showsAdvanced = true
				}
			}
		}
	}

	/// The fields under Advanced for the draft's type.
	private var advancedFields: Set<MeasurementDraft.Field> {
		switch draft.type {
			case .ping, .traceroute, .mtr: [.ipVersion]
			case .dns: [.protocol, .port, .ipVersion]
			case .http: [.host, .query, .port, .resolver, .headers, .ipVersion]
		}
	}

	// MARK: - Common

	@ViewBuilder
	private var commonOptions: some View {
		switch draft.type {
			case .ping:
				packets($draft.ping.packets)
				protocolPicker($draft.ping.protocol, default: .icmp, help: "ICMP echo, or TCP connections to a port where ICMP is blocked")

				if draft.usesPort {
					port($draft.ping.port, default: 80)
				}
			case .traceroute:
				protocolPicker($draft.traceroute.protocol, default: .icmp, help: "The packets the trace sends; TCP goes to a port")

				if draft.usesPort {
					port($draft.traceroute.port, default: 80)
				}
			case .dns:
				FormField(title: MeasurementDraft.Field.queryType.title, message: messages[.queryType]) {
					MenuField(MeasurementDraft.Field.queryType.title, selection: $draft.dnsQueryType, isInvalid: messages[.queryType] != nil)
				}
				.help("The record type to look up")

				textField(.resolver, text: $draft.dns.resolver.orEmpty, prompt: "Probe default", width: 160)
					.help("A resolver to ask instead of each probe’s own, by IP address or hostname")

				traceToggle
			case .mtr:
				packets($draft.mtr.packets)
				protocolPicker($draft.mtr.protocol, default: .icmp, help: "The packets MTR sends; TCP and UDP go to a port")

				if draft.usesPort {
					port($draft.mtr.port, default: 80)
				}
			case .http:
				FormField(title: MeasurementDraft.Field.method.title, message: messages[.method]) {
					MenuField(MeasurementDraft.Field.method.title, selection: $draft.httpRequest.method[default: .get], isInvalid: messages[.method] != nil)
				}
				.help("GET downloads the body; HEAD asks for the headers only; OPTIONS asks what the server allows")

				protocolPicker($draft.http.protocol, default: .https, help: "HTTP, HTTPS, or HTTP/2 over TLS")
				textField(.path, text: $draft.httpRequest.path.orEmpty, prompt: "/", width: 200)
					.help("The path to request, such as /index.html")
		}
	}

	private var advancedToggle: some View {
		FormField {
			Button {
				withAnimation(Motion.reduced(Motion.reveal, reduceMotion)) {
					showsAdvanced.toggle()
				}
			} label: {
				Label {
					Text("Advanced")
				} icon: {
					Image(systemName: "chevron.right")
						.font(.system(size: 10, weight: .semibold))
						.rotationEffect(.degrees(showsAdvanced ? 90 : 0))
				}
			}
			.gpGhostButtonStyle()
			.controlSize(.regular)
			.frame(height: ControlMetrics.height(for: .large))
			.help(showsAdvanced ? "Hide the advanced options" : "Show the advanced options: \(advancedSummary)")
			.accessibilityValue(showsAdvanced ? "Expanded" : "Collapsed")
		}
	}

	/// A checkbox under a caption, like the fields beside it.
	private var traceToggle: some View {
		FormField(title: MeasurementDraft.Field.trace.title, message: messages[.trace]) {
			Toggle("Delegation path", isOn: $draft.dns.trace[default: false])
				.toggleStyle(.gpCheckbox)
				.help("Follow the delegation from the root servers down to the target")
		}
	}

	// MARK: - Advanced

	private var advancedSummary: String {
		switch draft.type {
			case .ping, .traceroute, .mtr: "IP version"
			case .dns: "protocol, port and IP version"
			case .http: "host header, query, port, resolver, headers and IP version"
		}
	}

	@ViewBuilder
	private var advancedOptions: some View {
		switch draft.type {
			case .ping, .traceroute, .mtr:
				ipVersion(reason: "The IP version applies to hostname targets only")
			case .dns:
				HStack(alignment: .top, spacing: Spacing.medium) {
					protocolPicker($draft.dns.protocol, default: .udp, help: "Query over UDP or TCP")
					port($draft.dns.port, default: 53)
					ipVersion(reason: "The IP version applies to a resolver given by hostname")
				}
			case .http:
				HStack(alignment: .top, spacing: Spacing.medium) {
					textField(.host, text: $draft.httpRequest.host.orEmpty, prompt: "Target", width: 200)
						.help("The Host header to send, when it differs from the target")
					textField(.query, text: $draft.httpRequest.query.orEmpty, prompt: "a=1&b=2", width: 180)
						.help("The query string, without the leading “?”")
					port($draft.http.port, default: draft.http.protocol == .http ? 80 : 443)
					textField(.resolver, text: $draft.http.resolver.orEmpty, prompt: "Probe default", width: 160)
						.help("A DNS resolver to look the target up with, by IP address")
				}

				HStack(alignment: .top, spacing: Spacing.medium) {
					headers
					ipVersion(reason: "The IP version applies to hostname targets only")
				}
		}
	}

	private var headers: some View {
		FormField(title: MeasurementDraft.Field.headers.title, message: messages[.headers]) {
			TextEditor(text: $draft.httpHeaders)
				.scrollContentBackground(.hidden)
				.frame(height: 56)
				.padding(.vertical, Spacing.small)
				.gpFieldWell(isInvalid: messages[.headers] != nil)
				// After the well, whose font is the fields'.
				.font(.gpRawOutput)
				.overlay(alignment: .topLeading) {
					if draft.httpHeaders.isEmpty {
						Text("Accept: text/html")
							.font(.gpRawOutput)
							.foregroundStyle(.gpTextTertiary)
							.padding(.horizontal, Spacing.medium + 5)
							.padding(.vertical, Spacing.small)
							.allowsHitTesting(false)
					}
				}
		}
		.frame(maxWidth: 420)
		.help("Extra request headers, one “Name: value” per line")
	}

	// MARK: - Controls

	private func packets(_ value: Binding<Int?>) -> some View {
		FormField(title: MeasurementDraft.Field.packets.title, message: messages[.packets]) {
			NumberField(title: MeasurementDraft.Field.packets.title, value: value[default: 3], range: 1...16, message: messages[.packets])
		}
		.help("How many packets each probe sends, 1 to 16")
	}

	private func protocolPicker<Option: RawRepresentable & CaseIterable & Hashable & Sendable>(_ value: Binding<Option?>, default fallback: Option, help: String) -> some View
	where Option.RawValue == String, Option.AllCases: RandomAccessCollection {
		FormField(title: MeasurementDraft.Field.protocol.title, message: messages[.protocol]) {
			MenuField(MeasurementDraft.Field.protocol.title, selection: value[default: fallback], isInvalid: messages[.protocol] != nil) { option in
				option.rawValue == "HTTP2" ? "HTTP/2" : option.rawValue
			}
		}
		.help(help)
	}

	private func port(_ value: Binding<Int?>, default fallback: Int) -> some View {
		FormField(title: MeasurementDraft.Field.port.title, message: messages[.port]) {
			TextField(MeasurementDraft.Field.port.title, value: value, format: .number.grouping(.never), prompt: Text(String(fallback)).foregroundStyle(.gpTextTertiary))
				.labelsHidden()
				.frame(width: 64)
				.gpFieldWell(isInvalid: messages[.port] != nil)
		}
		.help("The port to connect to; empty uses \(fallback)")
	}

	/// - Parameter reason: Why the IP version does not apply, shown while it does not.
	private func ipVersion(reason: String) -> some View {
		FormField(title: MeasurementDraft.Field.ipVersion.title, message: messages[.ipVersion]) {
			SegmentedControl(
				title: MeasurementDraft.Field.ipVersion.title,
				selection: Binding(get: { draft.ipVersion ?? .v4 }, set: { draft.ipVersion = $0 == .v4 ? nil : $0 }),
				options: [.init(value: IPVersion.v4, title: "IPv4"), .init(value: .v6, title: "IPv6")]
			)
			.disabled(!draft.usesIPVersion)
			.help(draft.usesIPVersion ? "Resolve the target to an IPv4 or an IPv6 address, on probes that support it" : reason)
		}
	}

	private func textField(_ field: MeasurementDraft.Field, text: Binding<String>, prompt: String, width: CGFloat) -> some View {
		FormField(title: field.title, message: messages[field]) {
			TextField(field.title, text: text, prompt: Text(prompt).foregroundStyle(.gpTextTertiary))
				.labelsHidden()
				.frame(width: width)
				.gpFieldWell(isInvalid: messages[field] != nil)
		}
	}
}

private extension View {
	/// Swaps in another type's options in one step when `type` changes, so the old ones never fade, slide or reveal
	/// under the new ones; the form's bounds around them still animate. Apply it to the container the options sit in,
	/// never to a `Group`: a group hands its modifiers to each option, which leaves the swap itself animated. Only the
	/// type switch goes without animation, so the fields' own hover, focus and message animations stay.
	func replacedAtOnce(onChangeOf type: MeasurementType) -> some View {
		transaction(value: type) { $0.animation = nil }
	}
}

extension Optional where Wrapped: Hashable & Sendable {
	/// The value, with `nil` read as `fallback`; a binding to an optional subscripts with it to become non-optional.
	subscript(default fallback: Wrapped) -> Wrapped {
		get { self ?? fallback }
		set { self = newValue }
	}
}

extension Binding where Value == String? {
	/// A non-optional binding that reads `nil` as an empty string and stores an empty string as `nil`.
	var orEmpty: Binding<String> {
		Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 })
	}
}

extension MeasurementDraft {
	/// The HTTP request options, created on first write.
	var httpRequest: HttpOptions.Request {
		get { http.request ?? HttpOptions.Request() }
		set { http.request = newValue }
	}

	var dnsQueryType: DnsQueryType {
		get { dns.query?.type ?? .a }
		set { dns.query = DnsOptions.Query(type: newValue) }
	}
}
