import GlobalpingKit
import SwiftUI

/// Opens the schedule editor with a result's measurement, for the result's Schedule button.
struct ScheduleRunAction {
	let perform: (MeasurementRun) -> Void

	func callAsFunction(_ run: MeasurementRun) {
		perform(run)
	}
}

extension EnvironmentValues {
	/// `nil`, outside the main window, hides the results' Schedule button.
	@Entry var scheduleRun: ScheduleRunAction?
}

extension MeasurementRun {
	/// Whether a schedule can be made from the run: once the API reported where its probes are, which a run on earlier
	/// probes only knows from its measurement.
	var canBeScheduled: Bool {
		targets.first?.measurement != nil || !locations.isEmpty
	}
}
