import Foundation

/// What the globalping.io website offers to share a run's results, ported from its results-share component
/// (`src/views/components/results-share.html`) as it behaves for a shared link: the link, the equivalent
/// `globalping` CLI command and the results as Markdown.
///
/// It reads the measurements as the API returned them, one per target, the way the website does, so its output
/// follows the API's key order. Results are listed in the website's default order, by location.
///
/// It differs from the website where the website's output is broken: a DNS or HTTP error status is left out
/// rather than written as `undefined: `undefinedundefined``, a DNS status code name is titled `Status` rather than
/// left with an empty title, and a measurement without locations is titled `from World` rather than not exported.
/// The link has a slash before its query and keeps the comma between two IDs, so it reads
/// `https://globalping.io/?measurement=<id1>,<id2>`. In a comparison, the Markdown has a section for each target
/// rather than one for each target name, titled for HTTP with the target's URL when both are on the same host, and the
/// CLI command builds each HTTP target's URL from that target's protocol, port, path and query rather than the second
/// target's.
public struct MeasurementShare: Sendable {
	/// One target's measurement.
	private struct Target: Sendable {
		let json: JSONValue
		let measurement: MeasurementResponse
	}

	private let targets: [Target]

	/// - Parameter measurements: The response body of each target's measurement, in target order; a comparison
	///   target's measurement runs on the first one's probes.
	public init(measurements: [Data]) throws {
		targets = try measurements.map { data in
			Target(json: try JSONValue(parsing: data), measurement: try JSONDecoder.globalping().decode(MeasurementResponse.self, from: data))
		}
	}

	/// The link that shows the measurements on globalping.io: `https://globalping.io/?measurement=<id>`, with the IDs
	/// of compared targets separated by a comma. `nil` without IDs.
	public static func link(measurementIDs ids: [String]) -> URL? {
		guard !ids.isEmpty else {
			return nil
		}

		var components = URLComponents()
		components.scheme = "https"
		components.host = "globalping.io"
		components.path = "/"
		// Measurement IDs are URL-safe: letters and digits.
		components.percentEncodedQuery = "measurement=\(ids.joined(separator: ","))"

		return components.url
	}

	public var link: URL? {
		Self.link(measurementIDs: targets.map(\.measurement.id))
	}

	// MARK: - Request parameters

	/// The measurement options as the website keeps them for a shared link: `trace` first, then the API's options
	/// in its order, with the IP version moved to the end. With two targets, the second measurement's options are the
	/// ones kept.
	private var options: [JSONValue.Member] {
		guard let last = targets.last else {
			return []
		}

		var members = [JSONValue.Member(key: "trace", value: .bool(false))]

		for member in last.json["measurementOptions"]?.members ?? [] {
			if let index = members.firstIndex(where: { $0.key == member.key }) {
				members[index] = member
			} else {
				members.append(member)
			}
		}

		if let index = members.firstIndex(where: { $0.key == "ipVersion" }) {
			members.append(members.remove(at: index))
		}

		return members
	}

	private func option(_ key: String) -> JSONValue? {
		options.first { $0.key == key }?.value
	}

	/// The first measurement's locations, which a comparison's measurements share.
	private var locations: [JSONValue]? {
		targets.first?.json["locations"]?.arrayValue
	}

	private var type: MeasurementType? {
		targets.first?.measurement.type
	}

	// MARK: - CLI command

	/// The `globalping` CLI command that runs the same measurement, such as
	/// `globalping ping cdn.jsdelivr.net from Europe --packets 4 --limit 3`; `nil` without measurements.
	public var cliCommand: String? {
		guard let type, let last = targets.last, targets.count <= 2 else {
			return nil
		}

		let isHttp = type == .http
		let names = targets.map(\.measurement.target)
		let cliTargets = isHttp ? targets.map { Self.quotedShellArgument(Self.httpTargetURL($0)) } : names
		var command = "globalping \(type.rawValue) \(cliTargets.joined(separator: ", "))"

		if let locations, !locations.isEmpty {
			let text = locations.map { ($0["magic"]?.stringValue ?? Self.locationText($0)).trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
			command += " from \(Self.quotedShellArgument(text, always: false))"
		}

		for member in options {
			let value = member.value

			switch member.key {
				case "packets":
					command += " --packets \(value.javaScriptString)"
				case "port" where !isHttp:
					command += " --port \(value.javaScriptString)"
				case "protocol" where !isHttp:
					command += " --protocol \(value.javaScriptString)"
				case "query":
					if let queryType = value["type"] {
						command += " --type \(queryType.javaScriptString)"
					}
				case "ipVersion":
					// The CLI rejects --ipv4 and --ipv6 with IP targets or resolvers.
					let resolver = option("resolver")?.stringValue ?? ""

					if !names.contains(where: IPAddressPattern.matchesAddress) && !IPAddressPattern.matchesAddress(resolver) {
						command += " --ipv\(value.javaScriptString)"
					}
				case "trace":
					if type == .dns && value.boolValue == true {
						command += " --trace"
					}
				case "resolver":
					command += " --resolver \(value.javaScriptString)"
				case "request":
					for header in value["headers"]?.members ?? [] {
						command += " --header \(Self.quotedShellArgument("\(header.key): \(header.value.javaScriptString)"))"
					}

					if let host = value["host"], host.isTruthy {
						command += " --host \(Self.quotedShellArgument(host.javaScriptString, always: false))"
					}

					if let method = value["method"], method.isTruthy {
						command += " --method \(method.javaScriptString)"
					}
				default:
					break
			}
		}

		// The website defaults the limit to 1 when the API's response has none.
		command += " --limit \(last.json["limit"]?.javaScriptString ?? "1")"

		return command
	}

	/// The URL an HTTP target is requested at, from the protocol, port, path and query of its options.
	private static func httpTargetURL(_ target: Target) -> String {
		let options = target.json["measurementOptions"]
		let request = options?["request"]
		let scheme = (options?["protocol"]?.stringValue ?? "HTTPS").lowercased()
		let name = target.measurement.target
		let host = IPAddressPattern.matchesIPv6(name) ? "[\(name)]" : name
		let port = options?["port"].flatMap { $0.isTruthy ? ":\($0.javaScriptString)" : nil } ?? ""

		var query = request?["query"]?.stringValue ?? ""

		if !query.isEmpty, !query.hasPrefix("?") {
			query = "?\(query)"
		}

		var path = request?["path"]?.stringValue ?? ""

		if !path.hasPrefix("/") {
			path = "/\(path)"
		}

		// Encodes % without double-encoding existing escapes.
		path = path.replacing(/%(?![a-fA-F\d]{2})/, with: "%25")

		// Literal commas must not become comparison target separators in the CLI.
		return "\(scheme)://\(host)\(port)\(path)\(query)".replacing(",", with: "%2C")
	}

	/// Quotes a value for Bash and Zsh. Unless `always`, a value of safe characters stays as it is.
	static func quotedShellArgument(_ value: String, always: Bool = true) -> String {
		if !always, value.wholeMatch(of: /[a-zA-Z0-9_.,:\/@%+=-]+/) != nil {
			return value
		}

		let escaped = value.replacing(/["\\$`]/) { "\\" + $0.output }

		// Escapes ! outside double quotes: "a"\!"b" becomes a!b in Bash and Zsh.
		return "\"\(escaped.replacing("!", with: "\"\\!\""))\""
	}

	/// A location's values joined by `+`, as the website titles its Markdown.
	private static func locationText(_ location: JSONValue) -> String {
		location.members
			.map { $0.value == .null ? "" : $0.value.javaScriptString }
			.joined(separator: "+")
			.trimmingCharacters(in: .whitespaces)
	}

	// MARK: - Markdown

	/// The results as Markdown: a title with the type and locations, then for each target every probe's location
	/// and figures with its raw output, and the link. `nil` until every measurement has finished.
	public var markdown: String? {
		guard let type, !targets.isEmpty, targets.allSatisfy({ $0.measurement.status == .finished && !$0.measurement.results.isEmpty }) else {
			return nil
		}

		let locationText = (locations ?? [.object([JSONValue.Member(key: "magic", value: .string("World"))])])
			.map(Self.locationText)
			.joined(separator: ", ")
		let detail = option("request")?["method"].flatMap { $0.isTruthy ? $0 : nil } ?? option("query")?["type"].flatMap { $0.isTruthy ? $0 : nil }
		let title = "## Globalping: `\(type.rawValue.uppercased())\(detail.map { " (\($0.javaScriptString))" } ?? "")` from \(locationText)\n"

		let order = ResultSorting.sortedIndices(of: targets[0].measurement.results, type: type, by: .location, order: .ascending)
		let isDnsTrace = option("trace")?.boolValue == true
		let names = targets.map(\.measurement.target)

		let sections = targets.compactMap { target -> String? in
			let name = target.measurement.target
			// HTTP targets on the same host differ in their URLs.
			let title = type == .http && names.filter({ $0 == name }).count > 1 ? Self.httpTargetURL(target) : name
			let results = target.json["results"]?.arrayValue ?? []
			let probes = order.compactMap { index -> String? in
				guard index < results.count else {
					return nil
				}

				return ProbeMarkdown(probeResult: results[index], type: type, isDnsTrace: isDnsTrace).text
			}

			return probes.isEmpty ? nil : "### Target: \(title)\n\n" + probes.joined(separator: "\n\n")
		}

		let footer = link.map { "\n\nYou can also view the results at \($0.absoluteString)\n" } ?? ""

		return title + sections.joined(separator: "\n\n---\n\n") + footer
	}
}

/// One probe's part of the Markdown: its location, a line of figures and its raw output.
private struct ProbeMarkdown {
	private struct Figure {
		let title: String
		let value: String
	}

	let probeResult: JSONValue
	let type: MeasurementType
	let isDnsTrace: Bool

	private var result: JSONValue {
		probeResult["result"] ?? .null
	}

	/// `nil` when the probe has neither figures nor output, such as while it is still running.
	var text: String? {
		guard result["status"]?.stringValue != "in-progress" else {
			return nil
		}

		let probe = probeResult["probe"] ?? .null
		let header = "#### \(field(probe, "city")), \(field(probe, "country")), \(field(probe, "continent")) - \(field(probe, "network")) (AS\(field(probe, "asn")))\n"

		var subheader = figures.map { "\($0.title): `\($0.value)`" }.joined(separator: "&nbsp;&nbsp;&nbsp;")

		if !subheader.isEmpty {
			subheader += "\n"
		}

		let content = rawOutput.trimmingCharacters(in: .javaScriptWhitespace)

		guard !subheader.isEmpty || !content.isEmpty else {
			return nil
		}

		// A fence longer than any run of backticks in the output.
		let longestRun = content.matches(of: /`+/).map(\.output.count).max() ?? 0
		let fence = String(repeating: "`", count: max(3, longestRun + 1))

		return "\(header)\(subheader)\(fence)\n\(content)\n\(fence)"
	}

	private func field(_ object: JSONValue, _ key: String) -> String {
		object[key].map { $0 == .null ? "null" : $0.javaScriptString } ?? "undefined"
	}

	private var status: String? {
		result["status"]?.stringValue
	}

	private var figures: [Figure] {
		var figures: [Figure] = []

		if status == "failed" {
			figures.append(Figure(title: "Status", value: Self.failureText(result["failureSource"]?.stringValue)))
		} else if status == "offline" {
			figures.append(Figure(title: "Status", value: "Probe offline"))
		} else if let timing {
			figures.append(Figure(title: "Time", value: timing))
		}

		if status != "failed" && status != "offline" {
			figures += extraFigures
		}

		if type == .http, let address = result["resolvedAddress"], address.isTruthy {
			figures.append(Figure(title: "Resolved address", value: address.javaScriptString))
		}

		return figures
	}

	/// `_.getGpFailureStatusText`.
	private static func failureText(_ source: String?) -> String {
		switch source {
			case "target": "Target error"
			case "resolver": "Resolver error"
			case "internal": "Internal error"
			default: "Error"
		}
	}

	private var hops: [JSONValue]? {
		result["hops"]?.arrayValue
	}

	/// The headline latency the website averages for the type, or `nil` when the probe has none.
	private var averageTiming: Double? {
		switch type {
			case .ping:
				return result["stats"]?["avg"]?.numberValue
			case .traceroute:
				let rtts = (hops?.last?["timings"]?.arrayValue ?? []).compactMap { $0["rtt"]?.numberValue }
				return rtts.isEmpty ? nil : rtts.reduce(0, +) / Double(rtts.count)
			case .dns:
				return isDnsTrace ? hops?.last?["timings"]?["total"]?.numberValue : result["timings"]?["total"]?.numberValue
			case .mtr:
				return hops?.last?["stats"]?["avg"]?.numberValue
			case .http:
				return result["statusCode"]?.numberValue != nil ? result["timings"]?["total"]?.numberValue : nil
		}
	}

	/// `_.getGpTargetTiming`: the rounded average, or for a ping whose packets all went unanswered `time out`.
	private var timing: String? {
		if let averageTiming {
			return "\(JSONValue.javaScriptString(averageTiming.rounded(.toNearestOrAwayFromZero))) ms"
		}

		// Only ping output has packet lines, which the website requires before it reports a time-out.
		if type == .ping, PingRawOutput(parsing: result["rawOutput"]?.stringValue ?? "").totalCount > 0 {
			return "time out"
		}

		return nil
	}

	/// The type's other figures (`extraValues` of `_.calcGpTestResTiming`).
	private var extraFigures: [Figure] {
		switch type {
			case .ping:
				guard let loss = result["stats"]?["loss"]?.numberValue else {
					return []
				}

				return [Figure(title: "Loss", value: "\(JSONValue.javaScriptString((loss * 10).rounded(.toNearestOrAwayFromZero) / 10))%")]
			case .traceroute, .mtr:
				return [Figure(title: "Hops", value: String(hops?.count ?? 0))]
			case .dns:
				let response = isDnsTrace ? (hops?.last ?? result) : result
				let answers = response["answers"]?.arrayValue?.count ?? 0
				var figures = [Figure(title: "Answers", value: String(answers))]

				if let status = [response["statusCodeName"], response["statusCode"]].compactMap({ $0 }).first(where: { $0 != .null }) {
					figures.append(Figure(title: "Status", value: status.javaScriptString))
				}

				return figures
			case .http:
				guard let statusCode = result["statusCode"]?.numberValue else {
					return []
				}

				let timings = result["timings"]
				let phases = [("dns", "DNS"), ("tcp", "TCP"), ("tls", "TLS"), ("firstByte", "TTFB"), ("download", "Download")]

				return [Figure(title: "HTTP", value: JSONValue.javaScriptString(statusCode))] + phases.compactMap { key, title in
					timings?[key]?.numberValue.map { Figure(title: title, value: "\(JSONValue.javaScriptString($0)) ms") }
				}
		}
	}

	/// The raw output, with an HTTP response's body after its headers.
	private var rawOutput: String {
		let output = result["rawOutput"]?.stringValue ?? ""

		guard type == .http, let separator = output.firstMatch(of: /(?:\r?\n){2}/.matchingSemantics(.unicodeScalar)) else {
			return output
		}

		let body = String(output[separator.range.upperBound...])
		let headers = String(output[..<separator.range.lowerBound])

		return body.isEmpty ? headers : "\(headers)\n\n\(body)"
	}
}

private extension CharacterSet {
	/// What JavaScript's `trim()` removes: whitespace and line terminators.
	static let javaScriptWhitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))
}

/// IP address patterns of the website's `ip-regex` (MIT, from the npm package of that name).
enum IPAddressPattern {
	private static let v4 = #"(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)(?:\.(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]\d|\d)){3}"#
	private static let v6Segment = #"[a-fA-F\d]{1,4}"#
	private static let v6: String = {
		let s = v6Segment
		let alternatives = [
			"(?:\(s):){7}(?:\(s)|:)",
			"(?:\(s):){6}(?:\(v4)|:\(s)|:)",
			"(?:\(s):){5}(?::\(v4)|(?::\(s)){1,2}|:)",
			"(?:\(s):){4}(?:(?::\(s)){0,1}:\(v4)|(?::\(s)){1,3}|:)",
			"(?:\(s):){3}(?:(?::\(s)){0,2}:\(v4)|(?::\(s)){1,4}|:)",
			"(?:\(s):){2}(?:(?::\(s)){0,3}:\(v4)|(?::\(s)){1,5}|:)",
			"(?:\(s):){1}(?:(?::\(s)){0,4}:\(v4)|(?::\(s)){1,6}|:)",
			"(?::(?:(?::\(s)){0,5}:\(v4)|(?::\(s)){1,7}|:))",
		]

		return "(?:\(alternatives.joined(separator: "|")))(?:%[0-9a-zA-Z]{1,})?"
	}()

	nonisolated(unsafe) private static let address = try! Regex("^(?:\(v4)|\(v6)|\\[\(v6)\\])$")
	nonisolated(unsafe) private static let ipv6 = try! Regex("^\(v6)$")

	/// `ipRegex({ exact: true, allowBrackets: true })`: an IPv4 or IPv6 address, the latter optionally in brackets.
	static func matchesAddress(_ value: String) -> Bool {
		value.firstMatch(of: address) != nil
	}

	/// `ipRegex.v6({ exact: true })`.
	static func matchesIPv6(_ value: String) -> Bool {
		value.firstMatch(of: ipv6) != nil
	}
}
