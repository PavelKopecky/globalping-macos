import Foundation

/// When a schedule's runs should alert. Every rule is off by default.
public struct ScheduleAlertRules: Sendable, Hashable, Codable {
	/// Which latencies the latency rule looks at.
	public enum LatencyScope: String, Sendable, Hashable, Codable, CaseIterable {
		/// The median of the probes' headline latencies.
		case median
		/// Every probe's headline latency.
		case anyProbe
	}

	/// Alerts when the mean packet loss is above this percentage. Ping and MTR.
	public var lossAbove: Double?
	/// Alerts when the headline latency is above this many milliseconds.
	public var latencyAbove: Double?
	public var latencyScope: LatencyScope
	/// Alerts when a probe got an HTTP status outside 200–299. HTTP.
	public var httpStatusNotOK: Bool
	/// Alerts when the DNS answers differ from the previous run's. DNS.
	public var dnsAnswersChanged: Bool
	/// Alerts when the run could not be created or finished, or a probe failed or was offline.
	public var runFailed: Bool

	public init(
		lossAbove: Double? = nil,
		latencyAbove: Double? = nil,
		latencyScope: LatencyScope = .median,
		httpStatusNotOK: Bool = false,
		dnsAnswersChanged: Bool = false,
		runFailed: Bool = false
	) {
		self.lossAbove = lossAbove
		self.latencyAbove = latencyAbove
		self.latencyScope = latencyScope
		self.httpStatusNotOK = httpStatusNotOK
		self.dnsAnswersChanged = dnsAnswersChanged
		self.runFailed = runFailed
	}

	/// The rules that apply to `type`; the others are kept but never alert.
	public func conditions(applyingTo type: MeasurementType) -> Set<ScheduleAlertCondition> {
		var conditions: Set<ScheduleAlertCondition> = []

		if lossAbove != nil, type.measuresPacketLoss {
			conditions.insert(.loss)
		}

		if latencyAbove != nil {
			conditions.insert(.latency)
		}

		if httpStatusNotOK, type == .http {
			conditions.insert(.httpStatus)
		}

		if dnsAnswersChanged, type == .dns {
			conditions.insert(.dnsAnswers)
		}

		if runFailed {
			conditions.insert(.runFailed)
		}

		return conditions
	}

	/// The conditions a finished run meets. A comparison meets a condition when either target does.
	///
	/// The loss, latency and HTTP status rules are decided only on evidence: one is met when any target's samples
	/// breach it, and not met only when every target has samples and none does. Otherwise, such as when every probe of
	/// a target failed or the comparison target could not be created, the rule keeps its verdict from
	/// `previousConditions`, so a run without samples never reads as back to normal. The DNS answers rule is likewise
	/// decided only on a run that observed everything (`dnsAnswers(of:targetCount:)`) and otherwise keeps its verdict.
	///
	/// - Parameters:
	///   - targetCount: How many targets the schedule measures; the run may lack one it could not create.
	///   - previousConditions: The conditions the schedule is alerting on.
	///   - previousDnsAnswers: The DNS answers to compare with: those of the last run on the same probes that observed
	///     everything (`dnsAnswers(of:targetCount:)`). `nil` when the run is on new probes or there is none, which
	///     starts a new baseline and never alerts.
	public func conditions(
		for run: MeasurementRun,
		targetCount: Int,
		previousConditions: Set<ScheduleAlertCondition>,
		previousDnsAnswers: [String]?
	) -> Set<ScheduleAlertCondition> {
		let applying = conditions(applyingTo: run.type)
		let targets = run.targets.indices.map { run.results(forTarget: $0) }
		var met: Set<ScheduleAlertCondition> = []

		// Whether `condition` is met: `breaches` tells it for one target's results, or `nil` when they have no sample.
		func decide(_ condition: ScheduleAlertCondition, breaches: ([ProbeResult]) -> Bool?) {
			let verdicts = targets.map(breaches)
			let undecided = verdicts.contains(nil) || targets.count < targetCount

			if verdicts.contains(true) || (undecided && previousConditions.contains(condition)) {
				met.insert(condition)
			}
		}

		if applying.contains(.loss), let lossAbove {
			decide(.loss) { results in
				ResultStatistics(results: results).averageLoss.map { $0 > lossAbove }
			}
		}

		if applying.contains(.latency), let latencyAbove {
			decide(.latency) { results in
				switch latencyScope {
					case .median:
						return ResultStatistics(results: results).median.map { $0 > latencyAbove }
					case .anyProbe:
						let latencies = results.compactMap { ResultSummary(result: $0.result).latency }

						return latencies.isEmpty ? nil : latencies.contains { $0 > latencyAbove }
				}
			}
		}

		if applying.contains(.httpStatus) {
			decide(.httpStatus) { results in
				let statusCodes = results.compactMap { ResultSummary(result: $0.result).httpStatusCode }

				return statusCodes.isEmpty ? nil : statusCodes.contains { !(200...299).contains($0) }
			}
		}

		if applying.contains(.dnsAnswers), let previousDnsAnswers {
			let changed = Self.dnsAnswers(of: run, targetCount: targetCount).map { $0 != previousDnsAnswers }

			if changed ?? previousConditions.contains(.dnsAnswers) {
				met.insert(.dnsAnswers)
			}
		}

		if applying.contains(.runFailed) {
			let failed = !run.isFinished || targets.joined().contains { $0.result.status == .failed || $0.result.status == .offline }

			if failed {
				met.insert(.runFailed)
			}
		}

		return met
	}

	/// The conditions a run meets that could not be created or followed to its end: only a failed run.
	public func conditionsForFailedRun(of type: MeasurementType) -> Set<ScheduleAlertCondition> {
		conditions(applyingTo: type).intersection([.runFailed])
	}

	/// The distinct answers of a DNS run's probes, as `TYPE value` sorted, each target's prefixed with its index
	/// when comparing. TTLs are left out, since they count down between runs. Probes in different places can get
	/// different answers, such as from a CDN, so the set is what all the probes got together.
	///
	/// `nil` unless the run observed everything: all `targetCount` targets were measured and every probe answered.
	/// A probe that failed or was offline leaves its answers out, and a missing comparison target leaves the others
	/// unprefixed, so such a run can't be compared.
	public static func dnsAnswers(of run: MeasurementRun, targetCount: Int) -> [String]? {
		let allAnswered = run.targets.indices.allSatisfy { index in
			run.results(forTarget: index).allSatisfy { $0.result.status == .finished }
		}

		guard run.targets.count == targetCount, allAnswered else {
			return nil
		}

		var answers: Set<String> = []

		for index in run.targets.indices {
			let prefix = run.isComparison ? "\(index) " : ""

			for probe in run.results(forTarget: index) {
				guard case .finished(.dns(let dns)) = probe.result, let response = dns.finalResponse else {
					continue
				}

				for answer in response.answers {
					answers.insert("\(prefix)\(answer.type) \(answer.value)")
				}
			}
		}

		return answers.sorted()
	}
}

/// A rule a run met.
public enum ScheduleAlertCondition: String, Sendable, Hashable, Codable, CaseIterable, Comparable {
	case loss
	case latency
	case httpStatus
	case dnsAnswers
	case runFailed

	public static func < (lhs: Self, rhs: Self) -> Bool {
		allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
	}
}

/// A change of a schedule between alerting and not. Only these are notified, not every run that alerts.
public enum ScheduleAlertTransition: Sendable, Hashable {
	/// The schedule was fine and a run met these conditions.
	case started(Set<ScheduleAlertCondition>)
	/// The schedule was alerting and a run met none of its conditions.
	case cleared

	/// The transition from the conditions of the previous run to those of this one; `nil` when the schedule stays
	/// fine or stays alerting, even on different conditions.
	public init?(from previous: Set<ScheduleAlertCondition>, to current: Set<ScheduleAlertCondition>) {
		switch (previous.isEmpty, current.isEmpty) {
			case (true, false): self = .started(current)
			case (false, true): self = .cleared
			default: return nil
		}
	}
}
