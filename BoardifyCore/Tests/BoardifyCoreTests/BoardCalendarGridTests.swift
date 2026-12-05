import Foundation
import Testing
@testable import BoardifyCore

struct BoardCalendarGridTests {
    private let calendar = gridCalendar()

    @Test("a weekday label is in capitals without its dot")
    func weekdayLabelDropsItsDot() {
        #expect(BoardCalendarWeekdayLabel.capitals("Mo.", locale: Locale(identifier: "de_DE")) == "MO")
        #expect(BoardCalendarWeekdayLabel.capitals("Tue", locale: Locale(identifier: "en_US")) == "TUE")
    }

    @Test("a weekday label follows the capitals of its language")
    func weekdayLabelFollowsItsLanguage() {
        #expect(BoardCalendarWeekdayLabel.capitals("Pi.", locale: Locale(identifier: "tr_TR")) == "Pİ")
    }

    @Test("an open task appears on the day it is due, between the days with events")
    func dueTaskAppearsOnItsDay() throws {
        let month = try gridDate(calendar, 2026, 10, 1)
        let event = gridEvent(title: "Review", start: try gridDate(calendar, 2026, 10, 20, hour: 9))
        let task = gridTask(title: "Pressekit", dueAt: try gridDate(calendar, 2026, 10, 8))

        let days = BoardAgendaBuilder.days(
            BoardAgendaBuilder.build(events: [event], month: month, today: month, calendar: calendar),
            addingDueTasks: [task],
            window: try #require(BoardAgendaBuilder.monthWindow(containing: month, calendar: calendar)),
            today: month,
            calendar: calendar
        )

        #expect(days.map(\.day) == [try gridDate(calendar, 2026, 10, 8), try gridDate(calendar, 2026, 10, 20)])
        #expect(days[0].tasks.map(\.id) == [task.id])
        #expect(days[0].entries.isEmpty)
        #expect(days[1].tasks.isEmpty)
    }

    @Test("done tasks, tasks without a date and tasks of other months stay out")
    func onlyOpenDatedTasksOfTheWindowAppear() throws {
        let month = try gridDate(calendar, 2026, 10, 1)
        let done = gridTask(title: "Erledigt", dueAt: try gridDate(calendar, 2026, 10, 8), completedAt: try gridDate(calendar, 2026, 10, 7))
        let undated = gridTask(title: "Ohne Datum", dueAt: nil)
        let november = gridTask(title: "November", dueAt: try gridDate(calendar, 2026, 11, 2))

        let days = BoardAgendaBuilder.days(
            [],
            addingDueTasks: [done, undated, november],
            window: try #require(BoardAgendaBuilder.monthWindow(containing: month, calendar: calendar)),
            today: month,
            calendar: calendar
        )

        #expect(days.isEmpty)
    }

    @Test("tasks of a day are ordered by priority, then by title")
    func tasksOrderedByPriorityThenTitle() throws {
        let month = try gridDate(calendar, 2026, 10, 1)
        let due = try gridDate(calendar, 2026, 10, 8)
        let low = gridTask(title: "A", dueAt: due, priority: .low)
        let highB = gridTask(title: "B", dueAt: due, priority: .high)
        let highA = gridTask(title: "A", dueAt: due, priority: .high)

        let days = BoardAgendaBuilder.days(
            [],
            addingDueTasks: [low, highB, highA],
            window: try #require(BoardAgendaBuilder.monthWindow(containing: month, calendar: calendar)),
            today: try gridDate(calendar, 2026, 10, 8, hour: 9),
            calendar: calendar
        )

        #expect(days.first?.tasks.map(\.id) == [highA.id, highB.id, low.id])
        #expect(days.first?.relative == .today)
    }

    @Test("the month grid covers whole weeks from the calendar's first weekday")
    func monthGridCoversWholeWeeks() throws {
        // October 2026 starts on a Thursday; with Monday first the grid runs 28.09.–01.11.
        let window = try #require(BoardCalendarGrid.monthGridWindow(containing: try gridDate(calendar, 2026, 10, 15), calendar: calendar))

        #expect(window.start == (try gridDate(calendar, 2026, 9, 28)))
        #expect(window.endExclusive == (try gridDate(calendar, 2026, 11, 2)))
    }

    @Test("the week window runs from the first weekday for seven days")
    func weekWindowCoversSevenDays() throws {
        let window = try #require(BoardCalendarGrid.weekWindow(containing: try gridDate(calendar, 2026, 10, 1, hour: 15), calendar: calendar))

        #expect(window.start == (try gridDate(calendar, 2026, 9, 28)))
        #expect(window.endExclusive == (try gridDate(calendar, 2026, 10, 5)))
    }

    @Test("grid days know their month, today, the selection and what happens on them")
    func gridDaysCarryFlagsAndCounts() throws {
        let month = try gridDate(calendar, 2026, 10, 1)
        let today = try gridDate(calendar, 2026, 10, 8, hour: 9)
        let window = try #require(BoardCalendarGrid.monthGridWindow(containing: month, calendar: calendar))
        let event = gridEvent(title: "Review", start: try gridDate(calendar, 2026, 10, 8, hour: 10))
        let task = gridTask(title: "Pressekit", dueAt: try gridDate(calendar, 2026, 10, 8))
        let agenda = BoardAgendaBuilder.days(
            BoardAgendaBuilder.build(events: [event], window: window, today: today, calendar: calendar),
            addingDueTasks: [task],
            window: window,
            today: today,
            calendar: calendar
        )

        let weeks = BoardCalendarGrid.weeks(
            window: window,
            displayedMonth: month,
            today: today,
            selectedDay: try gridDate(calendar, 2026, 10, 9),
            agenda: agenda,
            calendar: calendar
        )

        #expect(weeks.count == 5)
        #expect(weeks.allSatisfy { $0.count == 7 })
        let first = try #require(weeks.first?.first)
        #expect(first.day == (try gridDate(calendar, 2026, 9, 28)))
        #expect(first.isInDisplayedMonth == false)
        let eighth = try #require(weeks.flatMap { $0 }.first { $0.day == (try? gridDate(calendar, 2026, 10, 8)) })
        #expect(eighth.isInDisplayedMonth)
        #expect(eighth.isToday)
        #expect(eighth.isSelected == false)
        #expect(eighth.eventCount == 1)
        #expect(eighth.dueTaskCount == 1)
        let ninth = try #require(weeks.flatMap { $0 }.first { $0.day == (try? gridDate(calendar, 2026, 10, 9)) })
        #expect(ninth.isSelected)
        #expect(ninth.eventCount == 0)
    }
}

extension BoardCalendarGridTests {
    @Test("with Sunday first the month grid starts on a Sunday")
    func sundayFirstGrid() throws {
        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        // October 2026 starts on a Thursday: the grid runs 27.09.–31.10., five weeks.
        let window = try #require(BoardCalendarGrid.monthGridWindow(containing: try gridDate(sundayFirst, 2026, 10, 15), calendar: sundayFirst))

        #expect(window.start == (try gridDate(sundayFirst, 2026, 9, 27)))
        #expect(window.endExclusive == (try gridDate(sundayFirst, 2026, 11, 1)))
    }

    @Test("a week across New Year keeps its seven days")
    func weekAcrossNewYear() throws {
        let window = try #require(BoardCalendarGrid.weekWindow(containing: try gridDate(calendar, 2027, 1, 1, hour: 10), calendar: calendar))

        #expect(window.start == (try gridDate(calendar, 2026, 12, 28)))
        #expect(window.endExclusive == (try gridDate(calendar, 2027, 1, 4)))
        let week = BoardCalendarGrid.weeks(
            window: window,
            displayedMonth: try gridDate(calendar, 2027, 1, 1),
            today: try gridDate(calendar, 2027, 1, 1),
            selectedDay: try gridDate(calendar, 2027, 1, 1),
            agenda: [],
            calendar: calendar
        )
        #expect(week.count == 1)
        #expect(week.first?.count == 7)
        #expect(week.first?.filter(\.isInDisplayedMonth).count == 3)
    }

    @Test(
        "the months with a clock change in Berlin keep whole weeks of single days",
        arguments: [(2026, 3, 29), (2026, 10, 25)]
    )
    func clockChangeMonthsKeepWholeWeeks(year: Int, month: Int, changeDay: Int) throws {
        let monthStart = try gridDate(calendar, year, month, 1)
        let window = try #require(BoardCalendarGrid.monthGridWindow(containing: monthStart, calendar: calendar))
        let weeks = BoardCalendarGrid.weeks(
            window: window,
            displayedMonth: monthStart,
            today: monthStart,
            selectedDay: monthStart,
            agenda: [],
            calendar: calendar
        )
        let days = weeks.flatMap { $0 }.map(\.day)

        #expect(weeks.allSatisfy { $0.count == 7 })
        #expect(Set(days).count == days.count)
        #expect(days.allSatisfy { calendar.startOfDay(for: $0) == $0 })
        #expect(days.contains(try gridDate(calendar, year, month, changeDay)))
        #expect(days.contains(try gridDate(calendar, year, month, changeDay + 1)))
    }
}

extension ProjectSearchTests {
    @Test("the agenda keeps a day for a matching due task, also when only its description matches")
    func agendaKeepsMatchingDueTasks() {
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let second = first.addingTimeInterval(86_400)
        let third = second.addingTimeInterval(86_400)
        let byTitle = gridTask(title: "Belege sortieren", dueAt: first)
        let byDetails = gridTask(title: "Steuer", dueAt: second, details: "Belege Q3 bereitlegen")
        let other = gridTask(title: "Newsletter", dueAt: third)
        let days = [
            BoardAgendaDay(day: first, relative: .today, entries: [], tasks: [byTitle, other]),
            BoardAgendaDay(day: second, relative: .tomorrow, entries: [], tasks: [byDetails]),
            BoardAgendaDay(day: third, relative: .other, entries: [], tasks: [other]),
        ]

        let found = ProjectSearch("belege").agendaDays(days)

        #expect(found.map(\.day) == [first, second])
        #expect(found[0].tasks.map(\.id) == [byTitle.id])
        #expect(found[1].tasks.map(\.id) == [byDetails.id])
    }
}

extension BoardCalendarModelTests {
    @Test("the week view shows that week's days and moves week by week across months")
    @MainActor
    func weekViewMovesByWeek() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 1, hour: 12)
        let thisWeek = try harness.makeEvent(projectID: project.project.id, title: "Diese Woche", start: try gridDate(calendar, 2026, 9, 29, hour: 9))
        let nextWeek = try harness.makeEvent(projectID: project.project.id, title: "Nächste Woche", start: try gridDate(calendar, 2026, 10, 6, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.setViewMode(.week)
        #expect(model.agendaDays.flatMap(\.entries).map(\.occurrence.eventID) == [thisWeek.id])
        #expect(model.isShowingCurrentPeriod)

        model.showNextPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 10, 8)))
        #expect(model.agendaDays.flatMap(\.entries).map(\.occurrence.eventID) == [nextWeek.id])
        #expect(model.isShowingCurrentPeriod == false)

        model.showPreviousPeriod()
        model.showPreviousPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 9, 24)))
        #expect(model.displayedMonth == (try gridDate(calendar, 2026, 9, 1)))

        model.showCurrentPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 10, 1)))
        #expect(model.displayedMonth == (try gridDate(calendar, 2026, 10, 1)))
    }

    @Test("after choosing another day in the shown month or week, today can be returned to")
    @MainActor
    func todayIsReachableAfterChoosingAnotherDay() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 7, hour: 12)
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        #expect(model.isShowingToday)

        model.select(day: try gridDate(calendar, 2026, 10, 20))
        #expect(model.isShowingCurrentPeriod)
        #expect(model.isShowingToday == false)
        model.showCurrentPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 10, 7)))
        #expect(model.isShowingToday)

        model.setViewMode(.week)
        model.select(day: try gridDate(calendar, 2026, 10, 9))
        #expect(model.isShowingCurrentPeriod)
        #expect(model.isShowingToday == false)
        model.showCurrentPeriod()
        #expect(model.isShowingToday)
    }

    @Test("moving by a month selects its first day, and today in the current month")
    @MainActor
    func monthMoveCarriesTheSelection() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 7, hour: 12)
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)

        model.showNextPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 11, 1)))
        model.showPreviousPeriod()
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 10, 7)))
    }

    @Test("in the week view the grid and the list cover the same seven days")
    @MainActor
    func weekGridAndListCoverTheSameDays() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 1, hour: 12)
        _ = try harness.makeEvent(projectID: project.project.id, title: "Montag", start: try gridDate(calendar, 2026, 9, 28, hour: 9))
        _ = try harness.makeEvent(projectID: project.project.id, title: "Nächste Woche", start: try gridDate(calendar, 2026, 10, 5, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        model.setViewMode(.week)
        let sunday = gridTask(title: "Sonntag", dueAt: try gridDate(calendar, 2026, 10, 4))

        let page = model.page(tasks: [sunday])

        let gridDays = page.weeks.flatMap { $0 }
        #expect(gridDays.map(\.day) == (try (0..<7).map { try gridDate(calendar, 2026, 9, 28 + $0) }))
        #expect(page.days.map(\.day) == gridDays.filter(\.hasItems).map(\.day))
        #expect(page.days.map(\.day) == [try gridDate(calendar, 2026, 9, 28), try gridDate(calendar, 2026, 10, 4)])
    }

    @Test("selecting a day of a neighbouring month shows that month")
    @MainActor
    func selectingDayOfNeighbouringMonthShowsIt() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 7, hour: 12)
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        #expect(model.selectedDay == (try gridDate(calendar, 2026, 10, 7)))

        model.select(day: try gridDate(calendar, 2026, 9, 29, hour: 14))

        #expect(model.selectedDay == (try gridDate(calendar, 2026, 9, 29)))
        #expect(model.displayedMonth == (try gridDate(calendar, 2026, 9, 1)))
    }

    @Test("the page joins the grid, the list and the due tasks of the shown month")
    @MainActor
    func pageJoinsGridListAndTasks() throws {
        let calendar = gridCalendar()
        let harness = try BoardSessionTestHarness()
        let project = try harness.createProject(title: "Alpha")
        let now = try gridDate(calendar, 2026, 10, 7, hour: 12)
        _ = try harness.makeEvent(projectID: project.project.id, title: "Im Raster, nicht in der Liste", start: try gridDate(calendar, 2026, 9, 29, hour: 9))
        let model = BoardCalendarModel(session: harness.session, calendar: calendar, now: { now })
        model.sync(projectID: project.project.id, workspaceEpoch: 1)
        let task = gridTask(title: "Pressekit", dueAt: try gridDate(calendar, 2026, 10, 8))

        let page = model.page(tasks: [task])

        #expect(page.weeks.count == 5)
        #expect(page.days.map(\.day) == [try gridDate(calendar, 2026, 10, 8)])
        #expect(page.days.first?.tasks.map(\.id) == [task.id])
        let september29 = try #require(page.weeks.flatMap { $0 }.first { $0.day == (try? gridDate(calendar, 2026, 9, 29)) })
        #expect(september29.eventCount == 1)
        #expect(september29.isInDisplayedMonth == false)
    }
}

private func gridCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
    calendar.firstWeekday = 2
    calendar.minimumDaysInFirstWeek = 4
    return calendar
}

private func gridDate(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, hour: Int = 0) throws -> Date {
    try #require(calendar.date(from: DateComponents(timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour)))
}

private func gridEvent(title: String, start: Date) -> CalendarEventValue {
    CalendarEventValue(
        id: UUID(),
        title: title,
        details: nil,
        startsAt: start,
        endsAt: start.addingTimeInterval(3_600),
        isAllDay: false,
        recurrenceValue: nil,
        createdAt: start,
        modifiedAt: start,
        projectID: UUID()
    )
}

private func gridTask(
    title: String,
    dueAt: Date?,
    priority: TaskPriority = .none,
    completedAt: Date? = nil,
    details: String? = nil
) -> WorkspaceTaskValue {
    WorkspaceTaskValue(
        id: UUID(),
        title: title,
        details: details,
        priority: priority,
        dueAt: dueAt,
        completedAt: completedAt,
        sortOrder: 0,
        createdAt: Date(timeIntervalSince1970: 0),
        modifiedAt: Date(timeIntervalSince1970: 0),
        projectID: nil,
        columnID: nil
    )
}
