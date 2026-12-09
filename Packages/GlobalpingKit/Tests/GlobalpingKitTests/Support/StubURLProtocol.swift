import Foundation
import Synchronization

/// Serves canned responses to a `URLSession` made by `StubURLProtocol.session(handler:)`.
/// Each session gets its own handler, so tests can run in parallel.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
	struct Response: Sendable {
		var statusCode: Int
		var headers: [String: String] = [:]
		var body = Data()
	}

	typealias Handler = @Sendable (URLRequest) throws -> Response

	private static let sessionHeader = "X-Stub-Session"
	private static let handlers = Mutex<[String: Handler]>([:])

	/// The requests a stub session received, for assertions after the call under test.
	final class RequestLog: Sendable {
		private let storage = Mutex<[URLRequest]>([])

		var requests: [URLRequest] {
			storage.withLock { $0 }
		}

		var last: URLRequest? {
			requests.last
		}

		fileprivate func append(_ request: URLRequest) {
			storage.withLock { $0.append(request) }
		}
	}

	static func session(log: RequestLog = RequestLog(), handler: @escaping Handler) -> URLSession {
		let id = UUID().uuidString
		handlers.withLock {
			$0[id] = { request in
				log.append(request)

				return try handler(request)
			}
		}

		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [StubURLProtocol.self]
		configuration.httpAdditionalHeaders = [sessionHeader: id]

		return URLSession(configuration: configuration)
	}

	override class func canInit(with request: URLRequest) -> Bool {
		true
	}

	override class func canonicalRequest(for request: URLRequest) -> URLRequest {
		request
	}

	override func startLoading() {
		let id = request.value(forHTTPHeaderField: Self.sessionHeader) ?? ""

		guard let handler = Self.handlers.withLock({ $0[id] }) else {
			client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
			return
		}

		do {
			var request = request
			request.httpBody = request.httpBody ?? request.httpBodyStream.map(Self.readAll)

			let stub = try handler(request)
			let response = HTTPURLResponse(url: request.url!, statusCode: stub.statusCode, httpVersion: "HTTP/1.1", headerFields: stub.headers)!

			client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
			client?.urlProtocol(self, didLoad: stub.body)
			client?.urlProtocolDidFinishLoading(self)
		} catch {
			client?.urlProtocol(self, didFailWithError: error)
		}
	}

	override func stopLoading() {}

	private static func readAll(_ stream: InputStream) -> Data {
		var data = Data()
		var buffer = [UInt8](repeating: 0, count: 4096)
		stream.open()

		while stream.hasBytesAvailable {
			let count = stream.read(&buffer, maxLength: buffer.count)

			if count <= 0 {
				break
			}

			data.append(buffer, count: count)
		}

		stream.close()

		return data
	}
}
