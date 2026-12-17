import Foundation
import GlobalpingKit
import SwiftData
import Testing
@testable import Globalping

@Suite("History tags")
@MainActor
struct HistoryTagTests {
	private func allTags(_ app: TestApp) -> [RecordTag] {
		(try? app.context.fetch(FetchDescriptor<RecordTag>())) ?? []
	}

	// MARK: - Creating and finding

	@Test("A new tag takes the name as typed, trimmed, and the colour chosen")
	func createTagTrimsItsName() throws {
		let app = TestApp()

		let tag = try #require(app.history.createTag(named: "  Production  ", color: .violet))

		#expect(tag.name == "Production")
		#expect(tag.color == .violet)
		#expect(allTags(app).map(\.name) == ["Production"])
	}

	@Test("A name with nothing left once trimmed makes no tag", arguments: ["", " ", "   "])
	func emptyNameMakesNoTag(name: String) {
		let app = TestApp()

		#expect(app.history.createTag(named: name, color: .teal) == nil)
		#expect(allTags(app).isEmpty)
	}

	@Test("A name another tag has, in any case, makes no second tag", arguments: ["Prod", "prod", "PROD", " prod "])
	func duplicateNameMakesNoTag(name: String) throws {
		let app = TestApp()
		try #require(app.history.createTag(named: "Prod", color: .teal))

		#expect(app.history.createTag(named: name, color: .red) == nil)
		#expect(allTags(app).count == 1)
		#expect(app.history.tag(named: "Prod")?.color == .teal)
	}

	@Test("A tag is found by its name whatever its case")
	func tagIsFoundCaseInsensitively() throws {
		let app = TestApp()
		try #require(app.history.createTag(named: "Staging", color: .amber))

		#expect(app.history.tag(named: "Staging")?.name == "Staging")
		#expect(app.history.tag(named: "staging")?.name == "Staging")
		#expect(app.history.tag(named: "STAGING")?.name == "Staging")
		#expect(app.history.tag(named: "Stage") == nil)
	}

	@Test("Tags with different names are kept side by side")
	func severalTags() throws {
		let app = TestApp()
		try #require(app.history.createTag(named: "Prod", color: .teal))
		try #require(app.history.createTag(named: "Staging", color: .blue))

		#expect(Set(allTags(app).map(\.name)) == ["Prod", "Staging"])
	}

	// MARK: - Toggling

	@Test("Toggling a tag on a run adds it, and toggling it again takes it off")
	func toggleOnRecord() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))

		app.history.toggle(tag, on: record)
		#expect(record.tags == ["Prod"])

		app.history.toggle(tag, on: record)
		#expect(record.tags.isEmpty)
	}

	@Test("Tags stay in the order they were added")
	func tagsKeepTheirOrder() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let staging = try #require(app.history.createTag(named: "Staging", color: .teal))
		let prod = try #require(app.history.createTag(named: "Prod", color: .teal))

		app.history.toggle(staging, on: record)
		app.history.toggle(prod, on: record)

		#expect(record.tags == ["Staging", "Prod"])
	}

	@Test("Toggling a tag on a schedule adds it and takes it off")
	func toggleOnSchedule() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))

		app.history.toggle(tag, on: schedule)
		#expect(schedule.tags == ["Prod"])

		app.history.toggle(tag, on: schedule)
		#expect(schedule.tags.isEmpty)
	}

	@Test("A schedule's tags are its own: its runs don't take them over")
	func scheduleTagsStayOnSchedule() throws {
		let app = TestApp()
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		app.history.toggle(tag, on: schedule)

		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, schedule: schedule)

		#expect(record.tags.isEmpty)
	}

	@Test("A run's search text holds its tags")
	func searchTextHoldsTags() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Customer-Acme", color: .teal))

		app.history.toggle(tag, on: record)
		#expect(record.searchText.localizedCaseInsensitiveContains("Customer-Acme"))

		app.history.toggle(tag, on: record)
		#expect(!record.searchText.localizedCaseInsensitiveContains("Customer-Acme"))
	}

	@Test("A run's search text holds its target too")
	func searchTextHoldsTarget() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)

		#expect(record.searchText.localizedCaseInsensitiveContains("example.com"))
	}

	@Test("A toggled tag is saved")
	func toggleIsSaved() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))

		app.history.toggle(tag, on: record)

		#expect(!app.context.hasChanges)
	}

	// MARK: - Renaming

	@Test("Renaming a tag renames it on every run and schedule that carries it")
	func renameUpdatesRunsAndSchedules() throws {
		let app = TestApp()
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "m1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "m2")
		let untagged = try HistoryFixtures.recordFinished(daysAgo: 2, in: app.history, id: "m3")
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		let other = try #require(app.history.createTag(named: "Team", color: .blue))
		app.history.toggle(tag, on: first)
		app.history.toggle(other, on: second)
		app.history.toggle(tag, on: second)
		app.history.toggle(tag, on: schedule)

		#expect(app.history.rename(tag, to: "Production"))

		#expect(tag.name == "Production")
		#expect(first.tags == ["Production"])
		#expect(second.tags == ["Team", "Production"])
		#expect(schedule.tags == ["Production"])
		#expect(untagged.tags.isEmpty)
		#expect(app.history.tag(named: "Prod") == nil)
		#expect(app.history.tag(named: "production") === tag)
	}

	@Test("Renaming a tag updates the search text of the runs that carry it")
	func renameUpdatesSearchText() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Alpha", color: .teal))
		app.history.toggle(tag, on: record)

		#expect(app.history.rename(tag, to: "Omega"))

		#expect(record.searchText.localizedCaseInsensitiveContains("Omega"))
		#expect(!record.searchText.localizedCaseInsensitiveContains("Alpha"))
	}

	@Test("Renaming trims the new name")
	func renameTrims() throws {
		let app = TestApp()
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))

		#expect(app.history.rename(tag, to: "  Live  "))

		#expect(tag.name == "Live")
	}

	@Test("Renaming to nothing is refused and changes nothing", arguments: ["", "   "])
	func renameToEmptyIsRefused(name: String) throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		app.history.toggle(tag, on: record)

		#expect(!app.history.rename(tag, to: name))

		#expect(tag.name == "Prod")
		#expect(record.tags == ["Prod"])
	}

	@Test("Renaming to another tag's name is refused and changes nothing")
	func renameToOtherTagsNameIsRefused() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		try #require(app.history.createTag(named: "Staging", color: .blue))
		app.history.toggle(tag, on: record)

		#expect(!app.history.rename(tag, to: "Staging"))

		#expect(tag.name == "Prod")
		#expect(record.tags == ["Prod"])
		#expect(allTags(app).count == 2)
	}

	@Test("Renaming to another tag's name in another case is refused, as names are matched whatever their case")
	func renameToOtherTagsNameInOtherCaseIsRefused() throws {
		let app = TestApp()
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		try #require(app.history.createTag(named: "Staging", color: .blue))

		#expect(!app.history.rename(tag, to: "STAGING"))

		#expect(tag.name == "Prod")
	}

	@Test("A tag can be renamed to its own name in another case")
	func renameChangesOwnCase() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "prod", color: .teal))
		app.history.toggle(tag, on: record)

		#expect(app.history.rename(tag, to: "PROD"))

		#expect(tag.name == "PROD")
		#expect(record.tags == ["PROD"])
	}

	// MARK: - Deleting

	@Test("Deleting a tag takes it off every run and schedule that carries it")
	func deleteRemovesTagEverywhere() throws {
		let app = TestApp()
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "m1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "m2")
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		let other = try #require(app.history.createTag(named: "Team", color: .blue))
		app.history.toggle(tag, on: first)
		app.history.toggle(other, on: second)
		app.history.toggle(tag, on: second)
		app.history.toggle(tag, on: schedule)

		app.history.delete(tag)

		#expect(first.tags.isEmpty)
		#expect(second.tags == ["Team"])
		#expect(schedule.tags.isEmpty)
		#expect(app.history.tag(named: "Prod") == nil)
		#expect(allTags(app).map(\.name) == ["Team"])
		#expect(!first.searchText.localizedCaseInsensitiveContains("Prod"))
	}

	@Test("Deleting a tag keeps the runs that carried it")
	func deleteKeepsRuns() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		app.history.toggle(tag, on: record)

		app.history.delete(tag)

		#expect(app.records.map(\.id) == [record.id])
	}

	@Test("A deleted tag's name can be used again")
	func deletedNameCanBeReused() throws {
		let app = TestApp()
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))

		app.history.delete(tag)

		#expect(app.history.createTag(named: "Prod", color: .red)?.color == .red)
	}

	// MARK: - Usage

	@Test("Usage counts the runs and schedules that carry each tag")
	func usageCountsRunsAndSchedules() throws {
		let app = TestApp()
		let first = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history, id: "m1")
		let second = try HistoryFixtures.recordFinished(daysAgo: 1, in: app.history, id: "m2")
		let schedule = app.addSchedule(HistoryFixtures.scheduleDraft)
		let prod = try #require(app.history.createTag(named: "Prod", color: .teal))
		let team = try #require(app.history.createTag(named: "Team", color: .blue))
		app.history.toggle(prod, on: first)
		app.history.toggle(prod, on: second)
		app.history.toggle(prod, on: schedule)
		app.history.toggle(team, on: second)

		let usage = app.history.tagUsage()

		#expect(usage["Prod"] == 3)
		#expect(usage["Team"] == 1)
	}

	@Test("Usage of a tag no one carries is none")
	func usageOfUnusedTag() throws {
		let app = TestApp()
		try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		try #require(app.history.createTag(named: "Unused", color: .teal))

		let usage = app.history.tagUsage()

		#expect((usage["Unused"] ?? 0) == 0)
	}

	@Test("Usage follows renaming and deleting")
	func usageFollowsRenameAndDelete() throws {
		let app = TestApp()
		let record = try HistoryFixtures.recordFinished(daysAgo: 0, in: app.history)
		let tag = try #require(app.history.createTag(named: "Prod", color: .teal))
		app.history.toggle(tag, on: record)

		app.history.rename(tag, to: "Live")
		#expect(app.history.tagUsage()["Live"] == 1)
		#expect((app.history.tagUsage()["Prod"] ?? 0) == 0)

		app.history.delete(tag)
		#expect((app.history.tagUsage()["Live"] ?? 0) == 0)
	}
}
