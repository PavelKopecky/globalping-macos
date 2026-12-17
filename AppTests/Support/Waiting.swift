import Foundation
import Testing

/// Waits until `condition` holds, checking every few milliseconds, for work the code under test starts on its own
/// tasks. Records an issue when it does not hold within `timeout`.
@MainActor
func waitUntil(
	timeout: Duration = .seconds(5),
	_ comment: Comment? = nil,
	sourceLocation: SourceLocation = #_sourceLocation,
	_ condition: @MainActor () -> Bool
) async {
	let deadline = ContinuousClock.now.advanced(by: timeout)

	while !condition() {
		guard ContinuousClock.now < deadline else {
			Issue.record(comment ?? "Timed out waiting for the condition", sourceLocation: sourceLocation)
			return
		}

		try? await Task.sleep(for: .milliseconds(5))
	}
}
