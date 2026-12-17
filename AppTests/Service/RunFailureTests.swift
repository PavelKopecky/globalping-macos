import Foundation
import GlobalpingKit
import Testing
@testable import Globalping

/// How the app names what went wrong with a run, and how it words it.
@Suite("Run failure")
@MainActor
struct RunFailureTests {
	// MARK: - From errors

	@Test("A validation error names the fields the API rejected, as the draft groups them")
	func validationErrorByField() {
		let params = [
			"target": "\"target\" does not match any of the allowed types",
			"locations.0.magic": "\"locations[0].magic\" is not allowed to be empty",
		]
		let failure = RunFailure(GlobalpingAPIError.validation(message: "Parameter validation failed.", params: params), accountKind: nil)
		let expected = MeasurementDraft.Field.issues(fromValidationParameters: params)

		guard case .invalidFields(let byField, let other) = failure else {
			Issue.record("Expected invalid fields, got \(failure)")
			return
		}

		#expect(Set(byField.keys) == [.target, .location])
		#expect(byField == expected.byField)
		#expect(other == expected.other)
	}

	@Test("No probes found means no probe matches the locations")
	func noProbes() {
		let failure = RunFailure(GlobalpingAPIError.noProbesFound(message: "No suitable probes supporting IPv4 were found."), accountKind: nil)

		guard case .noProbes(let message) = failure else {
			Issue.record("Expected no probes, got \(failure)")
			return
		}

		#expect(!message.isEmpty)
	}

	@Test("The hourly limit carries the tests left and when they come back")
	func rateLimited() {
		let error = GlobalpingAPIError.rateLimitExceeded(
			message: "API rate limit exceeded.",
			rateLimit: RateLimitInfo(limit: 250, remaining: 2, reset: 600)
		)

		guard case .rateLimited(let remaining, let resetsIn) = RunFailure(error, accountKind: nil) else {
			Issue.record("Expected the hourly limit")
			return
		}

		#expect(remaining == 2)
		#expect(resetsIn != nil)
	}

	@Test("The hourly limit without headers knows neither the tests left nor the reset")
	func rateLimitedWithoutHeaders() {
		let failure = RunFailure(GlobalpingAPIError.rateLimitExceeded(message: "API rate limit exceeded.", rateLimit: nil), accountKind: nil)

		#expect(failure == .rateLimited(remaining: nil, resetsIn: nil))
	}

	@Test("Insufficient credits carry the tests and credits left")
	func insufficientCredits() {
		let error = GlobalpingAPIError.insufficientCredits(
			message: "You do not have enough credits to run this measurement.",
			rateLimit: RateLimitInfo(limit: 500, remaining: 0, reset: 1200, creditsRemaining: 3)
		)

		guard case .insufficientCredits(let remaining, let credits, let resetsIn) = RunFailure(error, accountKind: .apiToken) else {
			Issue.record("Expected insufficient credits")
			return
		}

		#expect(remaining == 0)
		#expect(credits == 3)
		#expect(resetsIn != nil)
	}

	@Test("A 401 means the credential was rejected, worded for how the account signed in", arguments: [
		Account.Kind?.some(.apiToken), .some(.oauth), nil,
	])
	func unauthorized(kind: Account.Kind?) {
		#expect(RunFailure(GlobalpingAPIError.unauthorized, accountKind: kind) == .signInRequired(.rejected, kind: kind))
	}

	@Test("Sign-in required from the token store keeps its reason and the account's kind")
	func signInRequiredFromTokenStore() async throws {
		let app = TestApp(credential: .apiToken("token"))
		app.api.enqueueLimits(.unauthorized)
		await app.service.refreshAllowance(now: app.clock.now)
		let requests = try MeasurementDraft(target: "example.com").requests(maximumLimit: 50)

		do {
			_ = try await app.service.createRun(requests, startedAt: app.clock.now)
			Issue.record("Expected the run to fail")
		} catch {
			#expect(error is TokenStore.SignInRequired)
			#expect(RunFailure(error, accountKind: .apiToken) == .signInRequired(.rejected, kind: .apiToken))
		}
	}

	@Test("Not found means the measurement expired or does not exist")
	func notFound() {
		#expect(RunFailure(GlobalpingAPIError.notFound(message: "Couldn't find the requested measurement."), accountKind: nil) == .notFound)
	}

	@Test("A 5xx answer is a server error with its status", arguments: [500, 502, 503, 504])
	func serverError(status: Int) {
		let error = GlobalpingAPIError.unexpected(statusCode: status, type: "api_error", message: "Service unavailable.")

		#expect(RunFailure(error, accountKind: nil) == .serverError(statusCode: status))
	}

	@Test("Another error status is unexpected")
	func otherStatusIsUnexpected() {
		let failure = RunFailure(GlobalpingAPIError.unexpected(statusCode: 418, type: "teapot", message: "I'm a teapot."), accountKind: nil)

		guard case .unexpected = failure else {
			Issue.record("Expected an unexpected failure, got \(failure)")
			return
		}
	}

	@Test("A request that did not reach the API is a connection failure", arguments: [
		URLError.Code.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotFindHost,
	])
	func connection(code: URLError.Code) {
		guard case .connection(let message) = RunFailure(URLError(code), accountKind: nil) else {
			Issue.record("Expected a connection failure")
			return
		}

		#expect(!message.isEmpty)
	}

	@Test("A draft issue names its field")
	func draftIssue() {
		let issue = MeasurementDraft.Issue(field: .limit, message: "Choose 1 to 50 probes.")

		#expect(RunFailure(issue, accountKind: nil) == .invalidFields([.limit: "Choose 1 to 50 probes."], other: []))
	}

	@Test("The draft's own issue for an empty target names the target field")
	func emptyTargetIssue() {
		do {
			_ = try MeasurementDraft(target: "  ").requests(maximumLimit: 50)
			Issue.record("Expected the draft to be refused")
		} catch {
			guard case .invalidFields(let byField, _) = RunFailure(error, accountKind: nil) else {
				Issue.record("Expected invalid fields")
				return
			}

			#expect(byField[.target] != nil)
		}
	}

	@Test("Any other error is unexpected")
	func otherErrorIsUnexpected() {
		struct Strange: Error {}

		guard case .unexpected = RunFailure(Strange(), accountKind: nil) else {
			Issue.record("Expected an unexpected failure")
			return
		}
	}

	// MARK: - Field messages

	@Test("Invalid fields give their messages by field")
	func fieldMessagesOfInvalidFields() {
		let failure = RunFailure.invalidFields([.target: "Enter a target.", .limit: "Too many."], other: ["Something else."])

		#expect(failure.fieldMessages == [.target: "Enter a target.", .limit: "Too many."])
	}

	@Test("No probes is the location field's message")
	func fieldMessagesOfNoProbes() {
		#expect(RunFailure.noProbes(message: "No probes in Atlantis.").fieldMessages == [.location: "No probes in Atlantis."])
	}

	@Test("Failures away from the fields give no field messages", arguments: [
		RunFailure.rateLimited(remaining: 0, resetsIn: 10),
		.insufficientCredits(remaining: 0, credits: 0, resetsIn: 10),
		.signInRequired(.rejected, kind: .apiToken),
		.notFound,
		.connection(message: "The Internet connection appears to be offline."),
		.serverError(statusCode: 503),
		.unexpected(message: "Something odd."),
	])
	func noFieldMessages(failure: RunFailure) {
		#expect(failure.fieldMessages.isEmpty)
	}

	// MARK: - Form announcement

	@Test("The form reads out its first field's message after the field's name")
	func formAnnouncementOfFirstField() throws {
		let announcement = RunFailure.invalidFields([.limit: "Too many.", .target: "Required."], other: []).formAnnouncement
		let message = try #require(announcement.range(of: "Required"))
		let name = try #require(announcement.range(of: "target", options: .caseInsensitive))

		#expect(name.upperBound <= message.lowerBound)
		#expect(!announcement.contains("Too many"))
	}

	@Test("The form takes the first field in the order the draft lists them")
	func formAnnouncementFollowsFieldOrder() throws {
		let fields: [MeasurementDraft.Field: String] = [.headers: "Bad header.", .port: "Bad port.", .packets: "Bad packets."]
		let announcement = RunFailure.invalidFields(fields, other: []).formAnnouncement

		#expect(announcement.contains("Bad packets"))
		#expect(!announcement.contains("Bad port"))
		#expect(!announcement.contains("Bad header"))
	}

	@Test("No probes reads out the location field's message after its name")
	func formAnnouncementOfNoProbes() throws {
		let announcement = RunFailure.noProbes(message: "No probes in Atlantis.").formAnnouncement
		let message = try #require(announcement.range(of: "No probes in Atlantis"))
		let name = try #require(announcement.range(of: "location", options: .caseInsensitive))

		#expect(name.upperBound <= message.lowerBound)
	}

	@Test("A failure without fields reads out its banner")
	func formAnnouncementOfBanner() throws {
		let failure = RunFailure.rateLimited(remaining: 0, resetsIn: 12)
		let banner = try #require(FailureBanner.Content(failure))

		#expect(failure.formAnnouncement.contains(banner.title))
	}

	@Test("A field's message comes before the banner beside the fields")
	func formAnnouncementOfFieldAndBanner() throws {
		let failure = RunFailure.invalidFields([.target: "Required."], other: ["Something else is wrong."])
		let announcement = failure.formAnnouncement
		let field = try #require(announcement.range(of: "Required"))
		let other = try #require(announcement.range(of: "Something else is wrong"))

		#expect(field.upperBound <= other.lowerBound)
	}

	// MARK: - Sentences

	@Test("Every failure words itself in sentences that end with a full stop", arguments: [
		RunFailure.rateLimited(remaining: 0, resetsIn: 10),
		.insufficientCredits(remaining: 0, credits: 0, resetsIn: 10),
		.signInRequired(.rejected, kind: .apiToken),
		.signInRequired(.sessionExpired, kind: .oauth),
		.notFound,
		.connection(message: "The Internet connection appears to be offline."),
		.connection(message: "Could not connect to the server"),
		.serverError(statusCode: 503),
		.unexpected(message: "Something odd"),
		.noProbes(message: "No suitable probes supporting IPv4 were found."),
		.invalidFields([.target: "Required"], other: []),
	])
	func sentencesEndWithAFullStop(failure: RunFailure) {
		let text = failure.sentences(after: nil)

		#expect(!text.isEmpty)
		#expect(text.hasSuffix("."))
		#expect(!text.contains(".."))
	}

	@Test("A title given leads the sentences, with a full stop of its own")
	func sentencesAfterTitle() {
		let text = RunFailure.serverError(statusCode: 503).sentences(after: RunFailure.comparisonTitle)

		#expect(text.hasPrefix(RunFailure.comparisonTitle + ". "))
		#expect(text.hasSuffix("."))
	}

	@Test("The hourly limit reads as its banner words it")
	func sentencesOfHourlyLimit() {
		#expect(RunFailure.rateLimited(remaining: 0, resetsIn: 10).sentences(after: nil).hasPrefix("Hourly limit reached."))
	}

	@Test("The sentences say what the standalone banner says", arguments: [
		RunFailure.rateLimited(remaining: 0, resetsIn: 10),
		.notFound,
		.serverError(statusCode: 503),
		.signInRequired(.rejected, kind: .apiToken),
	])
	func sentencesMatchTheBanner(failure: RunFailure) {
		let banner = FailureBanner.Content(standalone: failure)
		let title = banner.title.hasSuffix(".") ? String(banner.title.dropLast()) : banner.title

		#expect(failure.sentences(after: nil).contains(title))
	}

	// MARK: - Banners

	@Test("A failure that only concerns fields has no banner beside them")
	func noBannerForFields() {
		#expect(FailureBanner.Content(RunFailure.invalidFields([.target: "Required."], other: [])) == nil)
		#expect(FailureBanner.Content(RunFailure.noProbes(message: "No probes in Atlantis.")) == nil)
	}

	@Test("A failure away from the fields has a banner beside them")
	func bannerForOtherFailures() {
		#expect(FailureBanner.Content(RunFailure.rateLimited(remaining: 0, resetsIn: 10)) != nil)
		#expect(FailureBanner.Content(RunFailure.serverError(statusCode: 503)) != nil)
		#expect(FailureBanner.Content(RunFailure.notFound) != nil)
	}

	@Test("A standalone banner spells out field messages and missing probes")
	func standaloneBannerSpellsOutFields() {
		let fields = FailureBanner.Content(standalone: .invalidFields([.target: "Required."], other: []))
		let probes = FailureBanner.Content(standalone: .noProbes(message: "No probes in Atlantis."))

		#expect(fields.spokenText.contains("Required"))
		#expect(probes.spokenText.contains("No probes in Atlantis"))
	}

	@Test("A failure of part of a run leads with that part's title")
	func partOfARunLeadsWithItsTitle() {
		let banner = FailureBanner.Content(RunFailure.comparisonTitle, standalone: .serverError(statusCode: 503))

		#expect(banner.title == RunFailure.comparisonTitle)
	}

	@Test("Finishing says plainly when the API no longer has the results, unlike a lost connection")
	func finishingNotFound() {
		let gone = FailureBanner.Content(finishing: .notFound)
		let offline = FailureBanner.Content(finishing: .connection(message: "The Internet connection appears to be offline."))

		#expect(!gone.spokenText.isEmpty)
		#expect(gone.spokenText != offline.spokenText)
	}
}
