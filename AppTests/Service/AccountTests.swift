import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// The account's states: signed out, signed in, a credential that stopped working, and a saved sign-in the keychain
/// would not give.
@Suite("Account")
@MainActor
struct AccountTests {
	private func account(_ credential: Credential?) -> Account {
		Account(storage: InMemoryCredentialStorage(credential), oauth: nil, appVersion: "1.0.0-test")
	}

	private var oauthCredential: Credential {
		.oauth(OAuthTokens(accessToken: "access", refreshToken: "refresh", expiresAt: .distantFuture))
	}

	private func pingRequests() throws -> [MeasurementRequest] {
		try MeasurementDraft(target: "example.com", limit: 3).requests(maximumLimit: 50)
	}

	// MARK: - Signed out and signed in

	@Test("Without a credential the account is signed out, with nothing to sign out of")
	func signedOut() {
		let account = account(nil)

		#expect(account.status == .signedOut)
		#expect(!account.isSignedIn)
		#expect(account.kind == nil)
		#expect(account.signInRequired == nil)
		#expect(account.schedulesSignInProblem == nil)
		#expect(!account.canSignOut)
	}

	@Test("With a dashboard token the account is signed in with it")
	func signedInWithToken() {
		let account = account(.apiToken("token"))

		#expect(account.status == .signedIn)
		#expect(account.isSignedIn)
		#expect(account.kind == .apiToken)
		#expect(account.signInRequired == nil)
		#expect(account.schedulesSignInProblem == nil)
		#expect(account.canSignOut)
	}

	@Test("With OAuth tokens the account is signed in through the browser")
	func signedInWithOAuth() {
		let account = account(oauthCredential)

		#expect(account.status == .signedIn)
		#expect(account.kind == .oauth)
		#expect(account.schedulesSignInProblem == nil)
		#expect(account.canSignOut)
	}

	@Test("Signing out of a dashboard token leaves the account signed out")
	func signingOutOfToken() async throws {
		let storage = InMemoryCredentialStorage(.apiToken("token"))
		let account = Account(storage: storage, oauth: nil, appVersion: "1.0.0-test")

		try await account.signOut()

		#expect(account.status == .signedOut)
		#expect(!account.canSignOut)
		#expect(storage.stored == nil)
	}

	// MARK: - A saved sign-in the keychain won't give

	@Test("A saved sign-in the keychain won't give starts signed out")
	func unreadableStartsSignedOut() {
		let account = Account(storage: UnreadableCredentialStorage(), oauth: nil, appVersion: "1.0.0-test")

		#expect(account.status == .signedOut)
		#expect(!account.isSignedIn)
		#expect(account.tokens.loadFailure != nil)
	}

	@Test("A saved sign-in the keychain won't give holds the schedules")
	func unreadableHoldsSchedules() {
		let account = Account(storage: UnreadableCredentialStorage(), oauth: nil, appVersion: "1.0.0-test")

		let problem = account.schedulesSignInProblem

		#expect(problem != nil)
		#expect(problem?.isEmpty == false)
	}

	@Test("A saved sign-in the keychain won't give can be signed out of")
	func unreadableCanSignOut() {
		let account = Account(storage: UnreadableCredentialStorage(), oauth: nil, appVersion: "1.0.0-test")

		#expect(account.canSignOut)
	}

	@Test("Signing out of a sign-in the keychain won't give releases the schedules")
	func signingOutOfUnreadable() async throws {
		let account = Account(storage: UnreadableCredentialStorage(), oauth: nil, appVersion: "1.0.0-test")

		try await account.signOut()

		#expect(account.status == .signedOut)
		#expect(account.schedulesSignInProblem == nil)
		#expect(!account.canSignOut)
	}

	@Test("Measurements run without an account while the saved sign-in can't be read")
	func unreadableRunsAnonymously() async throws {
		let app = TestApp(storage: UnreadableCredentialStorage())
		app.api.enqueueCreate(.created(id: "m1"))

		_ = try await app.service.createRun(try pingRequests(), startedAt: app.clock.now)

		#expect(app.api.authorizations == [nil])
	}

	// MARK: - A credential the API rejects

	@Test("A 401 from the API turns the account to sign-in required")
	func unauthorizedRequiresSignIn() async {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.unauthorized)

		await app.service.refreshAllowance(now: app.clock.now)

		#expect(app.account.status == .signInRequired)
		#expect(app.account.signInRequired == .rejected)
		#expect(app.account.kind == .apiToken)
	}

	@Test("A 401 when creating a measurement turns the account to sign-in required")
	func unauthorizedCreateRequiresSignIn() async throws {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueCreate(.unauthorized)

		await #expect(throws: (any Error).self) {
			_ = try await app.service.createRun(try pingRequests(), startedAt: app.clock.now)
		}

		#expect(app.account.status == .signInRequired)
		#expect(app.account.signInRequired == .rejected)
	}

	@Test("A rejected credential still counts as signed in, holds the schedules and can be signed out of")
	func rejectedCredentialState() async {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.unauthorized)

		await app.service.refreshAllowance(now: app.clock.now)

		#expect(app.account.isSignedIn)
		#expect(app.account.schedulesSignInProblem != nil)
		#expect(app.account.canSignOut)
	}

	@Test("After a 401 requests fail with sign-in required instead of going out anonymously")
	func rejectedCredentialNeverFallsBackToAnonymous() async throws {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.unauthorized)
		app.api.enqueueCreate(.created(id: "m1"))

		await app.service.refreshAllowance(now: app.clock.now)

		await #expect(throws: TokenStore.SignInRequired.self) {
			_ = try await app.service.createRun(try pingRequests(), startedAt: app.clock.now)
		}

		#expect(!app.api.authorizations.contains(nil))
		#expect(app.api.createdRequests.isEmpty)
	}

	@Test("Signing out after a 401 leaves the account signed out and the schedules free")
	func signingOutAfterRejection() async throws {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.unauthorized)
		await app.service.refreshAllowance(now: app.clock.now)

		try await app.account.signOut()

		#expect(app.account.status == .signedOut)
		#expect(app.account.signInRequired == nil)
		#expect(app.account.schedulesSignInProblem == nil)
		#expect(!app.account.canSignOut)
	}

	// MARK: - Wording

	@Test("The sign-in problem is one non-empty sentence for every reason and kind", arguments: [
		(TokenStore.SignInRequired.Reason.rejected, Account.Kind?.some(.apiToken)),
		(.rejected, .some(.oauth)),
		(.rejected, nil),
		(.sessionExpired, .some(.oauth)),
		(.sessionExpired, .some(.apiToken)),
		(.sessionExpired, nil),
	])
	func signInProblemIsASentence(reason: TokenStore.SignInRequired.Reason, kind: Account.Kind?) {
		let problem = Account.signInRequiredProblem(reason, kind: kind)

		#expect(!problem.isEmpty)
		#expect(problem.hasSuffix("."))
	}

	@Test("A rejected credential and an expired session read differently")
	func signInProblemDependsOnTheReason() {
		#expect(Account.signInRequiredProblem(.rejected, kind: .oauth) != Account.signInRequiredProblem(.sessionExpired, kind: .oauth))
	}
}
