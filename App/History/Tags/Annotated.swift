import Foundation
import SwiftData

/// What the user can tag and write a note on: a recorded run or a schedule.
protocol Annotated: PersistentModel {
	var tags: [String] { get set }
	var notes: String { get set }

	/// Brings what is derived from the tags and the note in step with them.
	func annotationsChanged()
}

extension MeasurementRecord: Annotated {
	func annotationsChanged() {
		updateSearchText()
	}
}

extension Schedule: Annotated {
	func annotationsChanged() {}
}

enum AnnotationMetrics {
	/// The height of a tag on a page, which the button after the tags and the note's first line share.
	static let rowHeight: CGFloat = 22
	/// The narrowest the note gets beside the tags.
	static let minimumNoteWidth: CGFloat = 320
}
