import Foundation
import Synchronization
import Testing
@testable import GlobalpingKit

private let configuration = OAuthConfiguration(clientID: "test-client", redirectURI: "io.globalping.mac:/oauth/callback")!
private let start = Date(timeIntervalSince1970: 1_800_000_000)

/// The form fields of a `application/x-www-form-urlencoded` request body.
private func form(_ request: URLRequest) -> [String: String] {
	let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
	let items = URLComponents(string: "?" + body)?.queryItems ?? []

	return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

private func json(_ name: String, status: Int = 200) throws -> StubURLProtocol.Response {
	.init(statusCode: status, headers: ["Content-Type": "application/json"], body: try Fixtures.data(name))
}

@Suite("PKCE")
struct PKCETests {
	@Test func challengeMatchesRFC7636Example() {
		let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")

		#expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
		#expect(PKCE.method == "S256")
	}

	@Test func generatedVerifiersAreRandomBase64URL() {
		let first = PKCE.generate().verifier
		let second = PKCE.generate().verifier
		let alphabet = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

		#expect(first.count == 43)
		#expect(first.unicodeScalars.allSatisfy(alphabet.contains))
		#expect(first != second)
	}
}

@Suite("OAuth")
struct OAuthTests {
	@Test func configurationNeedsAClientIDAndACustomSchemeRedirect() {
		#expect(OAuthConfiguration(clientID: "", redirectURI: "io.globalping.mac:/oauth/callback") == nil)
		#expect(OAuthConfiguration(clientID: nil, redirectURI: "io.globalping.mac:/oauth/callback") == nil)
		#expect(OAuthConfiguration(clientID: "id", redirectURI: "https://globalping.io/callback") == nil)
		#expect(OAuthConfiguration(clientID: "id", redirectURI: "") == nil)
		#expect(configuration.callbackScheme == "io.globalping.mac")
	}

	@Test func authorizationRequestCarriesPKCEAndState() throws {
		let request = AuthorizationClient(appVersion: "1.0").authorizationRequest(for: configuration)
		let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
		let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

		#expect(components.host == "auth.globalping.io")
		#expect(components.path == "/oauth/authorize")
		#expect(query == [
			"response_type": "code",
			"client_id": "test-client",
			"redirect_uri": "io.globalping.mac:/oauth/callback",
			"scope": "measurements",
			"code_challenge": request.pkce.challenge,
			"code_challenge_method": "S256",
			"state": request.state,
		])
	}

	@Test func callbackGivesTheCodeOnlyForTheSameState() throws {
		let request = AuthorizationClient(appVersion: "1.0").authorizationRequest(for: configuration)

		func callback(_ query: String) -> URL {
			URL(string: "io.globalping.mac:/oauth/callback?\(query)")!
		}

		#expect(try request.authorizationCode(from: callback("code=abc&state=\(request.state)")) == "abc")
		#expect(throws: OAuthError.invalidCallback) { try request.authorizationCode(from: callback("code=abc&state=other")) }
		#expect(throws: OAuthError.invalidCallback) { try request.authorizationCode(from: callback("code=abc")) }
		#expect(throws: OAuthError.invalidCallback) { try request.authorizationCode(from: callback("state=\(request.state)")) }
		#expect(throws: OAuthError.accessDenied) {
			try request.authorizationCode(from: callback("error=access_denied&error_description=Denied&state=\(request.state)"))
		}
		#expect(throws: OAuthError.server(code: "invalid_scope", description: "Bad")) {
			try request.authorizationCode(from: callback("error=invalid_scope&error_description=Bad&state=\(request.state)"))
		}
	}

	@Test func exchangeSendsTheVerifierWithoutASecret() async throws {
		let log = StubURLProtocol.RequestLog()
		let session = StubURLProtocol.session(log: log) { _ in try json("auth/token") }
		let client = AuthorizationClient(appVersion: "1.2.3", session: session)
		let request = client.authorizationRequest(for: configuration)

		let tokens = try await client.exchange(code: "the-code", for: request, now: start)

		#expect(tokens == OAuthTokens(
			accessToken: "x3gdlwzjm4ruaxsytlrgjmhvbbtvsddn",
			refreshToken: "pnkbpzl6xzx6mw3hgc5wjctoa7xrrgcs",
			expiresAt: start.addingTimeInterval(86399)
		))

		let sent = try #require(log.last)

		#expect(sent.httpMethod == "POST")
		#expect(sent.url?.absoluteString == "https://auth.globalping.io/oauth/token")
		#expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
		#expect(sent.value(forHTTPHeaderField: "User-Agent") == "Globalping-macOS/1.2.3")
		#expect(form(sent) == [
			"grant_type": "authorization_code",
			"client_id": "test-client",
			"code": "the-code",
			"redirect_uri": "io.globalping.mac:/oauth/callback",
			"code_verifier": request.pkce.verifier,
		])
	}

	@Test func refreshKeepsTheOldRefreshTokenOnlyWhenNoneComesBack() async throws {
		let rotating = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session { _ in try json("auth/token-refreshed") })
		let rotated = try await rotating.refresh("old-refresh", clientID: "test-client", now: start)

		#expect(rotated.refreshToken == "qe3qslo4xyv5rs2pi4kwnz7zmhcr2ajt")

		let log = StubURLProtocol.RequestLog()
		let keeping = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session(log: log) { _ in
			.init(statusCode: 200, body: Data(#"{"access_token":"new","token_type":"bearer","expires_in":60}"#.utf8))
		})
		let kept = try await keeping.refresh("old-refresh", clientID: "test-client", now: start)

		#expect(kept == OAuthTokens(accessToken: "new", refreshToken: "old-refresh", expiresAt: start.addingTimeInterval(60)))
		#expect(try form(#require(log.last)) == ["grant_type": "refresh_token", "client_id": "test-client", "refresh_token": "old-refresh"])
	}

	@Test func errorResponsesBecomeOAuthErrors() async throws {
		let client = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session { _ in try json("auth/error-invalid-grant", status: 400) })

		do {
			_ = try await client.refresh("expired", clientID: "test-client", now: start)
			Issue.record("The refresh should fail")
		} catch let error as OAuthError {
			#expect(error == .server(code: "invalid_grant", description: "Invalid grant: refresh token has expired"))
			#expect(error.isInvalidGrant)
		}

		let failing = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session { _ in .init(statusCode: 502) })

		await #expect(throws: OAuthError.unexpectedResponse(statusCode: 502)) {
			try await failing.revoke("token")
		}
	}

	@Test func revokeAndIntrospectPostTheToken() async throws {
		let log = StubURLProtocol.RequestLog()
		let client = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session(log: log) { request in
			request.url?.path() == "/oauth/token/introspect" ? try json("auth/introspection-organization") : .init(statusCode: 200)
		})

		try await client.revoke("refresh/token+1")

		#expect(log.last?.url?.path() == "/oauth/token/revoke")
		#expect(try form(#require(log.last)) == ["token": "refresh/token+1"])

		let introspection = try await client.introspect("token")

		#expect(log.last?.url?.path() == "/oauth/token/introspect")
		#expect(introspection == TokenIntrospection(active: true, scope: "measurements", username: "octocat", organization: "jsDelivr"))
		#expect(introspection.accountName == "jsDelivr (via octocat)")
	}

	@Test func introspectionShapes() throws {
		let oauth = try Fixtures.decode(TokenIntrospection.self, "auth/introspection-oauth")
		let inactive = try Fixtures.decode(TokenIntrospection.self, "auth/introspection-inactive")

		#expect(oauth.clientID == "6b3b2bba-5c3f-4ee3-9e9a-1b6ab1a5f1a4")
		#expect(oauth.accountName == "octocat")
		#expect(!inactive.active)
		#expect(inactive.accountName == nil)
	}
}

/// A credential storage whose reads fail, like a keychain the user denied access to.
private struct FailingStorage: CredentialStorage {
	func load() throws -> Credential? {
		throw KeychainError(status: -128)
	}

	func save(_ credential: Credential) throws {}

	func delete() throws {}
}

/// A clock the test moves by hand.
private final class TestClock: Sendable {
	private let date = Mutex(start)

	var now: Date {
		date.withLock { $0 }
	}

	func advance(by interval: TimeInterval) {
		date.withLock { $0 += interval }
	}
}

@Suite("Token store")
@MainActor
struct TokenStoreTests {
	private let fresh = OAuthTokens(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: start.addingTimeInterval(86400))

	private func store(
		_ credential: Credential?,
		storage: InMemoryCredentialStorage? = nil,
		clock: TestClock = TestClock(),
		log: StubURLProtocol.RequestLog = StubURLProtocol.RequestLog(),
		handler: @escaping StubURLProtocol.Handler = { _ in .init(statusCode: 500) }
	) -> TokenStore {
		let authorization = AuthorizationClient(appVersion: "1.0", session: StubURLProtocol.session(log: log, handler: handler))

		return TokenStore(storage: storage ?? InMemoryCredentialStorage(credential), authorization: authorization, clientID: "test-client") {
			clock.now
		}
	}

	@Test func loadsTheStoredCredential() async throws {
		#expect(store(nil).state == .signedOut)
		#expect(try await store(nil).accessToken() == nil)
		#expect(store(.apiToken("dash")).state == .signedIn(.apiToken("dash")))
		#expect(try await store(.apiToken("dash")).accessToken() == "dash")

		let failed = TokenStore(storage: FailingStorage(), authorization: AuthorizationClient(appVersion: "1.0"), clientID: nil)

		#expect(failed.state == .signedOut)
		#expect(failed.loadFailure as? KeychainError == KeychainError(status: -128))
	}

	@Test func usesAnAccessTokenUntilShortlyBeforeItExpires() async throws {
		let clock = TestClock()
		let log = StubURLProtocol.RequestLog()
		let storage = InMemoryCredentialStorage(.oauth(fresh))
		let tokens = store(nil, storage: storage, clock: clock, log: log) { _ in try json("auth/token-refreshed") }

		#expect(try await tokens.accessToken() == "access-1")

		clock.advance(by: 86400 - TokenStore.refreshMargin - 1)
		#expect(try await tokens.accessToken() == "access-1")
		#expect(log.requests.isEmpty)

		clock.advance(by: 1)

		let refreshed = OAuthTokens(
			accessToken: "kd5vfl2sqr7xtyrwhpfk5ugk43oiwmoj",
			refreshToken: "qe3qslo4xyv5rs2pi4kwnz7zmhcr2ajt",
			expiresAt: clock.now.addingTimeInterval(86399)
		)

		#expect(try await tokens.accessToken() == refreshed.accessToken)
		#expect(tokens.state == .signedIn(.oauth(refreshed)))
		#expect(storage.stored == .oauth(refreshed))
		#expect(log.requests.count == 1)
		#expect(try form(#require(log.last))["refresh_token"] == "refresh-1")
	}

	@Test func concurrentRequestsShareOneRefresh() async throws {
		let clock = TestClock()
		let log = StubURLProtocol.RequestLog()
		let tokens = store(.oauth(fresh), clock: clock, log: log) { _ in try json("auth/token-refreshed") }

		clock.advance(by: 86400)

		async let first = tokens.accessToken()
		async let second = tokens.accessToken()
		async let third = tokens.accessToken()
		let results = try await [first, second, third]

		#expect(results == Array(repeating: "kd5vfl2sqr7xtyrwhpfk5ugk43oiwmoj", count: 3))
		#expect(log.requests.count == 1)
	}

	@Test func anExpiredRefreshTokenRequiresSigningInAgain() async throws {
		let clock = TestClock()
		let log = StubURLProtocol.RequestLog()
		let tokens = store(.oauth(fresh), clock: clock, log: log) { _ in try json("auth/error-invalid-grant", status: 400) }

		clock.advance(by: 15 * 86400)

		await #expect(throws: TokenStore.SignInRequired(reason: .sessionExpired)) { try await tokens.accessToken() }
		#expect(tokens.state == .signInRequired(.oauth(fresh), .sessionExpired))

		// No anonymous fallback and no further refresh attempts.
		await #expect(throws: TokenStore.SignInRequired(reason: .sessionExpired)) { try await tokens.accessToken() }
		#expect(log.requests.count == 1)
	}

	@Test func aFailedRefreshIsRetriedOnTheNextRequest() async throws {
		let clock = TestClock()
		let attempts = Mutex(0)
		let tokens = store(.oauth(fresh), clock: clock) { _ in
			let attempt = attempts.withLock { count in
				count += 1
				return count
			}

			if attempt == 1 {
				throw URLError(.notConnectedToInternet)
			}

			return try json("auth/token-refreshed")
		}

		clock.advance(by: 86400)

		await #expect(throws: URLError.self) { try await tokens.accessToken() }
		#expect(tokens.state == .signedIn(.oauth(fresh)))
		#expect(try await tokens.accessToken() == "kd5vfl2sqr7xtyrwhpfk5ugk43oiwmoj")
	}

	@Test func aTokenWithoutRefreshTokenRequiresSigningInOnceExpired() async throws {
		let clock = TestClock()
		let expiring = OAuthTokens(accessToken: "access-1", refreshToken: nil, expiresAt: start.addingTimeInterval(30))
		let tokens = store(.oauth(expiring), clock: clock)

		await #expect(throws: TokenStore.SignInRequired(reason: .sessionExpired)) { try await tokens.accessToken() }
	}

	@Test func aRejectedTokenRequiresSigningInAgain() async throws {
		let tokens = store(.apiToken("dash"))

		await tokens.accessTokenRejected("older")
		#expect(tokens.state == .signedIn(.apiToken("dash")))

		await tokens.accessTokenRejected("dash")
		#expect(tokens.state == .signInRequired(.apiToken("dash"), .rejected))
		await #expect(throws: TokenStore.SignInRequired(reason: .rejected)) { try await tokens.accessToken() }

		try tokens.signIn(.apiToken("new"))
		#expect(try await tokens.accessToken() == "new")
	}

	@Test func theClientReportsA401() async throws {
		let tokens = store(.apiToken("dash"))
		let client = GlobalpingClient(appVersion: "1.0", tokenProvider: tokens, session: StubURLProtocol.session { _ in .init(statusCode: 401) })

		await #expect(throws: GlobalpingAPIError.unauthorized) { try await client.limits() }
		#expect(tokens.state == .signInRequired(.apiToken("dash"), .rejected))

		// Later requests fail before reaching the API.
		await #expect(throws: TokenStore.SignInRequired(reason: .rejected)) { try await client.limits() }
	}

	@Test func signInStoresTheCredential() throws {
		let storage = InMemoryCredentialStorage()
		let tokens = store(nil, storage: storage)

		try tokens.signIn(.oauth(fresh))

		#expect(storage.stored == .oauth(fresh))
		#expect(tokens.state == .signedIn(.oauth(fresh)))
	}

	@Test func signingOutRevokesOAuthTokensOnly() async throws {
		let log = StubURLProtocol.RequestLog()
		let storage = InMemoryCredentialStorage(.oauth(fresh))
		let oauth = store(nil, storage: storage, log: log) { _ in .init(statusCode: 200) }

		try await oauth.signOut()

		#expect(oauth.state == .signedOut)
		#expect(storage.stored == nil)
		#expect(log.last?.url?.path() == "/oauth/token/revoke")
		#expect(try form(#require(log.last)) == ["token": "refresh-1"])

		let dashboardLog = StubURLProtocol.RequestLog()
		let dashboardStorage = InMemoryCredentialStorage(.apiToken("dash"))
		let dashboard = store(nil, storage: dashboardStorage, log: dashboardLog)

		try await dashboard.signOut()

		#expect(dashboard.state == .signedOut)
		#expect(dashboardStorage.stored == nil)
		#expect(dashboardLog.requests.isEmpty)
	}

	@Test func signingOutStillWorksWhenRevokingFails() async throws {
		let tokens = store(.oauth(fresh)) { _ in throw URLError(.notConnectedToInternet) }

		try await tokens.signOut()

		#expect(tokens.state == .signedOut)
		#expect(try await tokens.accessToken() == nil)
	}

	@Test func keychainRoundTrip() throws {
		let storage = KeychainCredentialStorage(service: "io.globalping.mac.tests.\(UUID().uuidString)")

		defer { try? storage.delete() }

		#expect(try storage.load() == nil)

		try storage.save(.apiToken("first"))
		try storage.save(.oauth(fresh))
		#expect(try storage.load() == .oauth(fresh))

		try storage.delete()
		#expect(try storage.load() == nil)
		try storage.delete()
	}
}

@Suite("Account verifier")
struct AccountVerifierTests {
	private func verifier(limits: StubURLProtocol.Response, introspection: StubURLProtocol.Response, log: StubURLProtocol.RequestLog = .init()) -> AccountVerifier {
		let session = StubURLProtocol.session(log: log) { request in
			request.url?.host() == "auth.globalping.io" ? introspection : limits
		}

		return AccountVerifier(appVersion: "1.0", authorization: AuthorizationClient(appVersion: "1.0", session: session), session: session)
	}

	@Test func acceptsAUserToken() async throws {
		let log = StubURLProtocol.RequestLog()
		let account = try await verifier(limits: json("spec/limits-authenticated"), introspection: json("auth/introspection-organization"), log: log)
			.verify(token: "dash")

		#expect(account.limits.creditsRemaining == 1000)
		#expect(account.identity?.accountName == "jsDelivr (via octocat)")
		#expect(log.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer dash")
	}

	@Test func identityIsOptional() async throws {
		let account = try await verifier(limits: json("spec/limits-authenticated"), introspection: .init(statusCode: 500)).verify(token: "dash")

		#expect(account.identity == nil)
	}

	@Test func tellsUnknownTokensFromRestrictedOnes() async throws {
		await #expect(throws: AccountVerifier.Rejection.unknownToken) {
			try await verifier(limits: .init(statusCode: 401), introspection: json("auth/introspection-inactive")).verify(token: "typo")
		}

		await #expect(throws: AccountVerifier.Rejection.expiredOrOriginRestricted) {
			try await verifier(limits: .init(statusCode: 401), introspection: json("auth/introspection-organization")).verify(token: "web-only")
		}

		await #expect(throws: AccountVerifier.Rejection.unknownToken) {
			try await verifier(limits: .init(statusCode: 401), introspection: .init(statusCode: 500)).verify(token: "unknown")
		}
	}

	@Test func rejectsATokenTheAPICountsAsAnonymous() async throws {
		await #expect(throws: AccountVerifier.Rejection.notAUserToken) {
			try await verifier(limits: json("spec/limits-anonymous"), introspection: json("auth/introspection-inactive")).verify(token: "odd")
		}
	}
}
