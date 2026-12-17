import Foundation
import Observation

/// The signed-in credential: it keeps it in storage, gives the API client its token, refreshes OAuth access tokens
/// shortly before they expire, and notices when the API or globalping-auth stops accepting it. It never falls back to
/// anonymous requests on its own: a credential that stopped working fails every request with `SignInRequired` until
/// the user signs in again or signs out.
@MainActor
@Observable
public final class TokenStore: AccessTokenProvider {
	public enum State: Sendable, Hashable {
		case signedOut
		case signedIn(Credential)
		/// The credential stopped working. Requests fail with `SignInRequired` until the user signs in or out.
		case signInRequired(Credential, SignInRequired.Reason)

		/// The credential, working or not.
		public var credential: Credential? {
			switch self {
				case .signedOut: nil
				case .signedIn(let credential), .signInRequired(let credential, _): credential
			}
		}
	}

	/// The error requests fail with while the credential does not work.
	public struct SignInRequired: Error, Sendable, Hashable {
		public enum Reason: Sendable, Hashable {
			/// The API answered 401: the token is invalid, expired, revoked or limited to other origins.
			case rejected
			/// The refresh token expired (after 14 days) or was revoked.
			case sessionExpired
		}

		public let reason: Reason
	}

	/// An access token is refreshed when it has less than this left, so it does not expire on the way.
	public static let refreshMargin: TimeInterval = 60

	public private(set) var state: State
	/// Why the stored credential could not be read at launch, until the user signs in or out; the store starts signed
	/// out meanwhile.
	public private(set) var loadFailure: (any Error)?

	@ObservationIgnored private let storage: any CredentialStorage
	@ObservationIgnored private let authorization: AuthorizationClient
	/// The OAuth client refresh requests are made for; `nil` when the app has no client ID.
	@ObservationIgnored private let clientID: String?
	@ObservationIgnored private let now: @Sendable () -> Date
	/// The refresh in progress, shared by every request that needs it: the server accepts each refresh token once.
	@ObservationIgnored private var refresh: (id: UUID, task: Task<OAuthTokens, any Error>)?

	/// The refresh was overtaken by signing in or out; the caller asks for a token again.
	private struct Superseded: Error {}

	public init(
		storage: any CredentialStorage,
		authorization: AuthorizationClient,
		clientID: String?,
		now: @escaping @Sendable () -> Date = { Date() }
	) {
		self.storage = storage
		self.authorization = authorization
		self.clientID = clientID
		self.now = now

		do {
			state = try storage.load().map(State.signedIn) ?? .signedOut
		} catch {
			state = .signedOut
			loadFailure = error
		}
	}

	public func accessToken() async throws -> String? {
		switch state {
			case .signedOut:
				return nil
			case .signInRequired(_, let reason):
				throw SignInRequired(reason: reason)
			case .signedIn(.apiToken(let token)):
				return token
			case .signedIn(.oauth(let tokens)):
				guard tokens.expiresAt.timeIntervalSince(now()) <= Self.refreshMargin else {
					return tokens.accessToken
				}

				do {
					return try await refreshed(tokens).accessToken
				} catch is Superseded {
					return try await accessToken()
				}
		}
	}

	/// The API rejected a token. Only the current one counts: a request may still have been under way with a token
	/// that a refresh has replaced since.
	public func accessTokenRejected(_ token: String) async {
		guard case .signedIn(let credential) = state, credential.accessToken == token else {
			return
		}

		state = .signInRequired(credential, .rejected)
	}

	/// Stores a credential the caller has checked and uses it from now on.
	public func signIn(_ credential: Credential) throws {
		try storage.save(credential)
		refresh = nil
		loadFailure = nil
		state = .signedIn(credential)
	}

	/// Forgets the credential and, for OAuth, revokes it. Requests are anonymous from now on, as the user chose.
	///
	/// - Throws: When the credential could not be removed from storage; it is forgotten for this launch anyway.
	public func signOut() async throws {
		let credential = state.credential

		refresh = nil
		loadFailure = nil
		state = .signedOut

		let deletion = Result { try storage.delete() }

		if case .oauth(let tokens) = credential {
			// Revoking the refresh token revokes its access token too. If it fails, the tokens expire on their own;
			// the user is signed out here either way.
			try? await authorization.revoke(tokens.refreshToken ?? tokens.accessToken)
		}

		try deletion.get()
	}

	/// The refreshed tokens, from the refresh in progress or a new one.
	private func refreshed(_ tokens: OAuthTokens) async throws -> OAuthTokens {
		if let refresh {
			return try await refresh.task.value
		}

		guard let refreshToken = tokens.refreshToken, let clientID else {
			state = .signInRequired(.oauth(tokens), .sessionExpired)
			throw SignInRequired(reason: .sessionExpired)
		}

		let id = UUID()
		let task = Task { [authorization, now] in
			defer {
				if refresh?.id == id {
					refresh = nil
				}
			}

			let fresh: OAuthTokens

			do {
				fresh = try await authorization.refresh(refreshToken, clientID: clientID, now: now())
			} catch let error as OAuthError where error.isInvalidGrant {
				guard refresh?.id == id else {
					throw Superseded()
				}

				state = .signInRequired(.oauth(tokens), .sessionExpired)
				throw SignInRequired(reason: .sessionExpired)
			}

			guard refresh?.id == id else {
				throw Superseded()
			}

			// The old tokens are revoked now, so the new ones are used even if they cannot be stored; the next
			// launch then finds the revoked ones and asks to sign in again.
			try? storage.save(.oauth(fresh))
			state = .signedIn(.oauth(fresh))

			return fresh
		}

		refresh = (id, task)

		return try await task.value
	}
}
