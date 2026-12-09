import Foundation

/// Polls a measurement until it is no longer in progress, following the API client guidelines:
/// it waits 500 ms after each response, sends the last `ETag`, and waits for `Retry-After` on 429. A lost connection
/// or a server error is retried a few times, waiting longer each time, since the API keeps the measurement.
public struct MeasurementPoller: Sendable {
	public typealias Sleep = @Sendable (Duration) async throws -> Void

	/// Used when a 429 response has no valid `Retry-After` header.
	static let fallbackRetryDelay = Duration.seconds(1)
	/// How often a poll that failed in a way that may pass (`GlobalpingClient.isTransient`) is retried in a row, after
	/// 1, 2 and 4 seconds.
	static let transientRetries = 3

	private let fetcher: any MeasurementFetching
	private let interval: Duration
	private let sleep: Sleep

	public init(
		fetcher: any MeasurementFetching,
		interval: Duration = .milliseconds(500),
		sleep: @escaping Sleep = { try await Task.sleep(for: $0) }
	) {
		self.fetcher = fetcher
		self.interval = interval
		self.sleep = sleep
	}

	/// Yields a snapshot each time the measurement changes and finishes after the first final one.
	/// Cancelling the consuming task stops polling. API errors other than 429, and transient failures that persist
	/// through the retries, end the stream.
	public func snapshots(of id: String) -> AsyncThrowingStream<MeasurementSnapshot, any Error> {
		let (stream, continuation) = AsyncThrowingStream.makeStream(of: MeasurementSnapshot.self)

		let task = Task {
			do {
				try await poll(id: id) { continuation.yield($0) }
				continuation.finish()
			} catch {
				continuation.finish(throwing: error)
			}
		}

		continuation.onTermination = { _ in task.cancel() }

		return stream
	}

	private func poll(id: String, yield: (MeasurementSnapshot) -> Void) async throws {
		var etag: String?
		var failures = 0

		while true {
			let result: MeasurementFetchResult

			do {
				result = try await fetcher.measurement(id: id, ifNoneMatch: etag)
				failures = 0
			} catch GlobalpingAPIError.tooManyRequests(_, let retryAfter) {
				try await sleep(retryAfter.map { .seconds($0) } ?? Self.fallbackRetryDelay)
				continue
			} catch where GlobalpingClient.isTransient(error) && failures < Self.transientRetries && !Task.isCancelled {
				try await sleep(.seconds(1 << failures))
				failures += 1
				continue
			}

			if case .updated(let snapshot) = result {
				yield(snapshot)

				if snapshot.measurement.status != .inProgress {
					return
				}

				etag = snapshot.etag
			}

			try await sleep(interval)
		}
	}
}
