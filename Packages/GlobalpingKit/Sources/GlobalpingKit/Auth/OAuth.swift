import Foundation

/// This app's registration with globalping-auth: a public client (no secret) that signs in with the authorization
/// code flow, PKCE and a custom-scheme redirect.
public struct OAuthConfiguration: Sendable, Hashable {
	/// The only scope globalping-auth offers.
	public static let scope = "measurements"

	public let clientID: String
	/// A private-use scheme URI (RFC 8252 §7.1), such as `io.globalping.mac:/oauth/callback`, registered for the
	/// client exactly as written.
	public let redirectURI: URL

	/// The scheme the web authentication session waits for.
	public var callbackScheme: String {
		redirectURI.scheme!
	}

	/// Reads the build configuration. Returns `nil` while the client is not registered (an empty ID), and for a
	/// redirect that is not a custom-scheme URI, which the web authentication session could not catch.
	public init?(clientID: String?, redirectURI: String?) {
		guard
			let clientID, !clientID.isEmpty,
			let redirectURI, let url = URL(string: redirectURI),
			let scheme = url.scheme, !["http", "https"].contains(scheme.lowercased())
		else {
			return nil
		}

		self.clientID = clientID
		self.redirectURI = url
	}
}

/// One sign-in attempt: the URL to open, and the PKCE verifier and state to check the redirect against.
public struct AuthorizationRequest: Sendable, Hashable {
	public let url: URL
	public let pkce: PKCE
	public let state: String
	let configuration: OAuthConfiguration

	/// The authorization code the redirect carries.
	///
	/// - Throws: `OAuthError.accessDenied` when the user declined, `OAuthError.server` for other errors the server
	///   sent back, and `OAuthError.invalidCallback` for a redirect without a code or with another request's state.
	public func authorizationCode(from callback: URL) throws(OAuthError) -> String {
		let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []

		func value(_ name: String) -> String? {
			items.first { $0.name == name }?.value
		}

		// The server always echoes the state it was sent, errors included.
		guard value("state") == state else {
			throw .invalidCallback
		}

		if let error = value("error") {
			throw error == "access_denied" ? .accessDenied : .server(code: error, description: value("error_description"))
		}

		guard let code = value("code"), !code.isEmpty else {
			throw .invalidCallback
		}

		return code
	}
}

/// Access and refresh tokens from globalping-auth. Access tokens last 24 hours, refresh tokens 14 days; each refresh
/// replaces both.
public struct OAuthTokens: Codable, Sendable, Hashable {
	public var accessToken: String
	public var refreshToken: String?
	public var expiresAt: Date

	public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
		self.accessToken = accessToken
		self.refreshToken = refreshToken
		self.expiresAt = expiresAt
	}
}

/// What globalping-auth knows about a token (RFC 7662). It answers for dashboard tokens and OAuth tokens alike,
/// without client authentication, but does not check expiry: `active` only means the token exists.
public struct TokenIntrospection: Decodable, Sendable, Hashable {
	public let active: Bool
	public let scope: String?
	/// The OAuth client the token was issued to; absent for dashboard tokens.
	public let clientID: String?
	/// The owner's GitHub username.
	public let username: String?
	/// The organization the token acts for; absent for a personal token.
	public let organization: String?

	public init(active: Bool, scope: String? = nil, clientID: String? = nil, username: String? = nil, organization: String? = nil) {
		self.active = active
		self.scope = scope
		self.clientID = clientID
		self.username = username
		self.organization = organization
	}

	private enum CodingKeys: String, CodingKey {
		case active
		case scope
		case clientID = "client_id"
		case username
		case organization
	}

	/// Who the token acts for, as the CLI writes it: the username, or `org (via username)`.
	public var accountName: String? {
		switch (organization, username) {
			case (let organization?, let username?): "\(organization) (via \(username))"
			case (let organization?, nil): organization
			case (nil, let username): username
		}
	}
}

public enum OAuthError: Error, Sendable, Hashable {
	/// An OAuth error response, such as `invalid_grant` for a refresh token that expired or was revoked.
	case server(code: String, description: String?)
	/// The user declined on the approval page.
	case accessDenied
	/// The redirect had no code, or the state of another request.
	case invalidCallback
	/// A response that is neither a success nor an OAuth error.
	case unexpectedResponse(statusCode: Int)

	/// The grant can no longer be used, so only signing in again helps.
	public var isInvalidGrant: Bool {
		if case .server("invalid_grant", _) = self {
			return true
		}

		return false
	}
}

/// A client for globalping-auth's OAuth endpoints.
public struct AuthorizationClient: Sendable {
	public static let defaultBaseURL = URL(string: "https://auth.globalping.io")!

	public let baseURL: URL
	private let userAgent: String
	private let session: URLSession

	public init(appVersion: String, baseURL: URL = AuthorizationClient.defaultBaseURL, session: URLSession = .globalping) {
		self.baseURL = baseURL
		self.userAgent = GlobalpingClient.userAgent(appVersion: appVersion)
		self.session = session
	}

	/// A new authorization request with a fresh PKCE pair and state.
	public func authorizationRequest(for configuration: OAuthConfiguration) -> AuthorizationRequest {
		let pkce = PKCE.generate()
		let state = PKCE.randomURLSafeString(byteCount: 16)
		var components = URLComponents(url: baseURL.appending(path: "oauth/authorize"), resolvingAgainstBaseURL: false)!

		components.queryItems = [
			URLQueryItem(name: "response_type", value: "code"),
			URLQueryItem(name: "client_id", value: configuration.clientID),
			URLQueryItem(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
			URLQueryItem(name: "scope", value: OAuthConfiguration.scope),
			URLQueryItem(name: "code_challenge", value: pkce.challenge),
			URLQueryItem(name: "code_challenge_method", value: PKCE.method),
			URLQueryItem(name: "state", value: state),
		]

		return AuthorizationRequest(url: components.url!, pkce: pkce, state: state, configuration: configuration)
	}

	/// `POST /oauth/token` with the `authorization_code` grant. The verifier stands in for a client secret.
	public func exchange(code: String, for request: AuthorizationRequest, now: Date) async throws -> OAuthTokens {
		try await token(form: [
			"grant_type": "authorization_code",
			"client_id": request.configuration.clientID,
			"code": code,
			"redirect_uri": request.configuration.redirectURI.absoluteString,
			"code_verifier": request.pkce.verifier,
		], keeping: nil, now: now)
	}

	/// `POST /oauth/token` with the `refresh_token` grant, which needs no client authentication. The server revokes
	/// the old refresh token and its access token.
	public func refresh(_ refreshToken: String, clientID: String, now: Date) async throws -> OAuthTokens {
		try await token(form: [
			"grant_type": "refresh_token",
			"client_id": clientID,
			"refresh_token": refreshToken,
		], keeping: refreshToken, now: now)
	}

	/// `POST /oauth/token/revoke`: revokes a token and the tokens issued with it, so revoking the refresh token signs
	/// the access token out too.
	public func revoke(_ token: String) async throws {
		let (data, response) = try await post("oauth/token/revoke", form: ["token": token])

		guard response.statusCode == 200 else {
			throw Self.error(response: response, body: data)
		}
	}

	/// `POST /oauth/token/introspect`.
	public func introspect(_ token: String) async throws -> TokenIntrospection {
		let (data, response) = try await post("oauth/token/introspect", form: ["token": token])

		guard response.statusCode == 200 else {
			throw Self.error(response: response, body: data)
		}

		return try JSONDecoder().decode(TokenIntrospection.self, from: data)
	}

	private struct TokenResponse: Decodable {
		let accessToken: String
		let tokenType: String
		let expiresIn: Int
		let refreshToken: String?

		private enum CodingKeys: String, CodingKey {
			case accessToken = "access_token"
			case tokenType = "token_type"
			case expiresIn = "expires_in"
			case refreshToken = "refresh_token"
		}
	}

	/// - Parameter refreshToken: Kept when the response brings no new refresh token.
	private func token(form: [String: String], keeping refreshToken: String?, now: Date) async throws -> OAuthTokens {
		let (data, response) = try await post("oauth/token", form: form)

		guard response.statusCode == 200 else {
			throw Self.error(response: response, body: data)
		}

		let body = try JSONDecoder().decode(TokenResponse.self, from: data)

		guard body.tokenType.caseInsensitiveCompare("Bearer") == .orderedSame else {
			throw OAuthError.unexpectedResponse(statusCode: response.statusCode)
		}

		return OAuthTokens(
			accessToken: body.accessToken,
			refreshToken: body.refreshToken ?? refreshToken,
			expiresAt: now.addingTimeInterval(TimeInterval(body.expiresIn))
		)
	}

	private func post(_ path: String, form: [String: String]) async throws -> (Data, HTTPURLResponse) {
		var request = URLRequest(url: baseURL.appending(path: path))
		request.httpMethod = "POST"
		request.cachePolicy = .reloadIgnoringLocalCacheData
		request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		request.httpBody = Data(Self.formEncoded(form).utf8)

		let (data, response) = try await session.data(for: request)

		guard let httpResponse = response as? HTTPURLResponse else {
			throw URLError(.badServerResponse)
		}

		return (data, httpResponse)
	}

	/// `application/x-www-form-urlencoded`, in a stable order.
	static func formEncoded(_ form: [String: String]) -> String {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")

		return form.sorted { $0.key < $1.key }
			.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }
			.joined(separator: "&")
	}

	private struct ErrorBody: Decodable {
		let error: String
		let errorDescription: String?

		private enum CodingKeys: String, CodingKey {
			case error
			case errorDescription = "error_description"
		}
	}

	private static func error(response: HTTPURLResponse, body: Data) -> OAuthError {
		guard let detail = try? JSONDecoder().decode(ErrorBody.self, from: body) else {
			return .unexpectedResponse(statusCode: response.statusCode)
		}

		return .server(code: detail.error, description: detail.errorDescription)
	}
}
