import Foundation

extension MeasurementDraft {
	/// The draft that measures `run` again as it was sent: its type, targets and options, where its probes were and
	/// how many. A run on the probes of an earlier measurement takes the locations the API reported for it; options
	/// the run left unset keep the composer's defaults.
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
		}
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
