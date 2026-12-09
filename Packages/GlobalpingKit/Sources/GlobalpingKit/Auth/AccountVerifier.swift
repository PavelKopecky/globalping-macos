import Foundation

/// Checks a token before the app signs in with it: `GET /v1/limits` must treat it as a user's, and globalping-auth's
/// introspection says whose it is.
public struct AccountVerifier: Sendable {
	/// Why the API would not accept the token.
	public enum Rejection: Error, Sendable, Hashable {
		/// Neither the API nor globalping-auth knows the token: mistyped, or deleted on the dashboard.
		case unknownToken
		/// globalping-auth knows the token but the API refuses it: it expired, or it lists allowed origins, which
		/// only browsers send.
		case expiredOrOriginRestricted
		/// The API accepted the token but counted the request as anonymous.
		case notAUserToken
	}

	/// The account a token signs in to.
	public struct Account: Sendable, Hashable {
		public let limits: Limits
		/// Who the token belongs to, when globalping-auth could say.
		public let identity: TokenIntrospection?

		public init(limits: Limits, identity: TokenIntrospection?) {
			self.limits = limits
			self.identity = identity
		}
	}

	private let appVersion: String
	private let apiBaseURL: URL
	private let authorization: AuthorizationClient
	private let session: URLSession

	public init(
		appVersion: String,
		apiBaseURL: URL = GlobalpingClient.defaultBaseURL,
		authorization: AuthorizationClient,
		session: URLSession = .globalping
	) {
		self.appVersion = appVersion
		self.apiBaseURL = apiBaseURL
		self.authorization = authorization
		self.session = session
	}

	/// - Throws: `Rejection`, or the error of a request that failed for another reason.
	public func verify(token: String) async throws -> Account {
		let client = GlobalpingClient(appVersion: appVersion, tokenProvider: FixedToken(token: token), baseURL: apiBaseURL, session: session)
		let limits: Limits

		do {
			limits = try await client.limits()
		} catch GlobalpingAPIError.unauthorized {
			// The API answers 401 alike for unknown, expired and origin-restricted tokens; introspection tells the
			// first apart, as it does not check expiry or origins.
			let introspection = try? await authorization.introspect(token)
			throw introspection?.active == true ? Rejection.expiredOrOriginRestricted : Rejection.unknownToken
		}

		guard limits.measurementsCreate.type == .user else {
			throw Rejection.notAUserToken
		}

		let identity = try? await authorization.introspect(token)

		return Account(limits: limits, identity: identity?.active == true ? identity : nil)
	}

	/// Who a token belongs to, or `nil` when globalping-auth does not know it.
	public func identity(of token: String) async throws -> TokenIntrospection? {
		let introspection = try await authorization.introspect(token)

		return introspection.active ? introspection : nil
	}
}

private struct FixedToken: AccessTokenProvider {
	let token: String

	func accessToken() async throws -> String? {
		token
	}
}
