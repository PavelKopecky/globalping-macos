import Foundation
import GlobalpingKit

/// Why a measurement could not be started, or a started run could not be followed to its end, in the terms the app
/// shows it.
enum RunFailure: Error, Equatable {
	/// The draft or the API rejected fields; messages by field, plus messages without a field.
	case invalidFields([MeasurementDraft.Field: String], other: [String])
	/// No probe matches the locations.
	case noProbes(message: String)
	/// The hourly limit of an anonymous user is used up.
	case rateLimited(remaining: Int?, resetsIn: Int?)
	/// The hourly limit of a signed-in user is used up, and the credits do not cover the rest.
	case insufficientCredits(remaining: Int?, credits: Int?, resetsIn: Int?)
	/// The account's credential stopped working; `kind` is how the account signed in.
	case signInRequired(TokenStore.SignInRequired.Reason, kind: Account.Kind?)
	/// The measurement expired or does not exist, for example when reusing the probes of an old one.
	case notFound
	/// The request did not reach the API, or its answer was unusable.
	case connection(message: String)
	/// The API answered with a 5xx status: it is down or overloaded.
	case serverError(statusCode: Int)
	case unexpected(message: String)

	/// - Parameter accountKind: How the account signed in, for wording a credential that stopped working.
	init(_ error: any Error, accountKind: Account.Kind?) {
		switch error {
			case let issue as MeasurementDraft.Issue:
				self = .invalidFields([issue.field: issue.message], other: [])
			case GlobalpingAPIError.validation(let message, let params):
				let (byField, other) = MeasurementDraft.Field.issues(fromValidationParameters: params)
				self = .invalidFields(byField, other: byField.isEmpty && other.isEmpty ? [message] : other)
			case GlobalpingAPIError.noProbesFound(let message):
				self = .noProbes(message: message)
			case GlobalpingAPIError.rateLimitExceeded(_, let rateLimit):
				self = .rateLimited(remaining: rateLimit?.remaining, resetsIn: rateLimit?.reset)
			case GlobalpingAPIError.insufficientCredits(_, let rateLimit):
				self = .insufficientCredits(remaining: rateLimit?.remaining, credits: rateLimit?.creditsRemaining, resetsIn: rateLimit?.reset)
			case GlobalpingAPIError.unauthorized:
				self = .signInRequired(.rejected, kind: accountKind)
			case let error as TokenStore.SignInRequired:
				self = .signInRequired(error.reason, kind: accountKind)
			case let error as OAuthError:
				// Renewing the sign-in failed for a reason other than its expiry; the next request tries again.
				self = .unexpected(message: "Globalping couldn’t renew your sign-in. \(error.message)")
			case GlobalpingAPIError.notFound:
				self = .notFound
			case GlobalpingAPIError.unexpected(let statusCode, _, _) where GlobalpingAPIError.isServerError(statusCode: statusCode):
				self = .serverError(statusCode: statusCode)
			case GlobalpingAPIError.unexpected(let statusCode, _, let message):
				self = .unexpected(message: message ?? HTTPURLResponse.localizedString(forStatusCode: statusCode))
			case let error as GlobalpingAPIError:
				self = .unexpected(message: String(describing: error))
			case let error as URLError:
				self = .connection(message: error.localizedDescription)
			case is DecodingError:
				self = .unexpected(message: "The API sent a response this version of Globalping cannot read.")
			default:
				self = .unexpected(message: error.localizedDescription)
		}
	}

	/// Messages for fields of the composer; no probe matching the locations is the location field's.
	var fieldMessages: [MeasurementDraft.Field: String] {
		switch self {
			case .invalidFields(let byField, _): byField
			case .noProbes(let message): [.location: message]
			default: [:]
		}
	}

	/// The titles of a run's failures after it started, which lead the failure's own wording.
	static let comparisonTitle = "Couldn’t compare the second target"
	static let pollingTitle = "Results stopped updating"
	static let finishingTitle = "Couldn’t get the remaining results"

	/// The failure in a sentence or two, as its banner words it, after `title` when given: `Hourly limit reached. This
	/// hour’s tests…`. For places without a banner, such as a schedule's last failure.
	func sentences(after title: String?) -> String {
		let content = FailureBanner.Content(standalone: self)

		return Self.sentences([title, content.title, content.message])
	}

	/// What a form reads out when the failure comes up: the message of its first field with one, after the field's
	/// name, and the banner beside the fields, if any.
	var formAnnouncement: String {
		let messages = fieldMessages
		let firstField = MeasurementDraft.Field.allCases.lazy
			.compactMap { field in messages[field].map { FieldMessage.spokenText($0, of: field.title) } }
			.first

		return Self.sentences([firstField, FailureBanner.Content(self)?.spokenText])
	}

	/// The parts given, each ending with a full stop.
	private static func sentences(_ parts: [String?]) -> String {
		parts.compactMap(\.self).map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
	}
}

/// How each failure reads: the banner beside the composer's fields, and the one away from them, which the other
/// wordings build on.
extension FailureBanner.Content {
	/// The banner for a failure, or `nil` when the failure only concerns fields, which show it themselves.
	init?(_ failure: RunFailure) {
		switch failure {
			case .invalidFields(_, let other):
				guard !other.isEmpty else {
					return nil
				}

				self.init(title: "The API rejected the measurement", message: other.joined(separator: " "), systemImage: "exclamationmark.triangle.fill")
			case .noProbes:
				return nil
			case .rateLimited(let remaining, let resetsIn):
				let left = remaining.map { $0 > 0 ? "Only \($0.formatted()) tests are left this hour." : "This hour’s tests are used up." } ?? "This hour’s tests are used up."

				self.init(
					title: "Hourly limit reached",
					message: left + Self.wait(resetsIn) + " Sign in to run \(GlobalpingService.signedInHourlyTests) tests an hour and use credits.",
					systemImage: "hourglass"
				)
			case .insufficientCredits(let remaining, let credits, let resetsIn):
				let hourly = remaining.map { $0 > 0 ? "Only \($0.formatted()) tests are left this hour" : "This hour’s tests are used up" } ?? "This hour’s tests are used up"
				let paid = switch credits {
					case nil: "and your credits don’t cover the rest."
					case 0?: "and you have no credits."
					case let credits?: "and your \(credits.formatted()) credits don’t cover the rest."
				}

				self.init(
					title: "Not enough credits",
					message: "\(hourly), \(paid)\(Self.wait(resetsIn)) Use fewer probes, or earn credits by hosting a probe or sponsoring Globalping.",
					systemImage: "creditcard"
				)
			case .signInRequired(let reason, let kind):
				self.init(
					title: "Sign in again",
					message: Account.signInRequiredProblem(reason, kind: kind) + " Sign in again on the Account screen, or sign out there to measure without an account.",
					systemImage: "person.crop.circle.badge.exclamationmark"
				)
			case .notFound:
				self.init(title: "Those probes are no longer available", message: "The measurement whose probes you wanted to reuse has expired. Run a new measurement instead.", systemImage: "clock.badge.xmark")
			case .connection(let message):
				self.init(title: "Can’t reach Globalping", message: message, systemImage: "wifi.exclamationmark")
			case .serverError(let statusCode):
				self.init(
					title: "Globalping is having problems",
					message: "The API answered with an error (\(statusCode)). Try again in a few minutes; status.globalping.io shows ongoing incidents.",
					systemImage: "exclamationmark.icloud"
				)
			case .unexpected(let message):
				self.init(title: "Something went wrong", message: message, systemImage: "exclamationmark.triangle.fill")
		}
	}

	/// The banner for a failure away from the composer's fields, such as a comparison target that could not run:
	/// field messages and missing probes are spelled out here too.
	init(standalone failure: RunFailure) {
		switch failure {
			case .invalidFields(let byField, let other):
				let messages = MeasurementDraft.Field.allCases.compactMap { byField[$0] } + other
				self.init(title: "The API rejected the measurement", message: messages.joined(separator: " "), systemImage: "exclamationmark.triangle.fill")
			case .noProbes(let message):
				self.init(title: "No matching probes", message: message, systemImage: "mappin.slash")
			default:
				self.init(failure)!
		}
	}

	/// A failure of part of a run under `title`, such as the comparison target's, its own title leading the message.
	init(_ title: String, standalone failure: RunFailure) {
		let content = Self(standalone: failure)

		self.init(title: title, message: content.spokenText, systemImage: content.systemImage)
	}

	/// The banner for a run that ended early whose remaining results could not be fetched, saying plainly when the API
	/// no longer has them.
	init(finishing failure: RunFailure) {
		if failure == .notFound {
			self.init(
				title: "These results are no longer available",
				message: "Globalping keeps results for a limited time, and the rest of this measurement has expired. The results saved here stay as they are.",
				systemImage: "clock.badge.xmark"
			)
		} else {
			self.init(RunFailure.finishingTitle, standalone: failure)
		}
	}

	/// When more of the hourly tests are available.
	private static func wait(_ resetsIn: Int?) -> String {
		resetsIn.map { " More tests are available in \(GlobalpingService.Allowance.resetMinutes(in: TimeInterval($0))) min." } ?? ""
	}
}
