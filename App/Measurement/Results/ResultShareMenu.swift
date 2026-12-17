import GlobalpingKit
import SwiftUI
import UniformTypeIdentifiers

/// The Share menu of a run's results: copy the link, the measurement IDs, the equivalent CLI command, the results as
/// Markdown or every probe's raw output, save the measurements' JSON, or hand the link to a share service. The texts
/// are made when chosen, from the run's latest results, as the globalping.io website makes them.
struct ResultShareMenu: View {
	let run: MeasurementRun
	/// The probe rows in the table's order, for the raw output.
	let rows: [MeasurementRun.ProbeRow]
	var isIconOnly = false
	/// Why the JSON could not be saved, for the results to show; cleared by the next save.
	@Binding var saveFailure: FailureBanner.Content?

	@State private var exportedFile: JSONFile?
	@State private var copies = 0
	@State private var isCopied = false

	var body: some View {
		let link = ResultText.websiteURL(of: run)
		let measurementIDs = run.targets.compactMap(\.id)
		let hasResults = run.targets.contains { $0.snapshot != nil }
		// The command runs every target, so it waits for each one's results.
		let hasAllResults = run.targets.allSatisfy { $0.snapshot != nil }

		GhostMenu(title: "Share", systemImage: "square.and.arrow.up", isIconOnly: isIconOnly, isCopied: isCopied, entries: [
			.action("Copy Link", systemImage: "link", isEnabled: link != nil) {
				link.map { copy($0.absoluteString) }
			},
			// A comparison has a measurement per target: one ID per line.
			.action(measurementIDs.count > 1 ? "Copy Measurement IDs" : "Copy Measurement ID", systemImage: "number", isEnabled: !measurementIDs.isEmpty) {
				copy(measurementIDs.joined(separator: "\n"))
			},
			.action("Copy CLI Command", systemImage: "terminal", isEnabled: hasAllResults) {
				share.flatMap(\.cliCommand).map(copy)
			},
			.action("Copy Markdown", systemImage: "text.document", isEnabled: run.isFinished) {
				share.flatMap(\.markdown).map(copy)
			},
			.action("Copy Raw Output", systemImage: "doc.on.doc", isEnabled: hasResults) {
				copy(ResultText.rawOutput(of: run, rows: rows))
			},
			.divider,
			.action("Save JSON…", systemImage: "square.and.arrow.down", isEnabled: hasResults) {
				exportedFile = JSONFile(run: run)
			},
			.divider,
			.action("Share Link…", systemImage: "square.and.arrow.up", isEnabled: link != nil) {
				link.map(Self.offerSharing)
			},
		])
		.help("Share the results or save them")
		// The menu's title says "Copied" for a moment after any of its copy items.
		.gpCopiedFeedback(after: copies, isCopied: $isCopied)
		.fileExporter(
			isPresented: Binding { exportedFile != nil } set: { if !$0 { exportedFile = nil } },
			document: exportedFile,
			contentType: .json,
			defaultFilename: exportedFile?.filename
		) { result in
			exportedFile = nil

			switch result {
				case .success:
					saveFailure = nil
				case .failure(let error as CocoaError) where error.code == .userCancelled:
					break
				case .failure(let error):
					saveFailure = FailureBanner.Content(title: "Couldn’t save the JSON", message: error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
			}
		}
	}

	/// Shows the system's share services for the link, where the pointer is: on the menu's row, by the Share button.
	private static func offerSharing(_ link: URL) {
		guard let window = NSApp.keyWindow, let view = window.contentView else {
			return
		}

		let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)

		NSSharingServicePicker(items: [link]).show(relativeTo: NSRect(origin: point, size: .zero), of: view, preferredEdge: .minY)
	}

	private func copy(_ text: String) {
		ResultText.copy(text)
		copies += 1
	}

	private var share: MeasurementShare? {
		try? MeasurementShare(measurements: run.targets.compactMap { $0.snapshot?.rawJSON })
	}
}

/// A run's measurements as the API sent them: the response body, or for a comparison an array with one per target in
/// target order, `null` for a target without results, as the history keeps them.
private struct JSONFile: FileDocument {
	static let readableContentTypes: [UTType] = [.json]

	let data: Data
	/// `globalping-ping-cdn.jsdelivr.net-2026-12-04-1323`.
	let filename: String

	init?(run: MeasurementRun) {
		guard let data = run.isComparison ? run.resultsJSON : run.targets[0].snapshot?.rawJSON else {
			return nil
		}

		self.data = data

		let time = run.startedAt.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current))
		let targets = run.targets.map(\.target).joined(separator: "-vs-")
		let name = "globalping-\(run.type.rawValue)-\(targets)-\(time)"

		// Keeps the name valid on every file system.
		filename = String(name.map { "/:\\".contains($0) ? "-" : $0 })
	}

	init(configuration: ReadConfiguration) throws {
		throw CocoaError(.fileWriteUnsupportedScheme)
	}

	func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
		FileWrapper(regularFileWithContents: data)
	}
}
