import AppKit
import GlobalpingKit
import SwiftUI

/// One recorded run in the history list: its type, target or compared targets and tags; where it ran from and on
/// how many probes; how it went, unless it simply finished; packet loss; the fastest, median and slowest headline
/// figures in their latency colours, which every run has, so they stand last, by the time; and its time. With
/// `onRunAgain` it ends with a Run Again button.
struct HistoryRow: View {
	let record: MeasurementRecord
	var isSelected = false
	/// For a list without day headings: a run from a day other than `now`'s shows its date rather than its time.
	var now: Date?
	/// Whether a schedule's run is marked as one; off where every row is the same schedule's.
	var showsSchedule = true
	var onRunAgain: (() -> Void)?

	static let height: CGFloat = 56

	var body: some View {
		HStack(spacing: Spacing.medium) {
			icon

			VStack(alignment: .leading, spacing: 3) {
				HStack(spacing: Spacing.small) {
					title

					if showsSchedule, record.isScheduled {
						Image(systemName: "calendar.badge.clock")
							.font(.system(size: 10))
							.foregroundStyle(.gpTextTertiary)
							.help(record.schedule.map { "Run of the schedule “\($0.displayName)”" } ?? "Run of a deleted schedule")
							.accessibilityLabel("Scheduled")
					}

					if record.isPinned {
						Image(systemName: "pin.fill")
							.font(.system(size: 10))
							.foregroundStyle(.gpTextTertiary)
							.accessibilityLabel("Pinned")
					}

					ForEach(record.tags.prefix(3), id: \.self) { tag in
						TagChip(tag)
					}
				}

				RowDetails(type: record.type?.title ?? record.typeRawValue, details: [record.locationText, probes])
			}
			.layoutPriority(1)

			Spacer(minLength: Spacing.medium)

			HistoryStatusLabel(record: record)
				.frame(width: 112, alignment: .trailing)

			HistoryLoss(record: record)

			HistoryFigures(record: record)

			ListedTime(record: record, now: now)

			if let onRunAgain {
				Button("Run Again", systemImage: "arrow.clockwise", action: onRunAgain)
					.gpGhostButtonStyle(iconOnly: true)
					.controlSize(.small)
					.disabled(record.measurementIDs.isEmpty)
					.help("Run the same measurement again on the same probes")
			}
		}
		.gpListRow(height: Self.height, isSelected: isSelected)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
		.accessibilityActions {
			if let onRunAgain {
				Button("Run Again", action: onRunAgain)
			}
		}
	}

	private var icon: some View {
		RowIconTile(systemImage: record.type?.systemImage ?? "questionmark")
			.help(record.type?.title ?? "")
	}

	private var title: some View {
		HStack(alignment: .firstTextBaseline, spacing: 6) {
			ForEach(Array(record.targets.enumerated()), id: \.offset) { index, target in
				if index > 0 {
					Text("vs")
						.font(.gpSubLabel)
						.foregroundStyle(.gpTextTertiary)
				}

				Text(target)
					.font(.gpBodyMedium)
					.foregroundStyle(.gpTextPrimary)
			}
		}
		.lineLimit(1)
		.truncationMode(.middle)
	}

	/// `12 probes`, when the record knows.
	private var probes: String {
		record.probeCount.map { $0 == 1 ? "1 probe" : "\($0) probes" } ?? ""
	}
}

/// The fastest, median and slowest headline figures of a record in their latency colours, `5,4 · 12 · 98 ms`.
struct HistoryFigures: View {
	let record: MeasurementRecord

	var body: some View {
		if let type = record.type, record.median != nil {
			LatencyFigure {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
					figure(record.fastest, type: type)
						.help("Fastest")

					separator

					figure(record.median, type: type)
						.help("Median")

					separator

					figure(record.slowest, type: type)
						.help("Slowest")
				}
			}
			.accessibilityElement(children: .ignore)
			.accessibilityLabel("Fastest \(record.fastest.latencyText), median \(record.median.latencyText), slowest \(record.slowest.latencyText) milliseconds")
		}
	}

	private var separator: some View {
		Text("·")
			.foregroundStyle(.gpTextTertiary)
	}

	private func figure(_ value: Double?, type: MeasurementType) -> some View {
		Text(value.latencyText)
			.gpLatencyForeground(value, type: type)
	}
}

/// A record's packet loss for ping and MTR, `0 % loss`, in a column of its own that keeps its width without one.
struct HistoryLoss: View {
	let record: MeasurementRecord

	var body: some View {
		Group {
			if let loss = record.packetLoss {
				Text("\(loss.formattedPercent) % loss")
					.foregroundStyle(loss > 0 ? .gpTextPrimary : .gpTextTertiary)
			} else {
				Text(verbatim: "")
			}
		}
		.font(.gpSubLabel)
		.monospacedDigit()
		.lineLimit(1)
		.frame(width: 64, alignment: .trailing)
	}
}

/// How a recorded run went, unless it simply finished: live while running, and a red mark for failed probes, a
/// stop or results the API no longer had.
struct HistoryStatusLabel: View {
	let record: MeasurementRecord

	var body: some View {
		switch record.status {
			case .inProgress:
				StatusChip("Running", kind: .live)
			case .stopped:
				label("Stopped early")
			case .incomplete:
				label("Incomplete")
					.help("Globalping no longer had the results when the app came back to them")
			case .finished where record.failureCount > 0:
				label(record.failureCount == 1 ? "1 failed" : "\(record.failureCount) failed")
			case .finished:
				// Still a view, so the label's column keeps its width in a list.
				Text(verbatim: "")
		}
	}

	private func label(_ text: String) -> some View {
		HStack(spacing: Spacing.iconGap) {
			FailureDot()

			Text(text)
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextSecondary)
				.lineLimit(1)
		}
	}
}

/// A user's tag, as a small neutral capsule.
struct TagChip: View {
	let tag: String

	init(_ tag: String) {
		self.tag = tag
	}

	var body: some View {
		Text(tag)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextSecondary)
			.lineLimit(1)
			.padding(.horizontal, 7)
			.frame(height: 18)
			.background(.gpWash, in: .capsule)
			.fixedSize()
	}
}

/// When a run was created, as lists show it: the time, or the date on another day than `now`. The column is as wide as
/// the widest time or date the user's locale gives, such as `10:58 PM` or `28 Sept`, so the figures before it line up
/// down the list whatever the clock format.
struct ListedTime: View {
	let record: MeasurementRecord
	let now: Date?
	var font: Font = .gpBody

	var body: some View {
		ZStack(alignment: .trailing) {
			Text(verbatim: Self.widest)
				.hidden()

			Text(Self.text(of: record.createdAt, showsDate: showsDate))
		}
		.font(font)
		.monospacedDigit()
		.foregroundStyle(.gpTextSecondary)
		.lineLimit(1)
	}

	/// Whether the run is from another day than `now`, so its date says more than its time.
	private var showsDate: Bool {
		now.map { !Calendar.current.isDate(record.createdAt, inSameDayAs: $0) } ?? false
	}

	private static func text(of date: Date, showsDate: Bool) -> String {
		showsDate ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(date: .omitted, time: .shortened)
	}

	/// The widest text the column can show in the user's locale: a two-digit hour in the morning and the evening, and
	/// the 28th of every month, measured once.
	private static let widest: String = {
		let calendar = Calendar.current
		let year = calendar.component(.year, from: .now)
		let times = [10, 22].compactMap { calendar.date(from: DateComponents(year: year, month: 1, day: 1, hour: $0, minute: 58)) }
			.map { text(of: $0, showsDate: false) }
		let dates = (1...12).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 28)) }
			.map { text(of: $0, showsDate: true) }
		let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)

		return (times + dates).max { ($0 as NSString).size(withAttributes: [.font: font]).width < ($1 as NSString).size(withAttributes: [.font: font]).width } ?? ""
	}()
}
