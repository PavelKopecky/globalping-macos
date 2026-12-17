import Foundation

/// A measurement the user ran: one measurement per target, the second (when comparing) on the probes of the first.
/// It is plain data, independent of any view, so it can be kept in history and opened again.
public struct MeasurementRun: Sendable, Equatable, Identifiable {
	/// One target's measurement.
	public struct TargetMeasurement: Sendable, Equatable {
		/// The request as sent. A comparison target's request reuses the first measurement's probes.
		public let request: MeasurementRequest
		/// The measurement ID, once the API accepted the request.
		public var id: String?
		/// The measurement as last fetched; `nil` until the first poll returns.
		public var snapshot: MeasurementSnapshot?

		public init(request: MeasurementRequest, id: String? = nil, snapshot: MeasurementSnapshot? = nil) {
			self.request = request
			self.id = id
			self.snapshot = snapshot
		}

		public var target: String {
			request.target
		}

		public var measurement: MeasurementResponse? {
			snapshot?.measurement
		}
	}

	/// One probe with its result for each target, in target order. A result is `nil` while that target's
	/// measurement has not reported the probe yet.
	public struct ProbeRow: Sendable, Equatable, Identifiable {
		/// The probe's position in the first measurement, which the comparison measurement keeps.
		public let id: Int
		public let probe: MeasurementProbe
		public let results: [TestResult?]

		public var primary: TestResult? {
			results.first ?? nil
		}
	}

	public let id: UUID
	public let type: MeasurementType
	public let startedAt: Date
	public var targets: [TargetMeasurement] {
		didSet {
			breakdown = Self.breakdown(of: targets)
		}
	}
	/// How the results differ between groups of probes, once every target has finished; `nil` when the website
	/// would show no breakdown. Kept with the targets, as it takes milliseconds to build for hundreds of probes and the
	/// results views read it on every redraw.
	public private(set) var breakdown: MeasurementBreakdown?

	public init(id: UUID = UUID(), startedAt: Date, requests: [MeasurementRequest]) {
		precondition(!requests.isEmpty, "A run needs at least one request")

		self.id = id
		self.type = requests[0].type
		self.startedAt = startedAt
		self.targets = requests.map { TargetMeasurement(request: $0) }
	}

	public var isComparison: Bool {
		targets.count > 1
	}

	/// Whether the comparison target's measurement is still to be created, on the first target's probes.
	public var awaitsComparison: Bool {
		isComparison && targets[1].id == nil
	}

	/// The first target's measurement ID, which "run again" and comparison targets use to reuse its probes.
	public var probeSourceID: String? {
		targets.first?.id
	}

	/// Whether every target's measurement has finished.
	public var isFinished: Bool {
		targets.allSatisfy { $0.measurement?.status == .finished }
	}

	/// Each target's last response body as the API sent it, in target order and joined into one JSON array, with
	/// `null` in the place of a target that has none yet; `nil` while no target has one. `JSONValue.elements(ofArray:)`
	/// splits it again.
	public var resultsJSON: Data? {
		guard targets.contains(where: { $0.snapshot != nil }) else {
			return nil
		}

		return JSONValue.array(joining: targets.map { $0.snapshot?.rawJSON ?? Data("null".utf8) })
	}

	/// The number of probes the first measurement runs on, once known.
	public var probesCount: Int? {
		targets.first?.measurement?.probesCount
	}

	/// The requested locations of the first measurement.
	public var locations: [MeasurementLocation] {
		if let locations = targets.first?.measurement?.locations {
			return locations
		}

		if case .list(let locations) = targets.first?.request.locations {
			return locations
		}

		return []
	}

	/// Each probe of the first measurement with its results for all targets. The API returns a measurement that
	/// reuses probes "in the same order", so results line up by index.
	public var probeRows: [ProbeRow] {
		guard let primary = targets.first?.measurement else {
			return []
		}

		return primary.results.enumerated().map { index, probeResult in
			let results = targets.indices.map { targetIndex -> TestResult? in
				if targetIndex == 0 {
					return probeResult.result
				}

				guard let results = targets[targetIndex].measurement?.results, index < results.count else {
					return nil
				}

				return results[index].result
			}

			return ProbeRow(id: index, probe: probeResult.probe, results: results)
		}
	}

	/// `probeRows` in the order of the first target's results sorted by `key`, as the website sorts its table. Both are
	/// in probe order, so the sorted indices of one are those of the other.
	public func probeRows(sortedBy key: ResultSorting.Key, order: ResultSorting.Order) -> [ProbeRow] {
		let rows = probeRows

		return ResultSorting.sortedIndices(of: results(forTarget: 0), type: type, by: key, order: order).map { rows[$0] }
	}

	private static func breakdown(of targets: [TargetMeasurement]) -> MeasurementBreakdown? {
		let measurements = targets.compactMap(\.measurement)

		return measurements.count == targets.count ? MeasurementBreakdown(measurements: measurements) : nil
	}

	/// The results of one target, in probe order.
	public func results(forTarget index: Int) -> [ProbeResult] {
		targets.indices.contains(index) ? targets[index].measurement?.results ?? [] : []
	}

	/// Requests that run the same type, options and targets again: on this run's probes, or from the same locations
	/// on probes selected anew. `nil` without a measurement to take the probes from, or when the run itself reused
	/// probes and its measurement, which names their locations, is not at hand.
	public func rerunRequests(onSameProbes: Bool) -> [MeasurementRequest]? {
		if onSameProbes {
			return probeSourceID.map { id in targets.map { $0.request.onProbes(of: id) } }
		}

		guard var first = targets.first?.request else {
			return nil
		}

		if case .previousMeasurement = first.locations {
			guard let measurement = targets.first?.measurement else {
				return nil
			}

			first.locations = measurement.locations.map { .list($0) }
			first.limit = measurement.limit
		}

		// The other targets run on the probes the first one gets (`GlobalpingService.createRun`).
		return [first] + targets.dropFirst().map(\.request)
	}
}
