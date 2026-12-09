import Foundation
import GlobalpingKit

/// The quick measure's type, location and probe count as last run, kept between launches. The target starts empty.
enum QuickMeasureDefaults {
	/// A quick look needs few probes.
	static let limit = 3

	private static let typeKey = "quickMeasure.type"
	private static let locationKey = "quickMeasure.location"
	private static let limitKey = "quickMeasure.limit"

	/// The draft to start from: the last run's choices, or ping from anywhere ("World") on a few probes.
	static func draft() -> MeasurementDraft {
		let defaults = UserDefaults.standard

		return MeasurementDraft(
			type: defaults.string(forKey: typeKey).flatMap(MeasurementType.init(rawValue:)) ?? .ping,
			location: defaults.string(forKey: locationKey) ?? "",
			limit: defaults.object(forKey: limitKey) as? Int ?? limit
		)
	}

	static func remember(_ draft: MeasurementDraft) {
		let defaults = UserDefaults.standard

		defaults.set(draft.type.rawValue, forKey: typeKey)
		defaults.set(draft.location, forKey: locationKey)
		defaults.set(draft.limit, forKey: limitKey)
	}
}
