import Foundation

/// The body of `GET /v1/limits`: limits for the signed-in user, or for the IP address when anonymous.
public struct Limits: Sendable, Hashable {
	public enum Subject: String, Decodable, Sendable {
		case ip
		case user
	}

	public struct RateLimit: Decodable, Sendable, Hashable {
		public let type: Subject
		/// Points available in the current window.
		public let limit: Int
		public let remaining: Int
		/// Seconds until the window resets.
		public let reset: Int
	}

	/// The rate limit for creating measurements; one test costs one point.
	public let measurementsCreate: RateLimit
	/// The remaining credits; present only for authenticated requests.
	public let creditsRemaining: Int?
}

extension Limits: Decodable {
	private enum CodingKeys: String, CodingKey {
		case rateLimit
		case credits
	}

	private enum RateLimitKeys: String, CodingKey {
		case measurements
	}

	private enum MeasurementsKeys: String, CodingKey {
		case create
	}

	private enum CreditsKeys: String, CodingKey {
		case remaining
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let measurements = try container
			.nestedContainer(keyedBy: RateLimitKeys.self, forKey: .rateLimit)
			.nestedContainer(keyedBy: MeasurementsKeys.self, forKey: .measurements)

		measurementsCreate = try measurements.decode(RateLimit.self, forKey: .create)

		if container.contains(.credits) {
			creditsRemaining = try container
				.nestedContainer(keyedBy: CreditsKeys.self, forKey: .credits)
				.decodeIfPresent(Int.self, forKey: .remaining)
		} else {
			creditsRemaining = nil
		}
	}
}
