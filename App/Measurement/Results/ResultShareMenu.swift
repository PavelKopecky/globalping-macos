import GlobalpingKit
import SwiftUI
import UniformTypeIdentifiers

/// The Share menu of a run's results: copy the link, the equivalent CLI command, the results as Markdown or every
/// probe's raw output, save the measurements' JSON, or hand the link to a share service. The texts are made when
/// chosen, from the run's latest results, as the globalping.io website makes them.
struct ResultShareMenu: View {
	let run: MeasurementRun
	/// The probe rows in the table's order, for the raw output.
	let rows: [MeasurementRun.ProbeRow]
	var isIconOnly = false

	@State private var exportedFile: JSONFile?
	@State private var copies = 0
	@State private var isCopied = false

	var body: some View {
		let link = ResultText.websiteURL(of: run)
		let hasResults = run.targets.contains { $0.snapshot != nil }

		GhostMenu(title: "Share", systemImage: "square.and.arrow.up", isIconOnly: isIconOnly, isCopied: isCopied) {
			Button("Copy Link", systemImage: "link") {
				link.map { copy($0.absoluteString) }
			}
			.disabled(link == nil)

			Button("Copy CLI Command", systemImage: "terminal") {
				share.flatMap(\.cliCommand).map(copy)
			}
			.disabled(!hasResults)

			Button("Copy Markdown", systemImage: "text.document") {
				share.flatMap(\.markdown).map(copy)
			}
			.disabled(!run.isFinished)

			Button("Copy Raw Output", systemImage: "doc.on.doc") {
				copy(ResultText.rawOutput(of: run, rows: rows))
			}
			.disabled(!hasResults)

			Divider()

			Button("Save JSON…", systemImage: "square.and.arrow.down") {
				exportedFile = JSONFile(run: run)
			}
			.disabled(!hasResults)

			if let link {
				Divider()

				ShareLink(item: link) {
					Label("Share Link", systemImage: "square.and.arrow.up")
				}
			}
		}
		.help("Share the results or save them")
		// The menu's title says "Copied" for a moment after any of its copy items.
		.gpCopiedFeedback(after: copies, isCopied: $isCopied)
		.fileExporter(
			isPresented: Binding { exportedFile != nil } set: { if !$0 { exportedFile = nil } },
			document: exportedFile,
			contentType: .json,
			defaultFilename: exportedFile?.filename
		) { _ in
			exportedFile = nil
		}
	}

	private func copy(_ text: String) {
		ResultText.copy(text)
		copies += 1
	}

	private var share: MeasurementShare? {
		try? MeasurementShare(measurements: run.targets.compactMap { $0.snapshot?.rawJSON })
	}
}

/// A run's measurements as the API sent them: the response body, or for a comparison an array with one per target.
private struct JSONFile: FileDocument {
	static let readableContentTypes: [UTType] = [.json]

	let data: Data
	/// `globalping-ping-cdn.jsdelivr.net-2026-12-04-1323`.
	let filename: String

	init?(run: MeasurementRun) {
		let bodies = run.targets.compactMap { $0.snapshot?.rawJSON }

		guard !bodies.isEmpty else {
			return nil
		}

		data = bodies.count == 1 ? bodies[0] : JSONValue.array(joining: bodies)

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
