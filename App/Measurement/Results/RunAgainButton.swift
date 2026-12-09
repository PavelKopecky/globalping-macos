import SwiftUI

/// Runs a recorded measurement again, either way its dropdown offers: from the same locations, on probes selected
/// anew, or on the very probes it ran on. With `isIconOnly` it is the small icon at the end of a list row.
struct RunAgainButton: View {
	/// `nil` when the run's locations are not known.
	let onRunFromSameLocations: (() -> Void)?
	/// `nil` when the run has no measurement to take the probes from.
	let onRunOnSameProbes: (() -> Void)?
	var isIconOnly = false

	@State private var isOpen = false

	var body: some View {
		Group {
			if isIconOnly {
				Button("Run Again", systemImage: "arrow.clockwise") {
					isOpen.toggle()
				}
				.gpGhostButtonStyle(iconOnly: true)
				.controlSize(.small)
			} else {
				Button {
					isOpen.toggle()
				} label: {
					HStack(spacing: Spacing.small) {
						Label("Run Again", systemImage: "arrow.clockwise")

						Image(systemName: "chevron.down")
							.font(.system(size: 9, weight: .semibold))
							.accessibilityHidden(true)
					}
				}
				.gpSecondaryButtonStyle()
			}
		}
		.disabled(onRunFromSameLocations == nil && onRunOnSameProbes == nil)
		.help("Run the same measurement again")
		.gpDropdown(isPresented: $isOpen, edge: .trailing) {
			DropdownMenu(entries: [
				.action("From the Same Locations", systemImage: "arrow.clockwise", isEnabled: onRunFromSameLocations != nil) {
					onRunFromSameLocations?()
				},
				.action("On the Same Probes", systemImage: "arrow.triangle.2.circlepath", isEnabled: onRunOnSameProbes != nil) {
					onRunOnSameProbes?()
				},
			])
		}
	}
}

extension RunAgainButton {
	/// The button of a recorded run, which offers each way the run can be run again.
	init(record: MeasurementRecord, isIconOnly: Bool = false, onRunAgain: @escaping (_ onSameProbes: Bool) -> Void) {
		self.init(
			onRunFromSameLocations: record.canRerunFromSameLocations ? { onRunAgain(false) } : nil,
			onRunOnSameProbes: record.measurementIDs.isEmpty ? nil : { onRunAgain(true) },
			isIconOnly: isIconOnly
		)
	}
}
