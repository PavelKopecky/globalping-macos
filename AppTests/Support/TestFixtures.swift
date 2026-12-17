import Foundation
import GlobalpingKit

/// The API responses GlobalpingKit's tests use (`Packages/GlobalpingKit/Tests/GlobalpingKitTests/Fixtures`), copied
/// into this bundle: `spec/` from the API spec, `live/` from api.globalping.io.
enum TestFixtures {
	private final class BundleToken {}

	static func data(_ name: String, extension fileExtension: String = "json") throws -> Data {
		let url = Bundle(for: BundleToken.self).resourceURL!
			.appending(path: "Fixtures")
			.appending(path: "\(name).\(fileExtension)")

		return try Data(contentsOf: url)
	}

	static func snapshot(_ name: String) throws -> MeasurementSnapshot {
		try MeasurementSnapshot(rawJSON: data(name))
	}
}
