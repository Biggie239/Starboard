import Foundation
import Testing
@testable import BoardifyCore

@MainActor
struct TodaySnapshotTests {
    private let calendar = Calendar.current

    // MARK: Builder

    @Test("the snapshot holds overdue, today and tomorrow like the Today view")
    func snapshotMirrorsToday() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        let yesterday = try fixture.addTask("Gestern", dueOffset: -1, project: project, column: column)
        let today = try fixture.addTask("Heute", dueOffset: 0, project: project, column: column)
        let tomorrow = try fixture.addTask("Morgen", dueOffset: 1, project: project, column: column)
        _ = try fixture.addTask("Nächste Woche", dueOffset: 7, project: project, column: column)
        let done = try fixture.addTask("Erledigt", dueOffset: -1, project: project, column: column)
        _ = try fixture.harness.board.setTaskCompleted(id: done.id, isCompleted: true)
        let meeting = try fixture.addEvent("Termin heute", dayOffset: 0, hour: 14, project: project)
        let call = try fixture.addEvent("Termin morgen", dayOffset: 1, hour: 9, project: project)

        let snapshot = try fixture.build()

        #expect(snapshot.schemaVersion == TodaySnapshot.currentVersion)
        #expect(snapshot.scope == fixture.harness.session.activeScope)
        #expect(snapshot.isWritable)
        #expect(snapshot.overdue.items.map(\.id) == [yesterday.id])
        #expect(snapshot.dueToday.items.map(\.id) == [today.id])
        #expect(snapshot.dueTomorrow.items.map(\.id) == [tomorrow.id])
        #expect(snapshot.dueToday.items.first?.projectTitle == "Projekt")
        #expect(snapshot.eventsToday.items.map(\.eventID) == [meeting.id])
        #expect(snapshot.eventsTomorrow.items.map(\.eventID) == [call.id])
        #expect(snapshot.timeZoneIdentifier == calendar.timeZone.identifier)
    }

    @Test("each task list keeps at most 20 entries and the exact count")
    func taskListsAreCapped() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Viel")
        let column = try #require(project.columns.first)
        for index in 1...25 {
            _ = try fixture.addTask("Alt \(index)", dueOffset: -index, project: project, column: column)
        }

        let snapshot = try fixture.build()

        #expect(snapshot.overdue.items.count == TodaySnapshot.maximumItemsPerList)
        #expect(snapshot.overdue.totalCount == 25)
    }

    @Test("each event list keeps at most 20 entries and the exact count")
    func eventListsAreCapped() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Viel")
        for index in 0..<25 {
            _ = try fixture.addEvent("Termin \(index)", dayOffset: 1, hour: index % 24, project: project)
        }

        let snapshot = try fixture.build()

        #expect(snapshot.eventsTomorrow.items.count == TodaySnapshot.maximumItemsPerList)
        #expect(snapshot.eventsTomorrow.totalCount == 25)
        let rolled = TodayWidgetTimelinePlanner.entries(
            for: snapshot,
            now: fixture.midnight(after: 0).addingTimeInterval(60),
            calendar: calendar
        )
        guard case let .day(day) = rolled.first?.state else {
            Issue.record("Unexpected entries \(rolled)")
            return
        }
        #expect(day.events.count == TodaySnapshot.maximumItemsPerList)
        #expect(day.eventCount == 25)
    }

    @Test("a neutral snapshot carries no workspace content")
    func neutralSnapshotIsEmpty() {
        let snapshot = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 1_000))

        #expect(snapshot.scope == nil)
        #expect(snapshot.overdue.items.isEmpty)
        #expect(snapshot.dueToday.items.isEmpty)
        #expect(snapshot.dueTomorrow.items.isEmpty)
        #expect(snapshot.eventsToday.items.isEmpty)
        #expect(snapshot.eventsTomorrow.items.isEmpty)
    }

    // MARK: Store

    @Test("the store reads what it wrote and removes the M1 probe file")
    func storeRoundTripRemovesLegacyFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = directory.appendingPathComponent("BoardifyWidgetSnapshot-v1.json")
        try Data("{}".utf8).write(to: legacy)
        let store = TodaySnapshotStore(rootDirectory: directory)
        let snapshot = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 2_000))

        try store.write(snapshot)

        #expect(store.read() == snapshot)
        #expect(FileManager.default.fileExists(atPath: legacy.path) == false)
    }

    @Test("a missing file or an unknown version reads as nothing")
    func unknownSnapshotReadsAsNothing() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodaySnapshotStore(rootDirectory: directory)
        #expect(store.read() == nil)

        var future = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 3_000))
        future.schemaVersion = TodaySnapshot.currentVersion + 1
        try store.write(future)

        #expect(store.read() == nil)
    }

    @Test("sanitizing after sign-out replaces Apple content with the neutral snapshot")
    func sanitizingWritesNeutralSnapshot() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodaySnapshotStore(rootDirectory: directory)
        var apple = TodaySnapshot.notReady(at: Date(timeIntervalSince1970: 4_000))
        apple.scope = WorkspaceScope(kind: .cloud, workspaceID: UUID())
        try store.write(apple)

        try store.removeAppleArtifacts()

        #expect(store.read()?.scope == nil)
    }

    // MARK: Timeline

    @Test("on the snapshot's day the widget shows it and rolls over at midnight")
    func timelineRollsOverAtMidnight() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        let yesterday = try fixture.addTask("Gestern", dueOffset: -1, project: project, column: column)
        let today = try fixture.addTask("Heute", dueOffset: 0, project: project, column: column)
        let tomorrow = try fixture.addTask("Morgen", dueOffset: 1, project: project, column: column)
        let call = try fixture.addEvent("Termin morgen", dayOffset: 1, hour: 9, project: project)
        let snapshot = try fixture.build()

        let entries = TodayWidgetTimelinePlanner.entries(for: snapshot, now: fixture.now, calendar: calendar)

        #expect(entries.map(\.date) == [fixture.now, fixture.midnight(after: 0), call.startsAt, call.endsAt, fixture.midnight(after: 1)])
        guard entries.count == 5,
              case let .day(first) = entries[0].state,
              case let .day(rolled) = entries[1].state
        else {
            Issue.record("Unexpected entries \(entries)")
            return
        }
        #expect(first.overdue.map(\.id) == [yesterday.id])
        #expect(first.dueToday.map(\.id) == [today.id])
        #expect(rolled.overdue.map(\.id) == [yesterday.id, today.id])
        #expect(rolled.overdueCount == 2)
        #expect(rolled.dueToday.map(\.id) == [tomorrow.id])
        #expect(rolled.events.map(\.eventID) == [call.id])
        #expect(entries[2].state == entries[1].state)
        #expect(entries[3].state == entries[1].state)
        #expect(entries[4].state == .stale)
    }

    @Test("the timeline changes when an event of the day starts or ends, so the event shown stays current")
    func timelineChangesWithEvents() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let earlier = try fixture.addEvent("Vorbei", dayOffset: 0, hour: 8, project: project)
        let next = try fixture.addEvent("Gleich", dayOffset: 0, hour: 14, project: project)
        let later = try fixture.addEvent("Später", dayOffset: 0, hour: 16, project: project)
        _ = try fixture.harness.board.createEvent(
            projectID: project.project.id,
            title: "Ganztägig",
            details: nil,
            startsAt: calendar.startOfDay(for: fixture.now),
            endsAt: calendar.startOfDay(for: fixture.now),
            isAllDay: true
        )
        let snapshot = try fixture.build()

        let entries = TodayWidgetTimelinePlanner.entries(for: snapshot, now: fixture.now, calendar: calendar)

        let nextEnd = next.endsAt
        let laterEnd = later.endsAt
        #expect(entries.map(\.date) == [
            fixture.now, next.startsAt, nextEnd, later.startsAt, laterEnd,
            fixture.midnight(after: 0), fixture.midnight(after: 1),
        ])
        guard case let .day(day) = entries.first?.state else {
            Issue.record("Unexpected entries \(entries)")
            return
        }
        #expect(day.events.count == 4, "The widget lists the whole day like the Today view")
        #expect(day.nextTimedEvent(at: fixture.now)?.eventID == next.id)
        #expect(day.nextTimedEvent(at: nextEnd)?.eventID == later.id)
        #expect(day.nextTimedEvent(at: laterEnd) == nil)
        #expect(day.nextTimedEvent(at: earlier.startsAt)?.eventID == earlier.id)
    }

    @Test("the rows of a widget size take turns between the sections and count what is left out")
    func rowsTakeTurnsBetweenSections() {
        let day = TodayWidgetDay(
            scope: WorkspaceScope(kind: .local, workspaceID: UUID()),
            isWritable: true,
            overdue: (1...5).map { sampleTask("Überfällig \($0)") },
            overdueCount: 25,
            dueToday: (1...4).map { sampleTask("Heute \($0)") },
            dueTodayCount: 4,
            events: (1...2).map { sampleEvent("Termin \($0)") },
            eventCount: 2
        )

        let large = day.rows(budget: 7, includesEvents: true)
        #expect(large.overdue.map(\.title) == ["Überfällig 1", "Überfällig 2", "Überfällig 3"])
        #expect(large.events.map(\.title) == ["Termin 1", "Termin 2"])
        #expect(large.dueToday.map(\.title) == ["Heute 1", "Heute 2"])
        #expect(large.hiddenCount == 24, "22 overdue and 2 due today are left out")

        let medium = day.rows(budget: 3, includesEvents: false)
        #expect(medium.overdue.count == 2)
        #expect(medium.events.isEmpty)
        #expect(medium.dueToday.count == 1)
        #expect(medium.hiddenCount == 26)

        let tight = day.rows(budget: 2, includesEvents: true)
        #expect(tight.overdue.count == 1)
        #expect(tight.dueToday.count == 1, "Tasks come before events when there is room for little")
        #expect(tight.events.isEmpty)

        let empty = TodayWidgetDay(
            scope: day.scope, isWritable: true, overdue: [], overdueCount: 0,
            dueToday: [], dueTodayCount: 0, events: [], eventCount: 0
        ).rows(budget: 7, includesEvents: true)
        #expect(empty.isEmpty)
        #expect(empty.hiddenCount == 0)

        let crowded = TodayWidgetDay(
            scope: day.scope, isWritable: true, overdue: [], overdueCount: 0,
            dueToday: [], dueTodayCount: 0, events: day.events, eventCount: 30
        ).rows(budget: 2, includesEvents: true)
        #expect(crowded.events.count == 2)
        #expect(crowded.hiddenCount == 28, "Events beyond the snapshot's list still count as left out")
    }

    @Test("a snapshot from yesterday is shown rolled over until the next midnight")
    func yesterdaysSnapshotIsRolledOver() throws {
        let fixture = try SnapshotFixture()
        let project = try fixture.harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        let tomorrow = try fixture.addTask("Morgen", dueOffset: 1, project: project, column: column)
        let snapshot = try fixture.build()
        let nextMorning = try #require(calendar.date(byAdding: .day, value: 1, to: fixture.now))

        let entries = TodayWidgetTimelinePlanner.entries(for: snapshot, now: nextMorning, calendar: calendar)

        #expect(entries.map(\.date) == [nextMorning, fixture.midnight(after: 1)])
        guard case let .day(rolled) = entries.first?.state else {
            Issue.record("Unexpected entries \(entries)")
            return
        }
        #expect(rolled.dueToday.map(\.id) == [tomorrow.id])
        #expect(entries.last?.state == .stale)
    }

    @Test("a snapshot older than one day change is stale")
    func oldSnapshotIsStale() throws {
        let fixture = try SnapshotFixture()
        let snapshot = try fixture.build()
        let later = try #require(calendar.date(byAdding: .day, value: 2, to: fixture.now))

        let entries = TodayWidgetTimelinePlanner.entries(for: snapshot, now: later, calendar: calendar)

        #expect(entries == [TodayWidgetEntryPlan(date: later, state: .stale)])
    }

    @Test("after a change of time zone the widget keeps the days the snapshot was made for")
    func timelineKeepsTheSnapshotTimeZone() throws {
        let berlin = try #require(TimeZone(identifier: "Europe/Berlin"))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        var berlinCalendar = Calendar(identifier: .gregorian)
        berlinCalendar.timeZone = berlin
        var newYorkCalendar = Calendar(identifier: .gregorian)
        newYorkCalendar.timeZone = newYork
        // Made at 1:00 in Berlin on 25 September, still the 24th in New York.
        let generatedAt = try #require(berlinCalendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 1)))
        let dueToday = TodaySnapshotTask(id: UUID(), title: "Heute", projectTitle: "Projekt", priority: .none, dueDay: generatedAt)
        let dueTomorrow = TodaySnapshotTask(id: UUID(), title: "Morgen", projectTitle: "Projekt", priority: .none, dueDay: generatedAt)
        let snapshot = TodaySnapshot(
            scope: WorkspaceScope(kind: .local, workspaceID: UUID()),
            generatedAt: generatedAt,
            timeZoneIdentifier: berlin.identifier,
            isWritable: true,
            overdue: .empty,
            dueToday: TodaySnapshotTaskList(items: [dueToday], totalCount: 1),
            dueTomorrow: TodaySnapshotTaskList(items: [dueTomorrow], totalCount: 1),
            eventsToday: .empty,
            eventsTomorrow: .empty
        )
        // 10:00 in New York on the 25th is still the 25th in Berlin.
        let now = try #require(newYorkCalendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 10)))
        let berlinMidnight = try #require(berlinCalendar.date(from: DateComponents(year: 2026, month: 9, day: 26)))

        let entries = TodayWidgetTimelinePlanner.entries(for: snapshot, now: now, calendar: newYorkCalendar)

        guard case let .day(day) = entries.first?.state else {
            Issue.record("Unexpected entries \(entries)")
            return
        }
        #expect(day.dueToday.map(\.id) == [dueToday.id])
        #expect(entries.dropFirst().first?.date == berlinMidnight)
    }

    @Test("a neutral or missing snapshot shows the not-ready state")
    func neutralSnapshotIsNotReady() {
        let now = Date(timeIntervalSince1970: 5_000)

        #expect(TodayWidgetTimelinePlanner.entries(for: nil, now: now, calendar: calendar)
            == [TodayWidgetEntryPlan(date: now, state: .notReady)])
        #expect(TodayWidgetTimelinePlanner.entries(for: .notReady(at: now), now: now, calendar: calendar)
            == [TodayWidgetEntryPlan(date: now, state: .notReady)])
    }
}

@MainActor
private struct SnapshotFixture {
    let harness: BoardSessionTestHarness
    let now: Date

    init() throws {
        harness = try BoardSessionTestHarness()
        let calendar = Calendar.current
        now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 11)) ?? .distantPast
    }

    func addTask(
        _ title: String,
        dueOffset: Int,
        project: BoardGraphValue,
        column: BoardColumnValue
    ) throws -> WorkspaceTaskValue {
        try harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: title,
            details: nil,
            priority: .none,
            dueOn: Calendar.current.date(byAdding: .day, value: dueOffset, to: now)
        )
    }

    func addEvent(_ title: String, dayOffset: Int, hour: Int, project: BoardGraphValue) throws -> CalendarEventValue {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
        let start = calendar.date(byAdding: .hour, value: hour, to: day) ?? day
        return try harness.board.createEvent(
            projectID: project.project.id,
            title: title,
            details: nil,
            startsAt: start,
            endsAt: start.addingTimeInterval(3_600),
            isAllDay: false
        )
    }

    func build() throws -> TodaySnapshot {
        let scope = try #require(harness.session.activeScope)
        return TodaySnapshotBuilder.build(
            input: try harness.board.fetchTodayInput(),
            scope: scope,
            isWritable: true,
            now: now,
            calendar: .current
        )
    }

    /// The midnight that starts the day `days` after the fixture's day, plus one.
    func midnight(after days: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: days + 1, to: calendar.startOfDay(for: now)) ?? now
    }
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("TodaySnapshot-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func sampleTask(_ title: String) -> TodaySnapshotTask {
    TodaySnapshotTask(id: UUID(), title: title, projectTitle: "Projekt", priority: .none, dueDay: .distantPast)
}

private func sampleEvent(_ title: String) -> TodaySnapshotEvent {
    TodaySnapshotEvent(
        eventID: UUID(),
        title: title,
        projectTitle: nil,
        startsAt: Date(timeIntervalSince1970: 0),
        endsAt: Date(timeIntervalSince1970: 3_600),
        isAllDay: false
    )
}
