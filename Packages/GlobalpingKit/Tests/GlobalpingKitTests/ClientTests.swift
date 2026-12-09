import Foundation
import Testing
@testable import GlobalpingKit

private struct StaticToken: AccessTokenProvider {
	let token: String?

	func accessToken() async throws -> String? {
		token
	}
}

@Suite("Client")
struct ClientTests {
	@Test func createSendsBodyHeadersAndParsesRateLimit() async throws {
		let log = StubURLProtocol.RequestLog()
		let body = try Fixtures.data("spec/create-response")
		let session = StubURLProtocol.session(log: log) { _ in
			.init(
				statusCode: 202,
				headers: [
					"X-RateLimit-Limit": "500",
					"X-RateLimit-Consumed": "3",
					"X-RateLimit-Remaining": "0",
					"X-RateLimit-Reset": "1200",
					"X-Credits-Consumed": "2",
					"X-Credits-Remaining": "998",
					"X-Request-Cost": "3",
				],
				body: body
			)
		}

		let client = GlobalpingClient(appVersion: "1.2.3", tokenProvider: StaticToken(token: "secret"), session: session)
		let created = try await client.createMeasurement(MeasurementRequest(target: "cdn.jsdelivr.net", options: .ping(PingOptions())))

		#expect(created.id == "PY5fMsREMmIq45VR")
		#expect(created.probesCount == 1)
		#expect(created.rateLimit == RateLimitInfo(
			limit: 500,
			consumed: 3,
			remaining: 0,
			reset: 1200,
			creditsConsumed: 2,
			creditsRemaining: 998,
			requestCost: 3
		))

		let request = try #require(log.last)
		let requestBody = try #require(request.httpBody)
		let object = try #require(try JSONSerialization.jsonObject(with: requestBody) as? NSDictionary)

		#expect(request.httpMethod == "POST")
		#expect(request.url?.absoluteString == "https://api.globalping.io/v1/measurements")
		#expect(request.value(forHTTPHeaderField: "User-Agent") == "Globalping-macOS/1.2.3")
		#expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
		#expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
		#expect(object == ["type": "ping", "target": "cdn.jsdelivr.net"] as NSDictionary)
	}

	@Test func anonymousRequestsHaveNoAuthorization() async throws {
		let log = StubURLProtocol.RequestLog()
		let body = try Fixtures.data("spec/limits-anonymous")
		let session = StubURLProtocol.session(log: log) { _ in .init(statusCode: 200, body: body) }

		let limits = try await GlobalpingClient(appVersion: "1.0", session: session).limits()

		#expect(limits.measurementsCreate.remaining == 95)
		#expect(log.last?.url?.path() == "/v1/limits")
		#expect(log.last?.value(forHTTPHeaderField: "Authorization") == nil)
	}

	@Test func measurementReturnsSnapshotWithETagAndRawJSON() async throws {
		let log = StubURLProtocol.RequestLog()
		let body = try Fixtures.data("spec/measurement-ping")
		let session = StubURLProtocol.session(log: log) { _ in
			.init(statusCode: 200, headers: ["ETag": #"W/"e16-1""#], body: body)
		}

		let result = try await GlobalpingClient(appVersion: "1.0", session: session).measurement(id: "nzGzfAGL7sZfUs3c")

		#expect(log.last?.url?.path() == "/v1/measurements/nzGzfAGL7sZfUs3c")
		#expect(log.last?.value(forHTTPHeaderField: "If-None-Match") == nil)

		guard case .updated(let snapshot) = result else {
			Issue.record("Expected an updated snapshot")
			return
		}

		#expect(snapshot.etag == #"W/"e16-1""#)
		#expect(snapshot.rawJSON == body)
		#expect(snapshot.measurement.id == "nzGzfAGL7sZfUs3c")
	}

	@Test func measurementSendsIfNoneMatchAndHandles304() async throws {
		let log = StubURLProtocol.RequestLog()
		let session = StubURLProtocol.session(log: log) { _ in .init(statusCode: 304) }

		let result = try await GlobalpingClient(appVersion: "1.0", session: session).measurement(id: "abc", ifNoneMatch: #"W/"e16-1""#)

		#expect(log.last?.value(forHTTPHeaderField: "If-None-Match") == #"W/"e16-1""#)

		guard case .notModified = result else {
			Issue.record("Expected notModified")
			return
		}
	}

	@Test func probes() async throws {
		let body = try Fixtures.data("spec/probes")
		let session = StubURLProtocol.session { _ in .init(statusCode: 200, body: body) }

		let probes = try await GlobalpingClient(appVersion: "1.0", session: session).probes()

		#expect(probes.count == 1)
	}

	@Test func realRateLimitHeaders() throws {
		let text = String(decoding: try Fixtures.data("live/create-ping.headers", extension: "txt"), as: UTF8.self)
		let headers = Dictionary(
			text.split(whereSeparator: \.isNewline).dropFirst().compactMap { line -> (String, String)? in
				guard let colon = line.firstIndex(of: ":") else {
					return nil
				}

				return (String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
			},
			uniquingKeysWith: { first, _ in first }
		)

		let response = try #require(HTTPURLResponse(url: URL(string: "https://api.globalping.io")!, statusCode: 202, httpVersion: nil, headerFields: headers))

		#expect(RateLimitInfo(response: response) == RateLimitInfo(limit: 250, consumed: 3, remaining: 247, reset: 3600, requestCost: 3))
	}

	@Test func responseWithoutRateLimitHeaders() throws {
		let response = try #require(HTTPURLResponse(url: URL(string: "https://api.globalping.io")!, statusCode: 200, httpVersion: nil, headerFields: [:]))

		#expect(RateLimitInfo(response: response) == nil)
	}
}

@Suite("API errors")
struct APIErrorTests {
	private func error(status: Int, headers: [String: String] = [:], fixture: String?) async throws -> GlobalpingAPIError {
		let body = try fixture.map { try Fixtures.data($0) } ?? Data()
		let session = StubURLProtocol.session { _ in .init(statusCode: status, headers: headers, body: body) }
		let client = GlobalpingClient(appVersion: "1.0", session: session)

		do {
			_ = try await client.createMeasurement(MeasurementRequest(target: "example.com", options: .ping(PingOptions())))
		} catch let error as GlobalpingAPIError {
			return error
		}

		Issue.record("Expected an API error")
		throw CancellationError()
	}

	@Test func validation() async throws {
		let error = try await error(status: 400, fixture: "live/error-400-invalid-target")

		#expect(error == .validation(
			message: "Parameter validation failed.",
			params: ["target": #""target" does not match any of the allowed types"#]
		))
	}

	@Test func noProbesFound() async throws {
		let error = try await error(status: 422, fixture: "spec/error-422-no-probes")

		#expect(error == .noProbesFound(message: "No matching IPv4 probes available."))
	}

	@Test func rateLimitExceeded() async throws {
		let headers = ["X-RateLimit-Limit": "250", "X-RateLimit-Remaining": "2", "X-RateLimit-Reset": "1800", "X-Request-Cost": "10"]
		let error = try await error(status: 429, headers: headers, fixture: "spec/error-429-rate-limit")

		#expect(error == .rateLimitExceeded(
			message: "This measurement exceeds the remaining hourly rate limit for your IP address.",
			rateLimit: RateLimitInfo(limit: 250, remaining: 2, reset: 1800, requestCost: 10)
		))
	}

	@Test func insufficientCredits() async throws {
		let error = try await error(status: 429, headers: ["X-Credits-Remaining": "1"], fixture: "spec/error-429-credits")

		#expect(error == .insufficientCredits(message: "Not enough credits to run this measurement.", rateLimit: RateLimitInfo(creditsRemaining: 1)))
	}

	@Test func tooManyRequests() async throws {
		let error = try await error(status: 429, headers: ["Retry-After": "4"], fixture: "spec/error-429-get")

		#expect(error == .tooManyRequests(message: "Too many requests. Please retry in 4 seconds.", retryAfter: 4))
	}

	@Test func notFound() async throws {
		let error = try await error(status: 404, fixture: "spec/error-404")

		#expect(error == .notFound(message: "Couldn't find the requested item."))
	}

	@Test func unauthorizedWithEmptyBody() async throws {
		let error = try await error(status: 401, fixture: nil)

		#expect(error == .unauthorized)
	}

	@Test func unexpectedStatus() async throws {
		let error = try await error(status: 500, fixture: nil)

		#expect(error == .unexpected(statusCode: 500, type: nil, message: nil))
	}

	@Test func unexpected304WithoutETag() async throws {
		let session = StubURLProtocol.session { _ in .init(statusCode: 304) }

		await #expect(throws: GlobalpingAPIError.unexpected(statusCode: 304, type: nil, message: nil)) {
			try await GlobalpingClient(appVersion: "1.0", session: session).measurement(id: "abc")
		}
	}
}
