import AuthenticationServices
import GlobalpingKit
import SwiftUI

/// The Account screen. Signed out: the ways to sign in and what an account adds. Signed in: who, the hourly
/// allowance and credits, and the dashboard pages for the rest. While the credential does not work: why, and signing
/// in again.
struct AccountView: View {
	@Environment(Account.self) private var account
	@Environment(GlobalpingService.self) private var service
	@State private var signOutFailure: FailureBanner.Content?
	@State private var isSigningOut = false

	var body: some View {
		PageScrollView {
			PageHeader(title: "Account") {
				HStack(spacing: Spacing.small) {
					// In every state: the dashboard is where tokens, credits and probes live, signed in or not.
					Link(destination: Account.dashboardURL) {
						Label("Open Dashboard", systemImage: "arrow.up.right")
					}
					.gpSecondaryButtonStyle()
					.help("Open your Globalping dashboard in the browser: \(Account.dashboardURL.absoluteString)")

					if account.canSignOut {
						Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", action: signOut)
							.gpSecondaryButtonStyle()
							.disabled(isSigningOut)
							.help(signOutHelp)
					}
				}
			}

			VStack(alignment: .leading, spacing: Spacing.card) {
				if let signOutFailure {
					FailureBanner(content: signOutFailure) {
						self.signOutFailure = nil
					}
				}

				// Signing in or out swaps one state's cards for another's: the old ones fade out, then the new ones fade
				// in, stacked in place so neither shows over the other or moves while the other passes. The cards take
				// what they show as values, so those fading out keep it rather than redrawing for the new state.
				ZStack(alignment: .topLeading) {
					Group {
						if let reason = account.signInRequired {
							VStack(alignment: .leading, spacing: Spacing.card) {
								FailureBanner(content: Self.signInRequiredContent(reason, kind: account.kind))
								SignInCard()
							}
						} else if account.isSignedIn {
							VStack(alignment: .leading, spacing: Spacing.card) {
								IdentityCard(accountName: account.identity?.accountName, kind: account.kind, avatar: account.avatar)
								UsageCard(allowance: service.allowance)
								DashboardCard()
							}
						} else if let loadFailure = account.tokens.loadFailure {
							VStack(alignment: .leading, spacing: Spacing.card) {
								FailureBanner(content: .init(
									title: "Couldn’t read your sign-in from the keychain",
									message: "\(loadFailure.localizedDescription) Schedules wait until you sign in again, or sign out to run them without an account.",
									systemImage: "key.slash"
								))
								SignInCard()
								BenefitsCard()
							}
						} else {
							VStack(alignment: .leading, spacing: Spacing.card) {
								SignInCard()
								BenefitsCard()
							}
						}
					}
					.gpReplacementTransition()
				}
			}
		}
		.refreshesAllowance(service)
	}

	private var signOutHelp: String {
		switch account.kind {
			case .oauth: "Sign out and revoke this Mac’s access"
			case .apiToken: "Sign out; the token stays on the dashboard"
			case nil: "Forget the saved sign-in and measure without an account"
		}
	}

	private func signOut() {
		isSigningOut = true
		signOutFailure = nil

		Task {
			defer { isSigningOut = false }

			do {
				try await account.signOut()
			} catch {
				signOutFailure = .init(
					title: "Signed out, but the keychain kept the token",
					message: "\(error.localizedDescription) Globalping may sign in with it again at the next launch; remove “Globalping” in Keychain Access to prevent that.",
					systemImage: "key.slash"
				)
			}

			await service.accountChanged()
		}
	}

	static func signInRequiredContent(_ reason: TokenStore.SignInRequired.Reason, kind: Account.Kind?) -> FailureBanner.Content {
		.init(
			title: "Sign in again",
			message: Account.signInRequiredProblem(reason, kind: kind) + " Measurements fail until you sign in again, or sign out to measure without an account.",
			systemImage: "person.crop.circle.badge.exclamationmark"
		)
	}
}

/// The two ways to sign in: through the browser when the app has an OAuth client, and with a token from the
/// dashboard.
private struct SignInCard: View {
	private enum Activity {
		case browser
		case token
	}

	@Environment(Account.self) private var account
	@Environment(GlobalpingService.self) private var service
	@Environment(\.webAuthenticationSession) private var webAuthenticationSession
	@State private var token = ""
	@State private var activity: Activity?
	@State private var failure: FailureBanner.Content?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var trimmedToken: String {
		// Copying from the dashboard can bring a line break or spaces along.
		token.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	var body: some View {
		SectionCard(account.signInRequired == nil ? "Sign in" : "Sign in again") {
			VStack(alignment: .leading, spacing: Spacing.large) {
				if account.oauth != nil {
					browserSignIn

					HStack(spacing: Spacing.medium) {
						Hairline(.rule)
						Text("or use an API token")
							.font(.gpSubLabel)
							.foregroundStyle(.gpTextTertiary)
							.fixedSize()
						Hairline(.rule)
					}
				}

				tokenSignIn

				if let failure {
					FailureBanner(content: failure) {
						setFailure(nil)
					}
					.gpRevealTransition()
				}
			}
		}
	}

	private var browserSignIn: some View {
		HStack(spacing: Spacing.large) {
			Button(action: signInWithBrowser) {
				Label(activity == .browser ? "Waiting for the Browser…" : "Sign In with Globalping", systemImage: "person.crop.circle")
			}
			.gpPrimaryButtonStyle(minWidth: 220)
			.controlSize(.large)
			.disabled(activity != nil)

			Text("Opens Globalping in a browser window, where you sign in with GitHub and allow this Mac to run measurements.")
				.font(.gpBody)
				.foregroundStyle(.gpTextSecondary)
				.fixedSize(horizontal: false, vertical: true)
		}
	}

	private var tokenSignIn: some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			HStack(alignment: .bottom, spacing: Spacing.medium) {
				FormField(title: "API token") {
					SecureField("Paste a token from the dashboard", text: $token)
						.gpFieldWell(isInvalid: failure != nil && activity == nil && !token.isEmpty)
						.onSubmit(signInWithToken)
						.disabled(activity != nil)
				}

				Button(activity == .token ? "Checking…" : "Sign In", action: signInWithToken)
					.gpSecondaryButtonStyle()
					.disabled(trimmedToken.isEmpty || activity != nil)
					// Lines up with the field, above the field's message slot.
					.padding(.bottom, FormFieldMetrics.messageSlotHeight)
			}
			.controlSize(.large)

			HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
				Text("Create one on the dashboard’s")
				// Underlined in the primary text colour: the brand teal is too faint for text.
				Link("Tokens page", destination: Account.tokensURL)
					.underline()
					.foregroundStyle(.gpTextPrimary)
				Text("and leave Allowed origins empty: tokens limited to websites don’t work in apps.")
			}
			.font(.gpSubLabel)
			.foregroundStyle(.gpTextSecondary)
			.padding(.top, -FormFieldMetrics.messageSlotHeight + Spacing.xSmall)
		}
	}

	private func signInWithToken() {
		let token = trimmedToken

		guard !token.isEmpty, activity == nil else {
			return
		}

		run(.token) {
			try await account.signIn(apiToken: token)
		}
	}

	private func signInWithBrowser() {
		run(.browser) {
			try await account.signInWithBrowser { url, callbackScheme in
				try await webAuthenticationSession.authenticate(
					using: url,
					callback: .customScheme(callbackScheme),
					// Keeps the dashboard's GitHub sign-in, so signing in again needs only the approval.
					preferredBrowserSession: .shared,
					additionalHeaderFields: [:]
				)
			}
		}
	}

	private func run(_ activity: Activity, signIn: @escaping () async throws -> Limits) {
		self.activity = activity
		setFailure(nil)

		Task {
			do {
				let limits = try await signIn()
				service.update(from: limits, now: .now)
				// Signed in, so this card is leaving: it keeps the sign-in under way, and the token, while it fades out.
			} catch {
				self.activity = nil
				setFailure(FailureBanner.Content(signInError: error))
			}
		}
	}

	/// Shows or hides the failure for the whole window, so the cards below this one move with it.
	private func setFailure(_ failure: FailureBanner.Content?) {
		withAnimation(Motion.reduced(Motion.reveal, reduceMotion)) {
			self.failure = failure
		}
	}
}

/// Who is signed in, and how.
private struct IdentityCard: View {
	let accountName: String?
	let kind: Account.Kind?
	let avatar: NSImage?

	var body: some View {
		HStack(spacing: Spacing.large) {
			Avatar(image: avatar)

			VStack(alignment: .leading, spacing: Spacing.xxSmall) {
				Text(accountName ?? "Globalping account")
					.font(.gpCardTitle)
					.foregroundStyle(.gpTextPrimary)
					.textSelection(.enabled)

				Text(kind == .oauth ? "Signed in with Globalping in the browser" : "Signed in with an API token from the dashboard")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
			}

			Spacer(minLength: 0)
		}
		.padding(Spacing.card)
		.frame(maxWidth: .infinity, alignment: .leading)
		.gpCard()
	}
}

/// A round GitHub picture, or the person symbol until it has loaded, when there is none, or when it failed.
private struct Avatar: View {
	let image: NSImage?

	var body: some View {
		Group {
			if let image {
				Image(nsImage: image)
					.resizable()
					.scaledToFill()
					.clipShape(.circle)
					.overlay {
						Circle().strokeBorder(.gpCardBorder)
					}
			} else {
				Image(systemName: "person.crop.circle.fill")
					.font(.system(size: Account.avatarSize))
					.foregroundStyle(.gpTextTertiary)
			}
		}
		.frame(width: Account.avatarSize, height: Account.avatarSize)
		.gpAnimation(Motion.content, value: image)
		.accessibilityHidden(true)
	}
}

/// The hourly allowance with a gauge and its reset, and the credits.
private struct UsageCard: View {
	let allowance: GlobalpingService.Allowance?

	var body: some View {
		HStack(alignment: .top, spacing: 0) {
			figure(title: "Tests left this hour") {
				if let allowance {
					metric(allowance.remaining.formatted(), unit: "of \(allowance.limit.formatted())")

					AllowanceGauge(fraction: allowance.remainingFraction)
						.accessibilityElement()
						.accessibilityLabel("Tests left this hour")
						.accessibilityValue("\(allowance.remaining) of \(allowance.limit)")

					TimelineView(.periodic(from: .now, by: 30)) { context in
						detail(resetText(allowance, now: context.date))
					}
				} else {
					metric("–", unit: nil)
					detail("Loading…")
				}
			}

			Hairline(.row, axis: .vertical)
				.padding(.vertical, Spacing.large)

			figure(title: "Credits") {
				metric(allowance?.credits?.formatted() ?? "–", unit: nil)
				detail("Used after the hourly tests, one per test. Earn them by hosting a probe or sponsoring Globalping.")
			}
		}
		.fixedSize(horizontal: false, vertical: true)
		.gpCard()
		.gpAnimation(Motion.state, value: allowance)
	}

	private func figure(title: String, @ViewBuilder content: () -> some View) -> some View {
		VStack(alignment: .leading, spacing: Spacing.small) {
			Text(title)
				.font(.gpFieldLabel)
				.foregroundStyle(.gpTextSecondary)

			content()
		}
		.padding(Spacing.card)
		.frame(maxWidth: .infinity, alignment: .topLeading)
	}

	private func metric(_ value: String, unit: String?) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
			Text(value)
				.font(.gpMetric)
				.foregroundStyle(.gpTextPrimary)
				.gpNumericTransition()

			if let unit {
				Text(unit)
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)
			}
		}
	}

	private func detail(_ text: String) -> some View {
		Text(text)
			.font(.gpSubLabel)
			.foregroundStyle(.gpTextSecondary)
			.fixedSize(horizontal: false, vertical: true)
	}

	private func resetText(_ allowance: GlobalpingService.Allowance, now: Date) -> String {
		// The API reports no window until the first test of the hour.
		guard let minutes = allowance.minutesUntilReset(now: now) else {
			return "The hour starts with your next test."
		}

		let reset = "Resets in \(minutes) min"

		guard allowance.remaining == 0, (allowance.credits ?? 0) > 0 else {
			return reset
		}

		return reset + "; until then, measurements use credits."
	}
}

/// A full-width 6 pt bar filled to the share of the hour's tests left.
private struct AllowanceGauge: View {
	let fraction: Double

	var body: some View {
		GeometryReader { geometry in
			Capsule()
				.fill(.gpBarTrack)
				.overlay(alignment: .leading) {
					Capsule()
						.fill(.gpBrand)
						.frame(width: geometry.size.width * fraction)
				}
		}
		.frame(height: 6)
		.frame(maxWidth: 320)
	}
}

/// The account pages that live on the web dashboard for now.
private struct DashboardCard: View {
	var body: some View {
		SectionCard("On the dashboard") {
			VStack(alignment: .leading, spacing: Spacing.medium) {
				Text("Credit history, API tokens and the probes you host are managed on the Globalping dashboard.")
					.font(.gpBody)
					.foregroundStyle(.gpTextSecondary)

				HStack(spacing: Spacing.small) {
					link("Dashboard", url: Account.dashboardURL)
					link("Credit History", url: Account.creditsURL)
					link("Tokens", url: Account.tokensURL)
					link("Probes", url: Account.probesURL)
				}
				.padding(.leading, -ControlMetrics.horizontalPadding(for: .regular))
			}
		}
	}

	private func link(_ title: String, url: URL) -> some View {
		Link(destination: url) {
			Label(title, systemImage: "arrow.up.right")
		}
		.gpGhostButtonStyle()
		.help(url.absoluteString)
	}
}

/// What signing in adds.
private struct BenefitsCard: View {
	var body: some View {
		SectionCard("What an account adds") {
			Grid(alignment: .leading, horizontalSpacing: Spacing.xxLarge, verticalSpacing: Spacing.medium) {
				GridRow {
					Color.clear
						.gridCellUnsizedAxes([.horizontal, .vertical])
					header("Without account")
					header("Signed in")
				}

				row("Tests an hour", GlobalpingService.anonymousHourlyTests.formatted(), GlobalpingService.signedInHourlyTests.formatted())
				row("Probes per measurement", GlobalpingService.anonymousProbeLimit.formatted(), GlobalpingService.signedInProbeLimit.formatted())
				row("Credits", "–", "1 per test over the hourly limit")
			}

			Text("Earn credits by hosting a probe or sponsoring Globalping.")
				.font(.gpSubLabel)
				.foregroundStyle(.gpTextSecondary)
		}
	}

	private func header(_ title: String) -> some View {
		Text(title)
			.font(.gpColumnHeader)
			.foregroundStyle(.gpTextTertiary)
	}

	private func row(_ title: String, _ anonymous: String, _ signedIn: String) -> some View {
		GridRow {
			Text(title)
				.foregroundStyle(.gpTextSecondary)
			Text(anonymous)
				.foregroundStyle(.gpTextSecondary)
			Text(signedIn)
				.foregroundStyle(.gpTextPrimary)
				.fontWeight(.medium)
		}
		.font(.gpBody)
		.monospacedDigit()
	}
}

extension FailureBanner.Content {
	/// What went wrong signing in, or `nil` when the user closed the browser window.
	init?(signInError error: any Error) {
		switch error {
			case AccountVerifier.Rejection.unknownToken:
				self.init(
					title: "Globalping doesn’t know this token",
					message: "Check that you copied all of it. Tokens deleted on the dashboard stop working.",
					systemImage: "key.slash"
				)
			case AccountVerifier.Rejection.expiredOrOriginRestricted:
				self.init(
					title: "This token doesn’t work in apps",
					message: "It has expired, or it allows only certain websites (Allowed origins). Apps send no origin, so create a token without allowed origins on the dashboard.",
					systemImage: "key.slash"
				)
			case AccountVerifier.Rejection.notAUserToken:
				self.init(
					title: "This token isn’t tied to an account",
					message: "Create a token on the dashboard’s Tokens page.",
					systemImage: "key.slash"
				)
			case let error as ASWebAuthenticationSessionError where error.code == .canceledLogin:
				return nil
			case OAuthError.accessDenied:
				self.init(title: "Access declined", message: "This Mac wasn’t allowed to run measurements for your account.", systemImage: "hand.raised")
			case let error as OAuthError:
				self.init(title: "Sign-in failed", message: error.message, systemImage: "exclamationmark.triangle.fill")
			case let error as KeychainError:
				self.init(title: "Couldn’t save your sign-in", message: "The keychain refused it: \(error.description)", systemImage: "key.slash")
			case let error as URLError:
				self.init(title: "Can’t reach Globalping", message: error.localizedDescription, systemImage: "wifi.exclamationmark")
			default:
				self.init(title: "Sign-in failed", message: error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
		}
	}
}

extension OAuthError {
	/// What globalping-auth answered, for the user.
	var message: String {
		switch self {
			case .server(_, let description?): description
			case .server(let code, nil): "Globalping answered “\(code)”."
			case .invalidCallback: "The browser returned without an authorization. Try again."
			case .unexpectedResponse(let statusCode): "Globalping answered with status \(statusCode). Try again later."
			case .accessDenied: "Access was declined."
		}
	}
}
