import Foundation

extension MeasurementDraft {
	/// The draft that measures `run` again as it was sent: its type, targets and options, where its probes were and
	/// how many. A run on the probes of an earlier measurement takes the locations the API reported for it; options
	/// the run left unset keep the composer's defaults.
	///
	/// An HTTP comparison writes each target as its own URL, as the targets' protocols, ports, paths and queries can
	/// differ.
	public init(repeating run: MeasurementRun) {
		let first = run.targets[0].request
		let defaults = MeasurementDraft()

		self.init(type: run.type)

		target = run.targets.map(\.target).joined(separator: ", ")
		location = Self.locationText(run.locations)
		limit = first.limit ?? run.probesCount ?? Self.defaultLimit

		switch first.options {
			case .ping(let options):
				ping = options
				ping.port = options.port ?? defaults.ping.port
				ping.ipVersion = nil
				ipVersion = options.ipVersion
			case .traceroute(let options):
				traceroute = options
				traceroute.port = options.port ?? defaults.traceroute.port
				traceroute.ipVersion = nil
				ipVersion = options.ipVersion
			case .dns(let options):
				dns = options
				dns.ipVersion = nil
				ipVersion = options.ipVersion
			case .mtr(let options):
				mtr = options
				mtr.port = options.port ?? defaults.mtr.port
				mtr.ipVersion = nil
				ipVersion = options.ipVersion
			case .http(let options):
				http = options
				http.ipVersion = nil
				ipVersion = options.ipVersion
				// The draft keeps headers as text, one per line.
				httpHeaders = (options.request?.headers ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
				http.request?.headers = nil

				if run.targets.count > 1 {
					setHTTPComparisonTargets(run.targets.map(\.request))
				}
		}
	}

	/// Writes each target as the URL it was requested at, so the draft's own protocol, port, path and query, which
	/// the URLs override, don't carry one target's over to the other. A target sent over HTTP/2, which has no URL
	/// scheme, stays a hostname and keeps those fields: the draft only sends hostnames over HTTP/2, all with the
	/// same fields.
	private mutating func setHTTPComparisonTargets(_ requests: [MeasurementRequest]) {
		let targets: [(name: String, options: HttpOptions, url: HTTPURL?)] = requests.compactMap { request in
			guard case .http(let options) = request.options else {
				return nil
			}

			return (request.target, options, HTTPURL(target: request.target, options: options))
		}

		let hostnameOptions = targets.first { $0.url == nil }?.options

		target = targets.map { $0.url?.text ?? $0.name }.joined(separator: ", ")
		http.protocol = hostnameOptions?.protocol ?? MeasurementDraft().http.protocol
		http.port = hostnameOptions?.port
		http.request?.path = hostnameOptions?.request?.path
		http.request?.query = hostnameOptions?.request?.query
	}

	/// The location field's text for `locations`: their magic values, or labels for locations given by field, and
	/// empty for the world.
	private static func locationText(_ locations: [MeasurementLocation]) -> String {
		locations
			.filter { !LocationMatching.isWorld($0) }
			.map { location in location.magic.map { $0.trimmingCharacters(in: .whitespaces) } ?? LocationMatching.label(for: location) }
			.joined(separator: ", ")
	}
}
