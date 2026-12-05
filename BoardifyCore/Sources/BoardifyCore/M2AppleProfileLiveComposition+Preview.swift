#if DEBUG
import Foundation
import SwiftData

extension M2AppleProfileLiveComposition {
    /// A workspace for SwiftUI previews and design review. It lives in a fresh temporary
    /// directory in the local profile, without Keychain, iCloud or CloudKit, and holds sample
    /// content around the current time. It never reaches the system integrations, and what the
    /// window and the quick capture remember stays in memory. It is never part of a release
    /// build and never touches real data.
    public static func makePreview(
        calendar: Calendar = .current,
        english: Bool = false,
        rootDirectory root: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BoardifyPreview-\(UUID().uuidString)", isDirectory: true)
    ) throws -> M2AppleProfileLiveComposition {
        let stores = PreviewStores(directory: root)
        let composition = try M2AppleProfileLiveComposition(
            rootDirectory: root,
            todaySnapshotStore: TodaySnapshotStore(rootDirectory: root.appendingPathComponent("Widget", isDirectory: true)),
            sessionStore: PreviewSessionStore(),
            credentialChecker: PreviewCredentialChecker(),
            iCloudChecker: PreviewICloudChecker(),
            notifier: PreviewAccountChangeNotifier(),
            canonicalWorkspaceStore: CanonicalAppleWorkspaceStore(gateway: PreviewCanonicalGateway()),
            profileSessionProvider: { kind in try stores.container(for: kind) },
            integratesWithSystem: false,
            projectSelectionStore: MemoryBoardProjectSelectionStore(),
            taskCaptureProjectMemory: MemoryTaskCaptureProjectMemory()
        )
        try PreviewSampleContent(board: composition.profileSession.repositories.board, calendar: calendar, english: english).fill()
        return composition
    }
}

/// The launch week of a solo founder, as in the design drafts: overdue and due tasks,
/// two events today, subtasks, tags and notes.
@MainActor
private struct PreviewSampleContent {
    let board: BoardRepository
    let calendar: Calendar
    let english: Bool
    private let now = Date()

    /// The sample content is German; store screenshots of the English app need it in English.
    private func t(_ german: String, _ english: String) -> String {
        self.english ? english : german
    }

    func fill() throws {
        let launch = try project("Starboard Launch")
        let website = try project("Website Relaunch")
        let client = try project(t("Kundenprojekt Nordlicht", "Client Project Northlight"))
        let taxes = try project(t("Steuer 2026", "Taxes 2026"))

        let tagLaunch = try board.createTag(name: "launch", colorValue: BoardTagColor.orange.rawValue)
        let tagDesign = try board.createTag(name: "design", colorValue: BoardTagColor.purple.rawValue)
        let tagTexts = try board.createTag(name: t("texte", "copy"), colorValue: BoardTagColor.blue.rawValue)

        let screenshots = try task(in: launch, column: 1, t("App-Store-Screenshots finalisieren", "Finalize App Store screenshots"), .high, dueInDays: -1)
        try subtasks(screenshots, [t("Gerät-Rahmen auswählen", "Pick device frames"), t("Heute-Screen hell", "Today screen, light"), t("Heute-Screen dunkel", "Today screen, dark"), t("Board-Screen", "Board screen"), t("Englische Texte", "English copy")], done: 2)
        try tags(screenshots, [tagLaunch, tagDesign])
        try attachments(screenshots, ["screens-v3.zip"])
        _ = try board.setTaskDetails(
            id: screenshots.id,
            details: t("Alle 6,7\"-Screens in Deutsch und Englisch exportieren. Dunkelmodus-Variante nicht vergessen.", "Export all 6.7\" screens in German and English. Don't forget the dark mode variant.")
        )
        let onboarding = try task(in: launch, column: 1, t("Onboarding-Texte kürzen", "Shorten onboarding copy"), .medium, dueInDays: 2)
        try subtasks(onboarding, [t("Willkommen", "Welcome"), t("Profil", "Profile"), "Backup"], done: 0)
        try tags(onboarding, [tagTexts])
        let testFlight = try task(in: launch, column: 1, t("TestFlight-Build 1.0 (48) verteilen", "Distribute TestFlight build 1.0 (48)"), .low, dueInDays: 5)
        try attachments(testFlight, ["Release-Notes.txt", t("Testgruppen.csv", "Test-groups.csv")])
        let presskit = try task(in: launch, column: 0, t("Pressekit zusammenstellen", "Put together the press kit"), .medium, dueInDays: 3)
        try tags(presskit, [tagLaunch])
        let pricing = try task(in: launch, column: 0, t("Preisseite finalisieren", "Finalize the pricing page"), .high, dueInDays: 4)
        try subtasks(pricing, [t("Preise festlegen", "Set prices"), t("Texte", "Copy"), t("Vergleich", "Comparison"), t("Freigabe", "Sign-off")], done: 1)
        _ = try task(in: launch, column: 0, t("Support-Adresse einrichten", "Set up the support address"), .low, dueInDays: nil)
        _ = try task(in: launch, column: 0, t("Backup-Strategie testen", "Test the backup strategy"), .low, dueInDays: 0)
        let pressText = try task(in: launch, column: 0, t("Pressetext Korrektur lesen", "Proofread the press release"), .none, dueInDays: 0)
        _ = try board.setTaskCompleted(id: pressText.id, isCompleted: true)
        let icons = try task(in: launch, column: 0, t("Icon-Varianten exportieren", "Export icon variants"), .none, dueInDays: -1)
        _ = try board.setTaskCompleted(id: icons.id, isCompleted: true)

        _ = try task(in: website, column: 0, t("Newsletter September planen", "Plan the September newsletter"), .medium, dueInDays: 0)
        _ = try task(in: website, column: 1, t("Startseite überarbeiten", "Rework the home page"), .high, dueInDays: 6)
        _ = try task(in: client, column: 0, t("Rechnung an Nordlicht senden", "Send invoice to Northlight"), .medium, dueInDays: -2)
        _ = try task(in: client, column: 1, t("Workshop vorbereiten", "Prepare the workshop"), .low, dueInDays: 8)
        _ = try task(in: taxes, column: 0, t("Belege Q3 sortieren", "Sort Q3 receipts"), .medium, dueInDays: 3)

        let nextStart = upcomingStart(minutesAhead: 40)
        _ = try board.createEvent(
            projectID: taxes.project.id,
            title: t("Call mit Steuerberaterin", "Call with tax advisor"),
            details: t("FaceTime · Belege Q3 bereitlegen", "FaceTime · have Q3 receipts ready"),
            startsAt: nextStart,
            endsAt: nextStart.addingTimeInterval(45 * 60),
            isAllDay: false
        )
        let laterStart = upcomingStart(minutesAhead: 5 * 60)
        _ = try board.createEvent(
            projectID: website.project.id,
            title: t("Design-Review Website", "Website design review"),
            details: nil,
            startsAt: laterStart,
            endsAt: laterStart.addingTimeInterval(60 * 60),
            isAllDay: false,
            recurrence: .weekly
        )
        // All day over two days, next to a due task, so the calendar shows every kind of row.
        let fairStart = calendar.date(byAdding: .day, value: 6, to: calendar.startOfDay(for: now)) ?? now
        _ = try board.createEvent(
            projectID: website.project.id,
            title: t("Messe Dortmund", "Trade fair Dortmund"),
            details: nil,
            startsAt: fairStart,
            endsAt: calendar.date(byAdding: .day, value: 1, to: fairStart) ?? fairStart,
            isAllDay: true
        )

        let checklist = try board.createNote(
            projectID: launch.project.id,
            title: t("Launch-Checkliste", "Launch checklist"),
            markdown: t(
                """
                # Launch-Checkliste

                Alles, was vor dem Einreichen bei App Store Connect fertig sein muss.

                - [x] Screenshots DE
                - [ ] Screenshots EN
                - [ ] Pressekit an 12 Kontakte
                - [ ] Review-Prompt nach dem 3. Start
                """,
                """
                # Launch checklist

                Everything that has to be done before submitting to App Store Connect.

                - [x] Screenshots DE
                - [ ] Screenshots EN
                - [ ] Press kit to 12 contacts
                - [ ] Review prompt after the 3rd launch
                """
            )
        )
        let pressNote = try board.createNote(
            projectID: launch.project.id,
            title: t("Pressetext Entwurf", "Press release draft"),
            markdown: t("**Starboard 1.0** ist das Planungstool für Solo-Gründer: Heute-Ansicht, Kanban-Boards, Notizen und Kalender in einer App.", "**Starboard 1.0** is the planning tool for solo founders: Today view, Kanban boards, notes and calendar in one app.")
        )
        _ = try board.assignTag(noteID: checklist.id, tagID: tagLaunch.id)
        _ = try board.assignTag(noteID: pressNote.id, tagID: tagLaunch.id)
        _ = try board.assignTag(noteID: pressNote.id, tagID: tagTexts.id)
        _ = try board.createNote(
            projectID: launch.project.id,
            title: t("Ideen für 1.1", "Ideas for 1.1"),
            markdown: t("## Vielleicht\n\n- Wiederkehrende Aufgaben\n- Fokus-Timer im Widget", "## Maybe\n\n- Recurring tasks\n- Focus timer in the widget")
        )
        _ = try board.createNote(
            projectID: taxes.project.id,
            title: t("Gespräch Steuerberaterin", "Tax advisor meeting"),
            markdown: t("Kleinunternehmer-Regelung prüfen, Belege Q3 bis 10. Okt.", "Check the small business rule, Q3 receipts by Oct 10.")
        )
    }

    private func project(_ title: String) throws -> BoardGraphValue {
        try board.createProject(
            title: title,
            details: nil,
            columnTitles: BoardDefaultColumnTitles(first: t("Offen", "To do"), second: t("In Arbeit", "In progress"), completion: t("Erledigt", "Done"))
        )
    }

    private func task(
        in graph: BoardGraphValue,
        column: Int,
        _ title: String,
        _ priority: TaskPriority,
        dueInDays: Int?
    ) throws -> WorkspaceTaskValue {
        try board.createTask(
            projectID: graph.project.id,
            columnID: graph.columns[column].id,
            title: title,
            details: nil,
            priority: priority,
            dueOn: dueInDays.flatMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) }
        )
    }

    private func subtasks(_ task: WorkspaceTaskValue, _ titles: [String], done: Int) throws {
        for (index, title) in titles.enumerated() {
            let subtask = try board.createSubtask(taskID: task.id, title: title)
            if index < done {
                _ = try board.setSubtaskCompleted(id: subtask.id, isCompleted: true)
            }
        }
    }

    /// Small text files stand in for real attachments, so cards show their count.
    private func attachments(_ task: WorkspaceTaskValue, _ fileNames: [String]) throws {
        for fileName in fileNames {
            try board.addAttachment(to: .task(task.id), fileName: fileName, mediaType: "text/plain", data: Data(fileName.utf8))
        }
    }

    private func tags(_ task: WorkspaceTaskValue, _ tags: [TagValue]) throws {
        for tag in tags {
            _ = try board.assignTag(taskID: task.id, tagID: tag.id)
        }
    }

    /// A start later today on a five-minute mark, so Today shows it as coming up; late in the
    /// day it stays just before midnight.
    private func upcomingStart(minutesAhead: Int) -> Date {
        let target = now.addingTimeInterval(TimeInterval(minutesAhead * 60))
        let minute = calendar.component(.minute, from: target)
        let rounded = calendar.date(byAdding: .minute, value: (5 - minute % 5) % 5, to: target) ?? target
        let latest = calendar.date(bySettingHour: 23, minute: 0, second: 0, of: now) ?? now
        return min(rounded, latest)
    }
}

/// One store per kind in the preview's own directory, opened once and reused. Previews keep
/// files instead of memory: an in-memory store loses its connection in the preview process.
@MainActor
private final class PreviewStores {
    private let directory: URL
    private var containers: [WorkspaceStoreKind: ModelContainer] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    func container(for kind: WorkspaceStoreKind) throws -> ModelContainer {
        if let container = containers[kind] { return container }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = kind == .local ? "Local" : "Cloud"
        let container = try ModelContainer(
            for: BoardifySchemaV1_2.schema,
            configurations: [
                ModelConfiguration(
                    name,
                    schema: BoardifySchemaV1_2.schema,
                    url: directory.appendingPathComponent("\(name).store"),
                    cloudKitDatabase: .none
                ),
            ]
        )
        containers[kind] = container
        return container
    }
}

private final class PreviewSessionStore: AppleSessionStoring {
    func save(_ session: AppleSession) throws {}
    func loadSession() throws -> AppleSession? { nil }
    func removeSession() throws {}
}

private struct PreviewCredentialChecker: AppleCredentialStateChecking {
    func credentialState(for userIdentifier: String) async -> AppleCredentialState { .notFound }
}

private struct PreviewICloudChecker: CloudAccountStatusChecking {
    func accountAvailability() async -> DeviceICloudAvailability { .unavailable }
}

private final class PreviewAccountChangeNotifier: AccountChangeNotifying {
    func observeAccountChanges(_ callback: @escaping @MainActor @Sendable () -> Void) -> any CancellableObservation {
        PreviewObservation()
    }
}

private final class PreviewObservation: CancellableObservation {
    func cancel() {}
}

private struct PreviewCanonicalGateway: CanonicalAppleWorkspaceGateway {
    func fetchCanonicalRecord() async throws -> CanonicalAppleWorkspaceRecord? { nil }

    func saveCanonicalRecord(
        _ record: CanonicalAppleWorkspaceRecord,
        savePolicy: CanonicalAppleWorkspaceSavePolicy
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }

    func updateCanonicalTransferStatus(
        expectedProfileID: UUID,
        expectedStatus: ProfileTransferStatus,
        expectedFingerprint: WorkspaceSnapshotFingerprint?,
        expectedClaimID: UUID?,
        to newStatus: ProfileTransferStatus,
        transferSourceFingerprint: WorkspaceSnapshotFingerprint?,
        transferClaimID: UUID?,
        modifiedAt: Date
    ) async throws -> CanonicalAppleWorkspaceRecord {
        throw CanonicalAppleWorkspaceGatewayError.other
    }
}
#endif
