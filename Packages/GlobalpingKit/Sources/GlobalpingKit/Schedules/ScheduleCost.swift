import Foundation

/// The tests a schedule uses: each run uses up to one test per probe and target.
public struct ScheduleCost: Sendable, Hashable {
	/// The most tests one run uses.
	public let testsPerRun: Int
	public let interval: ScheduleInterval

	public init(testsPerRun: Int, interval: ScheduleInterval) {
		self.testsPerRun = max(testsPerRun, 0)
		self.interval = interval
	}

	/// The tests of a draft run at `interval`.
	public init(draft: MeasurementDraft, interval: ScheduleInterval) {
		self.init(testsPerRun: draft.maximumTestCount, interval: interval)
	}

	public var runsPerHour: Double {
		3600 / interval.seconds
	}

	public var testsPerHour: Double {
		Double(testsPerRun) * runsPerHour
	}

	public var testsPerDay: Double {
		testsPerHour * 24
	}

	/// How the tests of schedules running together, and of one run of this schedule, fit the hourly allowance.
	public struct Budget: Sendable, Hashable {
		/// The tests all the schedules use in an hour, this one included.
		public let testsPerHour: Double
		/// The most tests one run of this schedule uses.
		public let testsPerRun: Int
		public let hourlyLimit: Int

		public init(testsPerHour: Double, testsPerRun: Int, hourlyLimit: Int) {
			self.testsPerHour = testsPerHour
			self.testsPerRun = testsPerRun
			self.hourlyLimit = hourlyLimit
		}

		/// Whether the schedules use more tests an hour than the allowance, or one run alone does.
		public var isOverLimit: Bool {
			overflowPerHour > 0 || overflowPerRun > 0
		}

		/// The tests an hour over the allowance, which use credits or are refused.
		public var overflowPerHour: Double {
			max(testsPerHour - Double(hourlyLimit), 0)
		}

		/// The tests a day over the allowance: as many credits when signed in.
		public var overflowPerDay: Double {
			overflowPerHour * 24
		}

		/// The tests one run uses over the allowance, however rarely it runs: a run needs them all within an hour, so
		/// at least this many use credits or are refused each time.
		public var overflowPerRun: Int {
			max(testsPerRun - hourlyLimit, 0)
		}

		/// The share of the hourly allowance the schedules use, before any measurement run by hand.
		public var shareOfLimit: Double {
			hourlyLimit > 0 ? testsPerHour / Double(hourlyLimit) : 0
		}
	}

	/// This schedule's tests together with `others` tests an hour from the other running schedules.
	public func budget(withOthers others: Double, hourlyLimit: Int) -> Budget {
		Budget(testsPerHour: testsPerHour + others, testsPerRun: testsPerRun, hourlyLimit: hourlyLimit)
	}
}
