import Foundation

/// How often a schedule runs: one of the presets, or any whole number of minutes from five.
public struct ScheduleInterval: Sendable, Hashable, Codable, Comparable {
	/// The shortest interval: a schedule runs at most every five minutes.
	public static let minimumMinutes = 5
	/// The longest interval a schedule can be given: 24 hours.
	public static let maximumMinutes = 24 * 60
	/// The intervals offered as presets: 5, 15 and 30 minutes, and 1, 6, 12 and 24 hours.
	public static let presets: [ScheduleInterval] = [5, 15, 30, 60, 360, 720, 1440].map { ScheduleInterval(minutes: $0) }

	public let minutes: Int

	/// An interval of `minutes`, raised to the minimum.
	public init(minutes: Int) {
		self.minutes = max(minutes, Self.minimumMinutes)
	}

	/// In floating point, so the cost of a typed interval of any length can be shown before the editor refuses it.
	public var seconds: TimeInterval {
		TimeInterval(minutes) * 60
	}

	public var isPreset: Bool {
		Self.presets.contains(self)
	}

	public static func < (lhs: Self, rhs: Self) -> Bool {
		lhs.minutes < rhs.minutes
	}
}

/// When schedules are due. A schedule keeps the time of its next run; it is due once that time has come. A run
/// that starts late, such as after the Mac slept through several due times, counts for all of them: the next run
/// is the first time on the schedule's grid after the run, so missed runs are never made up.
///
/// Every function takes the current time as an argument and reads no clock.
public enum ScheduleTiming {
	/// A schedule as far as timing goes.
	public struct Slot: Sendable, Hashable {
		public let id: UUID
		/// `nil` for a schedule that does not run, such as a paused one.
		public let nextDueAt: Date?
		public let interval: ScheduleInterval

		public init(id: UUID, nextDueAt: Date?, interval: ScheduleInterval) {
			self.id = id
			self.nextDueAt = nextDueAt
			self.interval = interval
		}
	}

	/// The schedules due at `now`, the longest overdue first.
	public static func due(_ slots: [Slot], now: Date) -> [UUID] {
		let due: [(id: UUID, at: Date)] = slots.compactMap { slot in
			guard let at = slot.nextDueAt, at <= now else {
				return nil
			}

			return (slot.id, at)
		}

		return due
			.sorted { $0.at == $1.at ? $0.id.uuidString < $1.id.uuidString : $0.at < $1.at }
			.map(\.id)
	}

	/// When the next schedule after `now` is due, to wake then; `nil` when none is waiting.
	public static func nextWake(_ slots: [Slot], now: Date) -> Date? {
		slots.compactMap(\.nextDueAt).filter { $0 > now }.min()
	}

	/// A due time brought forward to at most one interval from `now`. A due time further out can only come from the
	/// clock being set back, which would otherwise hold the schedule for as long; keep the result as the new due time.
	public static func clampedDue(_ due: Date, interval: ScheduleInterval, now: Date) -> Date {
		min(due, now.addingTimeInterval(interval.seconds))
	}

	/// The next due time after a run that was due at `due` started at `now`: the first time after `now` on the grid
	/// of `interval`s from `due`. A run on time keeps the grid without drifting; a late run skips the times it missed.
	public static func nextDue(after due: Date, interval: ScheduleInterval, now: Date) -> Date {
		guard now >= due else {
			return due.addingTimeInterval(interval.seconds)
		}

		let missed = (now.timeIntervalSince(due) / interval.seconds).rounded(.down)

		return due.addingTimeInterval((missed + 1) * interval.seconds)
	}

	/// The due time of a schedule created, resumed or given a new interval at `now`: one interval after its last
	/// run, or `now` when that is past or it has never run, so it runs right away.
	public static func dueWhenStarted(lastRunAt: Date?, interval: ScheduleInterval, now: Date) -> Date {
		guard let lastRunAt else {
			return now
		}

		return max(lastRunAt.addingTimeInterval(interval.seconds), now)
	}

	/// The due time after a run started by hand at `now`: the interval starts over.
	public static func dueAfterManualRun(interval: ScheduleInterval, now: Date) -> Date {
		now.addingTimeInterval(interval.seconds)
	}
}
