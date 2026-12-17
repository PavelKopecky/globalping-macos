import Foundation
import GlobalpingKit
import Synchronization

/// The Globalping API as the tests script it, served through `StubURLProtocol`: replies to creating measurements in
/// the order they are queued, each measurement's polls (the last reply repeats), the probe list and the limits.
/// Everything it was asked is kept for assertions.
final class FakeAPI: Sendable {
	/// Holds a reply back until the test opens it, for acting while a request is in flight.
	final class Gate: Sendable {
		private let semaphore = DispatchSemaphore(value: 0)

		func open() {
			semaphore.signal()
		}

		fileprivate func wait() {
			semaphore.wait()
		}
	}

	/// One answer of the API.
	indirect enum Reply: Sendable {
		case response(StubURLProtocol.Response)
		/// The request did not reach the API.
		case failure(URLError.Code)
		/// `reply`, once `gate` opens.
		case held(Gate, Reply)

		/// A `202 Accepted` measurement.
		static func created(id: String, probesCount: Int = 1, headers: [String: String] = [:]) -> Reply {
			.response(StubURLProtocol.Response(
				statusCode: 202,
				headers: headers.merging(["Content-Type": "application/json"]) { first, _ in first },
				body: Data(#"{"id":"\#(id)","probesCount":\#(probesCount)}"#.utf8)
			))
		}

		/// An API error body, as the spec's `error` object.
		static func error(
			status: Int,
			type: String,
			message: String = "Error.",
			params: [String: String]? = nil,
			headers: [String: String] = [:]
		) -> Reply {
			var detail: [String: Any] = ["type": type, "message": message]
			detail["params"] = params

			return .response(StubURLProtocol.Response(
				statusCode: status,
				headers: headers.merging(["Content-Type": "application/json"]) { first, _ in first },
				body: try! JSONSerialization.data(withJSONObject: ["error": detail])
			))
		}

		/// 404 `not_found`: the measurement does not exist or expired.
		static let notFound = error(status: 404, type: "not_found", message: "Couldn't find the requested measurement.")

		/// 422 `no_probes_found`.
		static let noProbes = error(status: 422, type: "no_probes_found", message: "No suitable probes supporting IPv4 were found.")

		/// 429 `rate_limit_exceeded`, with the allowance left.
		static func rateLimited(remaining: Int = 0, reset: Int = 600) -> Reply {
			error(status: 429, type: "rate_limit_exceeded", message: "API rate limit exceeded.", headers: [
				"X-RateLimit-Limit": "250",
				"X-RateLimit-Remaining": "\(remaining)",
				"X-RateLimit-Reset": "\(reset)",
			])
		}

		/// 429 `insufficient_credits`.
		static func insufficientCredits(remaining: Int = 0, credits: Int = 0, reset: Int = 600) -> Reply {
			error(status: 429, type: "insufficient_credits", message: "You do not have enough credits to run this measurement.", headers: [
				"X-RateLimit-Limit": "500",
				"X-RateLimit-Remaining": "\(remaining)",
				"X-RateLimit-Reset": "\(reset)",
				"X-Credits-Remaining": "\(credits)",
			])
		}

		/// 400 `validation_error` for the given parameters.
		static func validation(_ params: [String: String]) -> Reply {
			error(status: 400, type: "validation_error", message: "Parameter validation failed.", params: params)
		}

		/// A server error.
		static func serverError(_ status: Int = 503) -> Reply {
			error(status: status, type: "api_error", message: "Service unavailable.")
		}

		/// 401 with an empty body, as the API answers a rejected token.
		static let unauthorized = Reply.response(StubURLProtocol.Response(statusCode: 401))

		/// A measurement body, as the measurement's `GET` returns it.
		static func measurement(_ json: Data, etag: String? = nil) -> Reply {
			var headers = ["Content-Type": "application/json"]
			headers["ETag"] = etag

			return .response(StubURLProtocol.Response(statusCode: 200, headers: headers, body: json))
		}

		/// A JSON body with status 200, such as the probe list or the limits.
		static func json(_ body: Data, headers: [String: String] = [:]) -> Reply {
			.response(StubURLProtocol.Response(
				statusCode: 200,
				headers: headers.merging(["Content-Type": "application/json"]) { first, _ in first },
				body: body
			))
		}
	}

	private struct State {
		var creates: [Reply] = []
		var polls: [String: [Reply]] = [:]
		var probes: [Reply] = []
		var limits: [Reply] = []
		var created: [MeasurementRequest] = []
		var polled: [String] = []
		var probeFetches = 0
		var limitFetches = 0
		var authorizations: [String?] = []
	}

	/// The state, shared with the URL protocol's threads.
	private final class Box: Sendable {
		let state = Mutex(State())
	}

	private let box = Box()
	let log = StubURLProtocol.RequestLog()
	let session: URLSession

	init() {
		let box = box

		session = StubURLProtocol.session(log: log) { request in
			try Self.reply(to: request, box: box)
		}
	}

	// MARK: - Scripting

	/// Queues answers to the next `POST /v1/measurements`, in order.
	func enqueueCreate(_ replies: Reply...) {
		box.state.withLock { $0.creates.append(contentsOf: replies) }
	}

	/// Queues the answers to polls of measurement `id`; the last one repeats.
	func enqueuePolls(_ id: String, _ replies: Reply...) {
		box.state.withLock { $0.polls[id, default: []].append(contentsOf: replies) }
	}

	/// Queues answers to `GET /v1/probes`; the last one repeats.
	func enqueueProbes(_ replies: Reply...) {
		box.state.withLock { $0.probes.append(contentsOf: replies) }
	}

	/// Queues answers to `GET /v1/limits`; the last one repeats.
	func enqueueLimits(_ replies: Reply...) {
		box.state.withLock { $0.limits.append(contentsOf: replies) }
	}

	// MARK: - What it was asked

	/// The bodies of every `POST /v1/measurements`, decoded, in order.
	var createdRequests: [MeasurementRequest] {
		box.state.withLock { $0.created }
	}

	/// The measurement IDs polled, in order, once per request.
	var polledIDs: [String] {
		box.state.withLock { $0.polled }
	}

	var probeFetches: Int {
		box.state.withLock { $0.probeFetches }
	}

	var limitFetches: Int {
		box.state.withLock { $0.limitFetches }
	}

	/// The `Authorization` header of every request, in order.
	var authorizations: [String?] {
		box.state.withLock { $0.authorizations }
	}

	/// Creation replies queued but not used yet.
	var pendingCreates: Int {
		box.state.withLock { $0.creates.count }
	}

	// MARK: - Serving

	private static func reply(to request: URLRequest, box: Box) throws -> StubURLProtocol.Response {
		let path = request.url?.path ?? ""
		let method = request.httpMethod ?? "GET"

		let reply: Reply? = box.state.withLock { state in
			state.authorizations.append(request.value(forHTTPHeaderField: "Authorization"))

			if method == "POST", path == "/v1/measurements" {
				if let body = request.httpBody, let decoded = try? JSONDecoder().decode(MeasurementRequest.self, from: body) {
					state.created.append(decoded)
				}

				return state.creates.isEmpty ? nil : state.creates.removeFirst()
			}

			if method == "GET", path.hasPrefix("/v1/measurements/") {
				let id = String(path.dropFirst("/v1/measurements/".count))
				state.polled.append(id)

				return next(&state.polls[id, default: []])
			}

			if method == "GET", path == "/v1/probes" {
				state.probeFetches += 1

				return next(&state.probes)
			}

			if method == "GET", path == "/v1/limits" {
				state.limitFetches += 1

				return next(&state.limits)
			}

			return nil
		}

		return try resolve(reply)
	}

	private static func resolve(_ reply: Reply?) throws -> StubURLProtocol.Response {
		switch reply {
			case .response(let response):
				return response
			case .failure(let code):
				throw URLError(code)
			case .held(let gate, let reply):
				gate.wait()

				return try resolve(reply)
			case nil:
				// Nothing scripted: the API does not know it.
				guard case .response(let response) = Reply.notFound else {
					fatalError()
				}

				return response
		}
	}

	/// The first queued reply, which stays when it is the last.
	private static func next(_ replies: inout [Reply]) -> Reply? {
		replies.count > 1 ? replies.removeFirst() : replies.first
	}
}
