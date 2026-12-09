import Foundation

/// An error response from the Globalping API.
public enum GlobalpingAPIError: Error, Sendable, Hashable {
	/// 400 `validation_error`. `params` maps request fields, such as `target` or `locations.0.magic`, to messages.
	case validation(message: String, params: [String: String])
	/// 422 `no_probes_found`: no probes match the requested locations.
	case noProbesFound(message: String)
	/// 429 `rate_limit_exceeded`: the request exceeds the hourly limit.
	case rateLimitExceeded(message: String, rateLimit: RateLimitInfo?)
	/// 429 `insufficient_credits`: the free limit is used up and there are not enough credits.
	case insufficientCredits(message: String, rateLimit: RateLimitInfo?)
	/// 429 `too_many_requests`: a measurement was polled too often. Retry after `retryAfter` seconds.
	case tooManyRequests(message: String, retryAfter: Int?)
	/// 404 `not_found`: the measurement does not exist or has expired.
	case notFound(message: String)
	/// 401: the access token is malformed, expired or revoked.
	case unauthorized
	/// Any other error response.
	case unexpected(statusCode: Int, type: String?, message: String?)
}

extension GlobalpingAPIError {
	/// A 5xx answer: the API is down or overloaded, and the same request may work a little later.
	public var isServerError: Bool {
		if case .unexpected(let statusCode, _, _) = self {
			return Self.isServerError(statusCode: statusCode)
		}

		return false
	}

	public static func isServerError(statusCode: Int) -> Bool {
		(500 ..< 600).contains(statusCode)
	}

	/// Whether the answer to a request on the probes of an earlier measurement (`MeasurementLocations.previousMeasurement`)
	/// means that measurement has expired, and its probes with it: the API answers "not found", or as often "no probes
	/// found".
	public static func isExpiredProbeSource(_ error: any Error) -> Bool {
		switch error {
			case GlobalpingAPIError.notFound, GlobalpingAPIError.noProbesFound: true
			default: false
		}
	}

	/// The rate limit headers of a rejected measurement, which report the allowance left.
	public var rateLimit: RateLimitInfo? {
		switch self {
			case .rateLimitExceeded(_, let rateLimit), .insufficientCredits(_, let rateLimit): rateLimit
			default: nil
		}
	}
}

/// The JSON error body shared by all API error responses.
struct APIErrorBody: Decodable {
	struct Detail: Decodable {
		let type: String
		let message: String
		let params: [String: String]?
	}

	let error: Detail
}

extension GlobalpingAPIError {
	init(response: HTTPURLResponse, body: Data) {
		let detail = try? JSONDecoder().decode(APIErrorBody.self, from: body).error
		let message = detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)

		switch (response.statusCode, detail?.type) {
			case (400, "validation_error"):
				self = .validation(message: message, params: detail?.params ?? [:])
			case (401, _):
				self = .unauthorized
			case (404, _):
				self = .notFound(message: message)
			case (422, "no_probes_found"):
				self = .noProbesFound(message: message)
			case (429, "rate_limit_exceeded"):
				self = .rateLimitExceeded(message: message, rateLimit: RateLimitInfo(response: response))
			case (429, "insufficient_credits"):
				self = .insufficientCredits(message: message, rateLimit: RateLimitInfo(response: response))
			case (429, "too_many_requests"):
				let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
				self = .tooManyRequests(message: message, retryAfter: retryAfter)
			default:
				self = .unexpected(statusCode: response.statusCode, type: detail?.type, message: detail?.message)
		}
	}
}
