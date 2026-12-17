import GlobalpingKit
import SwiftUI

extension View {
	/// Fetches the allowance while the view is on screen: when it appears or `trigger` changes, such as each time the
	/// menu bar panel opens, and again when the hourly window starts over.
	func refreshesAllowance(_ service: GlobalpingService, on trigger: Int = 0) -> some View {
		task(id: trigger) {
			await service.refreshAllowance()
		}
		.task(id: service.allowance?.resetsAt) {
			guard let resetsAt = service.allowance?.resetsAt else {
				return
			}

			do {
				try await Task.sleep(for: .seconds(max(resetsAt.timeIntervalSinceNow, 0) + 1))
			} catch {
				return
			}

			await service.refreshAllowance()
		}
	}
}

/// The tests left this hour with a small meter, and the credits once the measurement would use them. The meter
/// turns red when the measurement could use more than the tests and credits left; the tooltip gives its cost. While
/// the account needs signing in again, that shows instead, with the reason in the tooltip.
struct AllowanceSummary: View {
	/// The most tests the measurement can use.
	let cost: Int
	let targetCount: Int
	let allowance: GlobalpingService.Allowance?
	/// Why the account's credential stopped working, while it does not.
	let signInProblem: String?
	/// Whether the Mac is offline, which no measurement gets past.
	let isOffline: Bool
	/// Whether the line names the credits, unless they show next to it, as in the menu bar panel.
	let showsCredits: Bool

	/// The summary for a measurement of `draft`, from what the service knows of the account, the network and the
	/// allowance.
	init(draft: MeasurementDraft, service: GlobalpingService, showsCredits: Bool = true) {
		self.showsCredits = showsCredits
		cost = draft.maximumTestCount
		targetCount = max(draft.targets.count, 1)
		allowance = service.allowance
		signInProblem = service.account.signInRequired.map { Account.signInRequiredProblem($0, kind: service.account.kind) }
		isOffline = service.isOnline == false
	}

	var body: some View {
		HStack(spacing: Spacing.medium) {
			if signInProblem != nil {
				HStack(spacing: Spacing.xSmall) {
					FailureDot()

					Text("Sign in again to measure")
						.foregroundStyle(.gpTextSecondary)
				}
			} else if isOffline {
				Label("Offline", systemImage: "wifi.slash")
					.labelStyle(.titleAndIcon)
					.foregroundStyle(.gpTextSecondary)
			} else if let allowance {
				TimelineView(.periodic(from: .now, by: 30)) { context in
					Text(remainingText(allowance, now: context.date))
						.foregroundStyle(.gpTextSecondary)
						// Wraps rather than widening a narrow place such as the menu bar panel.
						.lineLimit(2)
						.fixedSize(horizontal: false, vertical: true)
				}

				AllowanceMeter(fraction: allowance.remainingFraction, isShort: isShort)
					.accessibilityElement()
					.accessibilityLabel("Tests left this hour")
					.accessibilityValue("\(allowance.remaining) of \(allowance.limit)\(isShort ? ", not enough for this measurement" : "")")
			}
		}
		.font(.gpCaption)
		.monospacedDigit()
		.lineLimit(1)
		.gpAnimation(Motion.state, value: allowance)
		.gpAnimation(Motion.state, value: signInProblem)
		.gpAnimation(Motion.state, value: isOffline)
		.help(helpText)
	}

	private var coverage: GlobalpingService.Coverage? {
		allowance?.coverage(of: cost)
	}

	private var helpText: String {
		if let signInProblem {
			return signInProblem + " Sign in again on the Account screen."
		}

		if isOffline {
			return "Your Mac is offline. Measurements need an internet connection."
		}

		let tests = cost == 1 ? "1 test" : "\(cost.formatted()) tests"
		let usage = targetCount > 1 ? "This measurement uses up to \(tests), one per probe and target." : "This measurement uses up to \(tests), one per probe."

		guard let allowance, let coverage else {
			return usage
		}

		let reset = allowance.resetsAt.map { "the count resets \($0.formatted(.relative(presentation: .named)))" } ?? "the hour starts with your next test"
		let hourly = "You can run \(allowance.limit.formatted()) tests an hour; \(reset)."

		guard let credits = allowance.credits else {
			return "\(usage) \(hourly)"
		}

		let paid = if coverage.shortfall > 0 {
			" That is more than this hour’s tests and your \(credits.formatted()) credits cover."
		} else if coverage.credits > 0 {
			" Up to \(coverage.credits.formatted()) of them use credits, one per test over the hourly limit."
		} else {
			" After that, each test uses a credit; you have \(credits.formatted())."
		}

		return "\(usage) \(hourly)\(paid)"
	}

	private var isShort: Bool {
		(coverage?.shortfall ?? 0) > 0
	}

	private func remainingText(_ allowance: GlobalpingService.Allowance, now: Date) -> String {
		let left = "\(allowance.remaining.formatted()) / \(allowance.limit.formatted()) tests left"

		// Signed in: the credits matter once the measurement needs them.
		if let credits = allowance.credits, let coverage, coverage.credits > 0 || coverage.shortfall > 0 {
			let hourly = allowance.remaining > 0 ? left : "Hourly tests used up"

			return showsCredits ? "\(hourly) · \(credits.formatted()) credits" : hourly
		}

		guard isShort, let minutes = allowance.minutesUntilReset(now: now) else {
			return left + " this hour"
		}

		return "\(left), more in \(minutes) min"
	}
}

/// A 4 pt capsule filled to the share of the allowance left, in brand teal, or red when the measurement needs more.
private struct AllowanceMeter: View {
	let fraction: Double
	let isShort: Bool

	private static let width: CGFloat = 72

	var body: some View {
		Capsule()
			.fill(.gpBarTrack)
			.frame(width: Self.width, height: 4)
			.overlay(alignment: .leading) {
				Capsule()
					.fill(isShort ? Color.gpFailure : .gpBrand)
					.frame(width: max(Self.width * fraction, isShort ? 4 : 0), height: 4)
			}
	}
}
