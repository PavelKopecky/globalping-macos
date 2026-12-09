import Foundation
import GlobalpingKit
import SwiftData

/// What the history list shows: records matching the search text and the filters.
struct HistoryFilter: Equatable {
	/// How far back the list reaches.
	enum Period: String, CaseIterable, Identifiable {
		case anyTime
		case today
		case week
		case month
		case quarter

		var id: Self { self }

		var title: String {
			switch self {
				case .anyTime: "Any Time"
				case .today: "Today"
				case .week: "Last 7 Days"
				case .month: "Last 30 Days"
				case .quarter: "Last 90 Days"
			}
		}

		/// The earliest time shown, or `nil` for any time.
		func start(now: Date, calendar: Calendar) -> Date? {
			let today = calendar.startOfDay(for: now)

			return switch self {
				case .anyTime: nil
				case .today: today
				case .week: calendar.date(byAdding: .day, value: -6, to: today)
				case .month: calendar.date(byAdding: .day, value: -29, to: today)
				case .quarter: calendar.date(byAdding: .day, value: -89, to: today)
			}
		}
	}

	/// Who started the runs.
	enum Source: String, CaseIterable, Identifiable {
		case all
		case byHand
		case scheduled

		var id: Self { self }

		var title: String {
			switch self {
				case .all: "All Runs"
				case .byHand: "Run by Hand"
				case .scheduled: "Scheduled"
			}
		}
	}

	var searchText = ""
	var type: MeasurementType?
	var source = Source.all
	var period = Period.anyTime
	var pinnedOnly = false
	var failuresOnly = false

	/// Whether a filter other than the search narrows the list.
	var hasFilters: Bool {
		type != nil || source != .all || period != .anyTime || pinnedOnly || failuresOnly
	}

	/// The records that match, newest first: the first `limit` of them, as the list shows a page at a time.
	func descriptor(limit: Int, now: Date, calendar: Calendar = .current) -> FetchDescriptor<MeasurementRecord> {
		var descriptor = FetchDescriptor(predicate: predicate(now: now, calendar: calendar), sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
		descriptor.fetchLimit = limit

		return descriptor
	}

	/// The filters and every word of the search, in the store's query, so the list never loads records it does not show.
	func predicate(now: Date, calendar: Calendar = .current) -> Predicate<MeasurementRecord> {
		let start = period.start(now: now, calendar: calendar) ?? .distantPast
		let typeRawValue = type?.rawValue
		let anyType = typeRawValue == nil
		let typeValue = typeRawValue ?? ""
		let anySource = source == .all
		let scheduled = source == .scheduled
		let pinnedOnly = pinnedOnly
		let failuresOnly = failuresOnly
		let incomplete = HistoryStatus.incomplete.rawValue

		let filters = #Predicate<MeasurementRecord> { record in
			record.createdAt >= start
				&& (anyType || record.typeRawValue == typeValue)
				&& (anySource || record.isScheduled == scheduled)
				&& (!pinnedOnly || record.isPinned)
				&& (!failuresOnly || record.failureCount > 0 || record.statusRawValue == incomplete)
		}

		return searchText.split(whereSeparator: \.isWhitespace).reduce(filters) { predicate, word in
			let word = String(word)

			return #Predicate<MeasurementRecord> { record in
				predicate.evaluate(record) && record.searchText.localizedStandardContains(word)
			}
		}
	}
}

/// Records of one day, for the list's sections.
struct HistoryDay: Identifiable {
	let day: Date
	let records: [MeasurementRecord]

	var id: Date { day }

	/// Consecutive records grouped by the day they were created on, newest first as given.
	static func group(_ records: [MeasurementRecord], calendar: Calendar = .current) -> [HistoryDay] {
		var days: [HistoryDay] = []
		var current: (day: Date, records: [MeasurementRecord])?

		for record in records {
			let day = calendar.startOfDay(for: record.createdAt)

			if current?.day == day {
				current?.records.append(record)
			} else {
				if let current {
					days.append(HistoryDay(day: current.day, records: current.records))
				}

				current = (day, [record])
			}
		}

		if let current {
			days.append(HistoryDay(day: current.day, records: current.records))
		}

		return days
	}

	/// `Today`, `Yesterday`, `Wednesday, 2 December`, with the year when it is not this year's.
	func title(now: Date, calendar: Calendar = .current) -> String {
		if calendar.isDate(day, inSameDayAs: now) {
			return "Today"
		}

		if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)), calendar.isDate(day, inSameDayAs: yesterday) {
			return "Yesterday"
		}

		let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)

		return sameYear
			? day.formatted(.dateTime.weekday(.wide).day().month(.wide))
			: day.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
	}
}
