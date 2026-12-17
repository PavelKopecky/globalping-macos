import AppKit
import Testing
@testable import Globalping

@Suite("Test host")
@MainActor
struct TestHostTests {
	@Test("The app hosting the tests starts without its own state")
	func hostHasNoAppDelegate() {
		#expect(!(NSApp.delegate is AppDelegate))
	}
}
