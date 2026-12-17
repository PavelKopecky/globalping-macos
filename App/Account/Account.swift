import AppKit
import GlobalpingKit

/// The Globalping account the app signs in to: the credential (through `tokens`, which also gives the API client its
/// token), who it belongs to, and signing in with a pasted token or through the browser. One instance is shared
/// through the environment.
@MainActor
@Observable
final class Account {
	enum Kind: Equatable {
		/// A token pasted from the dashboard's Tokens page.
		case apiToken
		/// Signed in through globalping-auth in the browser.
		case oauth
	}

	static let dashboardURL = URL(string: "https://dash.globalping.io")!
	static let tokensURL = dashboardURL.appending(path: "tokens")
	static let creditsURL = dashboardURL.appending(path: "credits")
	static let probesURL = dashboardURL.appending(path: "probes")
	/// The size the account's picture shows at.
	static let avatarSize: CGFloat = 36

	let tokens: TokenStore
	/// The app's OAuth client, or `nil` while it is not registered, which hides browser sign-in.
	let oauth: OAuthConfiguration?
	/// Who the credential belongs to, once globalping-auth said so.
	private(set) var identity: TokenIntrospection?
	/// The last picture loaded, with the address it came from.
	private var loadedAvatar: (url: URL, image: NSImage)?

	@ObservationIgnored private let authorization: AuthorizationClient
	@ObservationIgnored private let verifier: AccountVerifier

	init(storage: any CredentialStorage, oauth: OAuthConfiguration?, appVersion: String, identity: TokenIntrospection? = nil) {
		let authorization = AuthorizationClient(appVersion: appVersion)

		self.tokens = TokenStore(storage: storage, authorization: authorization, clientID: oauth?.clientID)
		self.oauth = oauth
		self.identity = identity
		self.authorization = authorization
		self.verifier = AccountVerifier(appVersion: appVersion, authorization: authorization)
	}

	/// The account of this Mac: the credential in the keychain, and the OAuth client from the build configuration.
	static func live(bundle: Bundle = .main) -> Account {
		Account(
			storage: KeychainCredentialStorage(service: bundle.bundleIdentifier ?? "io.globalping.mac"),
			oauth: OAuthConfiguration(
				clientID: bundle.object(forInfoDictionaryKey: "GlobalpingOAuthClientID") as? String,
				redirectURI: bundle.object(forInfoDictionaryKey: "GlobalpingOAuthRedirectURI") as? String
			),
			appVersion: bundle.appVersion
		)
	}

	/// An account kept in memory, for previews.
	static func inMemory(_ credential: Credential? = nil, oauth: OAuthConfiguration? = nil, identity: TokenIntrospection? = nil) -> Account {
		Account(storage: InMemoryCredentialStorage(credential), oauth: oauth, appVersion: Bundle.main.appVersion, identity: identity)
	}

	enum Status: Equatable {
		case signedOut
		case signedIn
		case signInRequired
	}

	/// Changes when signing in or out and when the credential stops working, not when OAuth tokens are refreshed.
	var status: Status {
		switch tokens.state {
			case .signedOut: .signedOut
			case .signedIn: .signedIn
			case .signInRequired: .signInRequired
		}
	}

	/// Why the credential stopped working, in one sentence for every place that says so.
	nonisolated static func signInRequiredProblem(_ reason: TokenStore.SignInRequired.Reason, kind: Kind?) -> String {
		switch (reason, kind) {
			case (.rejected, .apiToken):
				"Globalping no longer accepts your API token: it was deleted or expired, or it now allows only certain websites."
			case (.rejected, _):
				"Globalping no longer accepts this Mac’s sign-in; its access may have been revoked on the dashboard."
			case (.sessionExpired, _):
				"Your Globalping sign-in expired after two weeks without use."
		}
	}

	/// Whether requests carry a credential, working or not.
	var isSignedIn: Bool {
		tokens.state.credential != nil
	}

	var kind: Kind? {
		switch tokens.state.credential {
			case .apiToken: .apiToken
			case .oauth: .oauth
			case nil: nil
		}
	}

	/// Why the credential stopped working, while it does not.
	var signInRequired: TokenStore.SignInRequired.Reason? {
		if case .signInRequired(_, let reason) = tokens.state {
			return reason
		}

		return nil
	}

	/// Why schedules wait for the user to sign in again or sign out, in one sentence, while they do: the credential
	/// stopped working, or the one saved could not be read from the keychain. Run without it, they would spend the
	/// anonymous allowance and fail over its probe limit.
	var schedulesSignInProblem: String? {
		if let signInRequired {
			Self.signInRequiredProblem(signInRequired, kind: kind)
		} else if tokens.loadFailure != nil {
			"Globalping couldn’t read your saved sign-in from the keychain."
		} else {
			nil
		}
	}

	/// Whether there is a credential to sign out of: one in use, working or not, or one saved that could not be read.
	var canSignOut: Bool {
		isSignedIn || tokens.loadFailure != nil
	}

	/// Checks a token from the dashboard and signs in with it. The current credential stays until the new one is
	/// accepted.
	///
	/// - Returns: The new account's limits.
	/// - Throws: `AccountVerifier.Rejection`, a `KeychainError`, or the error of a request that failed.
	func signIn(apiToken: String) async throws -> Limits {
		let account = try await verifier.verify(token: apiToken)

		try tokens.signIn(.apiToken(apiToken))
		identity = account.identity

		return account.limits
	}

	/// Signs in through globalping-auth: `authenticate` shows the authorization page and returns the URL it
	/// redirected to.
	///
	/// - Returns: The new account's limits.
	func signInWithBrowser(authenticate: (_ url: URL, _ callbackScheme: String) async throws -> URL) async throws -> Limits {
		guard let oauth else {
			preconditionFailure("Browser sign-in needs an OAuth client ID")
		}

		let request = authorization.authorizationRequest(for: oauth)
		let callback = try await authenticate(request.url, oauth.callbackScheme)
		let code = try request.authorizationCode(from: callback)
		let fresh = try await authorization.exchange(code: code, for: request, now: .now)

		do {
			let account = try await verifier.verify(token: fresh.accessToken)

			try tokens.signIn(.oauth(fresh))
			identity = account.identity

			return account.limits
		} catch {
			// Tokens that are not used are revoked rather than left working for two weeks.
			try? await authorization.revoke(fresh.refreshToken ?? fresh.accessToken)
			throw error
		}
	}

	/// Forgets the credential, revoking OAuth tokens; dashboard tokens stay on the dashboard.
	func signOut() async throws {
		identity = nil
		try await tokens.signOut()
	}

	/// The GitHub picture of whoever the credential acts for: the organization's for an organization token.
	var avatarURL: URL? {
		guard let login = identity?.organization ?? identity?.username else {
			return nil
		}

		return URL(string: "https://github.com/\(login).png?size=\(Int(Self.avatarSize * 3))")
	}

	/// The picture at `avatarURL`, once loaded.
	var avatar: NSImage? {
		loadedAvatar?.url == avatarURL ? loadedAvatar?.image : nil
	}

	/// Loads the picture at `avatarURL`, unless it is loaded. Failures leave it missing.
	func loadAvatar() async {
		guard let url = avatarURL, loadedAvatar?.url != url else {
			return
		}

		guard let response = try? await URLSession.shared.data(from: url), let image = NSImage(data: response.0) else {
			return
		}

		loadedAvatar = (url, image)
	}

	/// Looks up who the credential belongs to, unless that is known. Failures leave it unknown.
	func loadIdentity() async {
		guard identity == nil, let credential = tokens.state.credential else {
			return
		}

		let identity = try? await verifier.identity(of: credential.accessToken)

		// The credential may have changed while the request was under way.
		if tokens.state.credential == credential {
			self.identity = identity
		}
	}
}
