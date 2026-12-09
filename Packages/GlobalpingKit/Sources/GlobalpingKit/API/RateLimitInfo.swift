import Foundation

/// Rate limit and credit headers returned when creating a measurement.
public struct RateLimitInfo: Sendable, Hashable {
	/// `X-RateLimit-Limit`: points available in the current window.
	public let limit: Int?
	/// `X-RateLimit-Consumed`: points consumed by this request.
	public let consumed: Int?
	/// `X-RateLimit-Remaining`: points left in the current window.
	public let remaining: Int?
	/// `X-RateLimit-Reset`: seconds until the window resets.
	public let reset: Int?
	/// `X-Credits-Consumed`: credits spent after the free limit ran out (authenticated only).
	public let creditsConsumed: Int?
	/// `X-Credits-Remaining`: approximate remaining credits (authenticated only).
	public let creditsRemaining: Int?
	/// `X-Request-Cost`: points or credits the request required.
	public let requestCost: Int?

	public init(
		limit: Int? = nil,
		consumed: Int? = nil,
		remaining: Int? = nil,
		reset: Int? = nil,
		creditsConsumed: Int? = nil,
		creditsRemaining: Int? = nil,
		requestCost: Int? = nil
	) {
		self.limit = limit
		self.consumed = consumed
		self.remaining = remaining
		self.reset = reset
		self.creditsConsumed = creditsConsumed
		self.creditsRemaining = creditsRemaining
		self.requestCost = requestCost
	}

	/// Reads the headers of a response, or returns `nil` when it carries none of them.
	/// A header whose value is not an integer is treated as absent.
	public init?(response: HTTPURLResponse) {
		func value(_ name: String) -> Int? {
			response.value(forHTTPHeaderField: name).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
		}

		self.init(
			limit: value("X-RateLimit-Limit"),
			consumed: value("X-RateLimit-Consumed"),
			remaining: value("X-RateLimit-Remaining"),
			reset: value("X-RateLimit-Reset"),
			creditsConsumed: value("X-Credits-Consumed"),
			creditsRemaining: value("X-Credits-Remaining"),
			requestCost: value("X-Request-Cost")
		)

		if self == RateLimitInfo() {
			return nil
		}
	}
}
