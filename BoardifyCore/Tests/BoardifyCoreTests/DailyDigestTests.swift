import Foundation
import Testing
@testable import BoardifyCore

struct DailyDigestPlannerTests {
    private let calendar = BoardTestCalendar.berlin
    private let scope = WorkspaceScope(kind: .local, workspaceID: UUID(uuidString: "8B2C2F4E-4F4B-4E8E-9D55-3E3C1A7F4B10") ?? UUID())

    @Test("each day with something due gets one digest at the chosen time; empty days get none")
    func onePerDayWithDueTasks() {
        let now = BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 8)
        let tasks = [
            task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 12)),
            task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 25)),
            task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 27)),
        ]

        let plan = DailyDigestPlanner.plan(tasks: tasks, scope: scope, time: .standard, now: now, calendar: calendar)

        #expect(plan.first?.fireDate == BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 9))
        #expect(plan.first?.dueCount == 2)
        #expect(plan.first?.overdueCount == 0)
        // From the 26th on, today's two open tasks count as overdue.
        #expect(plan[1].fireDate == BoardTestCalendar.date(calendar, 2026, 9, 26, hour: 9))
        #expect(plan[1].dueCount == 0)
        #expect(plan[1].overdueCount == 2)
        #expect(plan[2].dueCount == 1)
        #expect(plan[2].overdueCount == 2)
        #expect(plan.count == DailyDigestPlanner.dayCount)
    }

    @Test("a day without due or overdue tasks is left out")
    func quietDaysAreLeftOut() {
        let now = BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 8)
        let tasks = [task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 30))]

        let plan = DailyDigestPlanner.plan(tasks: tasks, scope: scope, time: .standard, now: now, calendar: calendar)

        #expect(plan.first?.fireDate == BoardTestCalendar.date(calendar, 2026, 9, 30, hour: 9))
        #expect(plan.count == 9, "The 30th and the eight days after it, until the 14-day window ends")
    }

    @Test("when today's time has passed the plan starts tomorrow")
    func startsTomorrowAfterTheTime() {
        let now = BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 10)
        let tasks = [task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 25))]

        let plan = DailyDigestPlanner.plan(tasks: tasks, scope: scope, time: .standard, now: now, calendar: calendar)

        #expect(plan.first?.fireDate == BoardTestCalendar.date(calendar, 2026, 9, 26, hour: 9))
        #expect(plan.first?.overdueCount == 1)
    }

    @Test("completed tasks and tasks without a date do not count")
    func onlyOpenDatedTasksCount() {
        let now = BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 8)
        let tasks = [
            task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 25), completed: true),
            task(dueOn: nil),
        ]

        #expect(DailyDigestPlanner.plan(tasks: tasks, scope: scope, time: .standard, now: now, calendar: calendar).isEmpty)
    }

    @Test("the time of day holds across the change to winter time")
    func timeHoldsAcrossDaylightSaving() {
        let now = BoardTestCalendar.date(calendar, 2026, 10, 24, hour: 8)
        let tasks = [task(dueOn: BoardTestCalendar.date(calendar, 2026, 10, 24))]
        let time = DailyDigestTime(hour: 7, minute: 30)

        let plan = DailyDigestPlanner.plan(tasks: tasks, scope: scope, time: time, now: now, calendar: calendar)

        for entry in plan {
            let parts = calendar.dateComponents([.hour, .minute], from: entry.fireDate)
            #expect(parts.hour == 7 && parts.minute == 30)
        }
        #expect(plan.first?.fireDate == BoardTestCalendar.date(calendar, 2026, 10, 25, hour: 7, minute: 30), "Today's 7:30 has passed")
        #expect(plan.count == DailyDigestPlanner.dayCount)
    }

    @Test("planned in another time zone, the digest comes at the chosen time on that zone's days")
    func planFollowsTheTimeZone() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        // Due at 1:00 in Berlin on 26 September: still the 25th in New York.
        let due = BoardTestCalendar.date(calendar, 2026, 9, 26, hour: 1)
        let now = BoardTestCalendar.date(newYork, 2026, 9, 25, hour: 8)

        let plan = DailyDigestPlanner.plan(tasks: [task(dueOn: due)], scope: scope, time: .standard, now: now, calendar: newYork)

        let first = try #require(plan.first)
        let parts = newYork.dateComponents([.day, .hour, .minute], from: first.fireDate)
        #expect(parts.day == 25 && parts.hour == 9 && parts.minute == 0)
        #expect(first.identifier.hasSuffix("2026-09-25"))
        #expect(first.dueCount == 1)
    }

    @Test("identifiers carry the workspace and the day")
    func identifiersCarryScopeAndDay() {
        let now = BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 8)
        let plan = DailyDigestPlanner.plan(
            tasks: [task(dueOn: BoardTestCalendar.date(calendar, 2026, 9, 25))],
            scope: scope, time: .standard, now: now, calendar: calendar
        )

        #expect(plan.first?.identifier == "boardify.digest.\(scope.stringValue).2026-09-25")
        #expect(plan.allSatisfy { $0.identifier.hasPrefix(DailyDigestPlanner.identifierPrefix) })
    }

    private func task(dueOn: Date?, completed: Bool = false) -> WorkspaceTaskValue {
        WorkspaceTaskValue(
            id: UUID(),
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueAt: dueOn,
            completedAt: completed ? dueOn : nil,
            sortOrder: 0,
            createdAt: .distantPast,
            modifiedAt: .distantPast,
            projectID: UUID(),
            columnID: UUID()
        )
    }
}

@MainActor
struct DailyDigestSchedulerTests {
    @Test("an allowed and enabled digest replaces the planned notifications of this device")
    func reschedulesWhenAllowed() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        try fixture.addTask(dueInDays: 0)
        fixture.center.pending = ["boardify.digest.old"]

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending == ["boardify.digest.old"])
        #expect(fixture.center.scheduled.isEmpty == false)
    }

    @Test("switched off or without permission, nothing stays planned")
    func clearsWhenOffOrNotAllowed() async throws {
        let fixture = try DigestFixture(permission: .denied)
        try fixture.addTask(dueInDays: 0)
        fixture.center.pending = ["boardify.digest.old"]

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending == ["boardify.digest.old"])
        #expect(fixture.center.scheduled.isEmpty)

        let off = try DigestFixture(permission: .allowed)
        try off.addTask(dueInDays: 0)
        off.settings.settings.isEnabled = false
        await off.scheduler.reschedule()
        #expect(off.center.scheduled.isEmpty)
    }

    @Test("a failed read keeps the digests that are planned")
    func failedReadKeepsThePlan() async throws {
        let fixture = try DigestFixture(permission: .allowed, readFails: true)
        fixture.center.pending = ["boardify.digest.old"]

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending.isEmpty)
        #expect(fixture.center.pending == ["boardify.digest.old"])
    }

    @Test("a failed planning keeps the digests that are planned")
    func failedPlanningKeepsThePlan() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        try fixture.addTask(dueInDays: 0)
        fixture.center.pending = ["boardify.digest.old"]
        fixture.center.schedulingFails = true

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending.isEmpty)
        #expect(fixture.center.pending.contains("boardify.digest.old"))
    }

    @Test("a digest planned again for the same day replaces the old one instead of being removed")
    func samedayDigestIsReplaced() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        try fixture.addTask(dueInDays: 0)
        await fixture.scheduler.reschedule()
        let planned = Set(fixture.center.pending)
        fixture.center.removedPending = []

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending.isEmpty)
        #expect(Set(fixture.center.pending) == planned)
    }

    @Test("while the gate refuses, the planned notifications stay as they are")
    func refusedGateLeavesPlanUnchanged() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        fixture.center.pending = ["boardify.digest.apple"]
        fixture.gateSource.hasStoredAppleSession = true
        fixture.gateSource.identityState = .temporarilyUnavailable

        await fixture.scheduler.reschedule()

        #expect(fixture.center.removedPending.isEmpty)
        #expect(fixture.center.scheduled.isEmpty)
    }

    @Test("the first due date set in the app asks for permission right away")
    func dueDateInAppAsksRightAway() async throws {
        let fixture = try DigestFixture(permission: .notDetermined)

        await fixture.scheduler.dueDateWasSet(fromApp: true)

        #expect(fixture.center.permissionRequests == 1)
        #expect(fixture.settings.permissionPromptPending == false)
    }

    @Test("a due date from Siri or the menu bar asks at the next activation instead")
    func dueDateFromIntegrationAsksLater() async throws {
        let fixture = try DigestFixture(permission: .notDetermined)

        await fixture.scheduler.dueDateWasSet(fromApp: false)
        #expect(fixture.center.permissionRequests == 0)
        #expect(fixture.settings.permissionPromptPending)

        await fixture.scheduler.appDidBecomeActive()
        #expect(fixture.center.permissionRequests == 1)
        #expect(fixture.settings.permissionPromptPending == false)
    }

    @Test("once decided, permission is never asked again")
    func decidedPermissionIsNotAskedAgain() async throws {
        let fixture = try DigestFixture(permission: .denied)

        await fixture.scheduler.dueDateWasSet(fromApp: true)

        #expect(fixture.center.permissionRequests == 0)
    }

    @Test("the activation that asks the pending question plans once")
    func activationWithPendingQuestionPlansOnce() async throws {
        let fixture = try DigestFixture(permission: .notDetermined)
        try fixture.addTask(dueInDays: 0)
        fixture.settings.permissionPromptPending = true

        await fixture.scheduler.appDidBecomeActive()

        #expect(fixture.center.permissionRequests == 1)
        #expect(fixture.center.scheduleCalls == 1)
    }

    @Test("a pending question that was answered elsewhere is dropped")
    func answeredPendingQuestionIsDropped() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        fixture.settings.permissionPromptPending = true

        await fixture.scheduler.appDidBecomeActive()

        #expect(fixture.center.permissionRequests == 0)
        #expect(fixture.settings.permissionPromptPending == false)
    }

    @Test("changes saved during the pause are planned together")
    func changesDuringThePauseArePlannedTogether() async throws {
        let fixture = try DigestFixture(permission: .allowed)
        let events = fixture.harness.session.changeFeed.events(bufferingPolicy: .bufferingNewest(1))
        let pauses = PauseCounter()
        let run = Task { @MainActor in
            await fixture.scheduler.run(events: events) { _ in
                pauses.count += 1
                guard pauses.count == 1 else { return }
                // A burst of saves while the first pause runs.
                for days in 1...3 {
                    try? fixture.addTask(dueInDays: days)
                }
            }
        }
        defer { run.cancel() }

        try fixture.addTask(dueInDays: 0)
        var attempts = 0
        while attempts < 2_000 {
            attempts += 1
            await Task.yield()
        }

        // One plan for the first change, one for everything saved during its pause.
        #expect(pauses.count == 2)
        #expect(fixture.center.scheduleCalls == 2)
        #expect(fixture.center.lastScheduled.last?.overdueCount == 4)
    }
}

@MainActor
private final class PauseCounter {
    var count = 0
}

@MainActor
private struct DigestFixture {
    let harness: BoardSessionTestHarness
    let gateSource: DigestGateSource
    let settings: MemoryDailyDigestSettingsStore
    let center: DigestCenterDouble
    let scheduler: DailyDigestScheduler

    init(permission: NotificationPermission, readFails: Bool = false) throws {
        harness = try BoardSessionTestHarness()
        gateSource = DigestGateSource(session: harness.session)
        settings = MemoryDailyDigestSettingsStore()
        center = DigestCenterDouble(permission: permission)
        let calendar = BoardTestCalendar.berlin
        let session = harness.session
        scheduler = DailyDigestScheduler(
            session: harness.session,
            gate: IntegrationWorkspaceGate(source: gateSource, timeout: .zero),
            settings: settings,
            center: center,
            now: { BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 8) },
            calendar: calendar,
            loadTasks: {
                if readFails { throw DigestReadFailure() }
                return try session.repositories.board.fetchAllTasks()
            }
        )
    }

    func addTask(dueInDays days: Int) throws {
        let project = try harness.createProject(title: "Projekt")
        let column = try #require(project.columns.first)
        let calendar = BoardTestCalendar.berlin
        _ = try harness.board.createTask(
            projectID: project.project.id,
            columnID: column.id,
            title: "Aufgabe",
            details: nil,
            priority: .none,
            dueOn: calendar.date(byAdding: .day, value: days, to: BoardTestCalendar.date(calendar, 2026, 9, 25, hour: 12))
        )
    }
}

private struct DigestReadFailure: Error {}

@MainActor
private final class DigestCenterDouble: DailyDigestNotificationCenter {
    var permission: NotificationPermission
    var permissionRequests = 0
    var pending: [String] = []
    var removedPending: [String] = []
    var scheduled: [DailyDigestEntry] = []
    var scheduleCalls = 0
    var lastScheduled: [DailyDigestEntry] = []
    var schedulingFails = false

    init(permission: NotificationPermission) {
        self.permission = permission
    }

    func currentPermission() async -> NotificationPermission {
        permission
    }

    func requestPermission() async -> NotificationPermission {
        permissionRequests += 1
        permission = .allowed
        return permission
    }

    func pendingDigestIdentifiers() async -> [String] {
        pending
    }

    func removePending(_ identifiers: [String]) {
        removedPending += identifiers
        pending.removeAll { identifiers.contains($0) }
    }

    /// Like the system: a request with a planned identifier replaces the planned one.
    func schedule(_ entries: [DailyDigestEntry]) async throws {
        struct ScheduleFailure: Error {}
        if schedulingFails { throw ScheduleFailure() }
        scheduled += entries
        scheduleCalls += 1
        lastScheduled = entries
        for entry in entries where pending.contains(entry.identifier) == false {
            pending.append(entry.identifier)
        }
    }
}

/// Answers like a settled local profile without Apple session unless a test says otherwise.
@MainActor
private final class DigestGateSource: IntegrationGateSource {
    private let session: ProfileSession
    var selection = ProfileSelection.apple
    var hasStoredAppleSession = false
    var hasSettledFirstCheck = true
    var identityState = AppleProfileGateState.local

    init(session: ProfileSession) {
        self.session = session
    }

    var activeScope: WorkspaceScope? {
        session.activeScope
    }
}
