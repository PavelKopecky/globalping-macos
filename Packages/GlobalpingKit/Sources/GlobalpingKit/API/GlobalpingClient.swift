import Foundation

/// Supplies the Bearer token for API requests, or `nil` to send them anonymously.
public protocol AccessTokenProvider: Sendable {
	func accessToken() async throws -> String?

	/// Called when the API answered 401 to a request sent with `token`: it is invalid, expired or revoked.
	func accessTokenRejected(_ token: String) async
}

extension AccessTokenProvider {
	public func accessTokenRejected(_ token: String) async {}
}

/// A newly created measurement and the rate limit state after creating it.
public struct CreatedMeasurement: Sendable, Hashable {
	public let id: String
	public let probesCount: Int
	public let rateLimit: RateLimitInfo?
}

/// A decoded measurement together with the response it was decoded from. Two snapshots are equal when their bodies
/// are: the measurement is decoded from it, and the `ETag` only steers polling.
public struct MeasurementSnapshot: Sendable, Equatable {
	public let measurement: MeasurementResponse
	/// The response body exactly as received, for local history.
	public let rawJSON: Data
	/// The `ETag` to send as `If-None-Match` on the next poll.
	public let etag: String?

	/// Decodes a measurement response body, such as one kept in local history.
	public init(rawJSON: Data, etag: String? = nil) throws {
		self.measurement = try JSONDecoder.globalping().decode(MeasurementResponse.self, from: rawJSON)
		self.rawJSON = rawJSON
		self.etag = etag
	}

	public static func == (lhs: MeasurementSnapshot, rhs: MeasurementSnapshot) -> Bool {
		lhs.rawJSON == rhs.rawJSON
	}
}

public enum MeasurementFetchResult: Sendable {
	/// The measurement has not changed since the given `ETag`.
	case notModified
	case updated(MeasurementSnapshot)
}

public protocol MeasurementFetching: Sendable {
	func measurement(id: String, ifNoneMatch etag: String?) async throws -> MeasurementFetchResult
}

/// A client for the Globalping REST API.
public struct GlobalpingClient: MeasurementFetching {
	public static let defaultBaseURL = URL(string: "https://api.globalping.io")!

	public let baseURL: URL
	public let userAgent: String
	private let tokenProvider: (any AccessTokenProvider)?
	private let session: URLSession

	/// - Parameter appVersion: Sent as `User-Agent: Globalping-macOS/<appVersion>`.
	public init(
		appVersion: String,
		tokenProvider: (any AccessTokenProvider)? = nil,
		baseURL: URL = GlobalpingClient.defaultBaseURL,
		session: URLSession = .globalping
	) {
		self.baseURL = baseURL
		self.userAgent = Self.userAgent(appVersion: appVersion)
		self.tokenProvider = tokenProvider
		self.session = session
	}

	/// Whether the same request may work a little later: the connection failed on the way, or the API answered with
	/// a server error. Creating a measurement is not retried on its own, as it may have been created after all.
	public static func isTransient(_ error: any Error) -> Bool {
		switch error {
			case let error as URLError: error.code != .cancelled
			case let error as GlobalpingAPIError: error.isServerError
			default: false
		}
	}

	/// `Globalping-macOS/<appVersion>`, for every Globalping service the app calls.
	static func userAgent(appVersion: String) -> String {
		"Globalping-macOS/\(appVersion)"
	}

	/// `POST /v1/measurements`
	public func createMeasurement(_ request: MeasurementRequest) async throws -> CreatedMeasurement {
		var urlRequest = try await makeRequest(path: "v1/measurements")
		urlRequest.httpMethod = "POST"
		urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
		urlRequest.httpBody = try JSONEncoder().encode(request)

		let (data, response) = try await send(urlRequest)

		guard response.statusCode == 202 else {
			throw GlobalpingAPIError(response: response, body: data)
		}

		let body = try JSONDecoder.globalping().decode(CreateMeasurementResponse.self, from: data)

		return CreatedMeasurement(id: body.id, probesCount: body.probesCount, rateLimit: RateLimitInfo(response: response))
	}

	/// `GET /v1/measurements/:id`. Pass the last snapshot's `ETag` to get `.notModified` when nothing changed.
	public func measurement(id: String, ifNoneMatch etag: String? = nil) async throws -> MeasurementFetchResult {
		var urlRequest = try await makeRequest(path: "v1/measurements/\(id)")
		urlRequest.setValue(etag, forHTTPHeaderField: "If-None-Match")

		let (data, response) = try await send(urlRequest)

		switch response.statusCode {
			case 200:
				return .updated(try MeasurementSnapshot(rawJSON: data, etag: response.value(forHTTPHeaderField: "ETag")))
			case 304 where etag != nil:
				return .notModified
			default:
				throw GlobalpingAPIError(response: response, body: data)
		}
	}

	/// `GET /v1/probes`: all probes currently online.
	public func probes() async throws -> [Probe] {
		try await get([Probe].self, path: "v1/probes")
	}

	/// `GET /v1/limits`: the limits of the signed-in user, or of this IP address when anonymous.
	public func limits() async throws -> Limits {
		try await get(Limits.self, path: "v1/limits")
	}

	private func get<T: Decodable>(_ type: T.Type, path: String) async throws -> T {
		let (data, response) = try await send(try await makeRequest(path: path))

		guard response.statusCode == 200 else {
			throw GlobalpingAPIError(response: response, body: data)
		}

		return try JSONDecoder.globalping().decode(type, from: data)
	}

	private static let bearerPrefix = "Bearer "

	private func makeRequest(path: String) async throws -> URLRequest {
		var request = URLRequest(url: baseURL.appending(path: path))
		// Conditional requests are managed explicitly with ETags, so a URL cache must not answer them, even with a
		// session other than `URLSession.globalping`, which has none.
		request.cachePolicy = .reloadIgnoringLocalCacheData
		request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
		request.setValue("application/json", forHTTPHeaderField: "Accept")

		if let token = try await tokenProvider?.accessToken() {
			request.setValue(Self.bearerPrefix + token, forHTTPHeaderField: "Authorization")
		}

		return request
	}

	private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
		let (data, response) = try await session.data(for: request)

		guard let httpResponse = response as? HTTPURLResponse else {
			throw URLError(.badServerResponse)
		}

		if httpResponse.statusCode == 401, let tokenProvider, let token = request.value(forHTTPHeaderField: "Authorization")?.dropFirst(Self.bearerPrefix.count) {
			await tokenProvider.accessTokenRejected(String(token))
		}

		return (data, httpResponse)
	}
}
