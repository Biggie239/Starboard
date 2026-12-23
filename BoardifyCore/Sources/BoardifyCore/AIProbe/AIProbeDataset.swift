#if DEBUG
import Foundation

/// The synthetic workspace of the M9 probe "Fragen an die eigenen Daten" (plan Slice 8). It follows
/// the Debug sample workspace (same projects and open tasks), adds twenty weeks of completed tasks
/// and long notes, and is built around a fixed reference time, so every run asks the model the
/// same questions about the same data. No personal content.
struct AIProbeDataset: Equatable, Sendable {
    struct Task: Equatable, Sendable {
        let id: String
        let title: String
        let project: String
        let priority: TaskPriority
        let dueOn: Date?
        let completedAt: Date?
    }

    struct Note: Equatable, Sendable {
        let id: String
        let title: String
        let project: String
        let body: String
    }

    let reference: Date
    let calendar: Calendar
    let projects: [String]
    let tasks: [Task]
    let notes: [Note]

    /// Wednesday, 11 November 2026, 09:00 in Berlin; weeks start on Monday.
    static func make() -> AIProbeDataset {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.locale = Locale(identifier: "de_DE")
        let reference = calendar.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 9)) ?? .now
        var builder = Builder(calendar: calendar, reference: reference)
        builder.fill()
        return AIProbeDataset(
            reference: reference,
            calendar: calendar,
            projects: Builder.projects,
            tasks: builder.tasks,
            notes: builder.notes
        )
    }

    func task(withID id: String) -> Task? {
        tasks.first { $0.id == id }
    }

    func note(withID id: String) -> Note? {
        notes.first { $0.id == id }
    }

    /// The text the model is told about the current day.
    var referenceDescription: String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EEEE, d. MMMM yyyy"
        return formatter.string(from: reference)
    }

    func dayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "EEE d.M.yyyy"
        return formatter.string(from: date)
    }
}

private struct Builder {
    static let launch = "Starboard Launch"
    static let website = "Website Relaunch"
    static let client = "Kundenprojekt Nordlicht"
    static let taxes = "Steuer 2026"
    static let projects = [launch, website, client, taxes]

    let calendar: Calendar
    let reference: Date
    var tasks: [AIProbeDataset.Task] = []
    var notes: [AIProbeDataset.Note] = []

    init(calendar: Calendar, reference: Date) {
        self.calendar = calendar
        self.reference = reference
    }

    mutating func fill() {
        // Open tasks, as in the Debug sample workspace. Nothing in the website project is overdue.
        open("App-Store-Screenshots finalisieren", Self.launch, .high, due: -1)
        open("Onboarding-Texte kürzen", Self.launch, .medium, due: 2)
        open("TestFlight-Build verteilen", Self.launch, .low, due: 5)
        open("Pressekit zusammenstellen", Self.launch, .medium, due: 3)
        open("Preisseite finalisieren", Self.launch, .high, due: 4)
        open("Support-Adresse einrichten", Self.launch, .low, due: nil)
        open("Backup-Strategie testen", Self.launch, .low, due: 0)
        open("Newsletter Dezember planen", Self.website, .medium, due: 0)
        open("Startseite überarbeiten", Self.website, .high, due: 6)
        open("Impressum aktualisieren", Self.website, .low, due: 12)
        open("Rechnung an Nordlicht senden", Self.client, .medium, due: -2)
        open("Workshop vorbereiten", Self.client, .low, due: 8)
        open("Angebot Phase 2 schreiben", Self.client, .high, due: 9)
        open("Belege Q3 sortieren", Self.taxes, .medium, due: 3)
        open("Umsatzsteuer-Voranmeldung Oktober", Self.taxes, .high, due: -3)

        // Completed this week (Monday) and twenty weeks back. Nothing was completed yesterday.
        done("Pressetext Korrektur lesen", Self.launch, .none, daysAgo: 2)
        done("Icon-Varianten exportieren", Self.launch, .none, daysAgo: 2)
        let pool: [(String, String, TaskPriority)] = [
            ("Kundentermin nachbereiten", Self.client, .medium),
            ("Blogartikel veröffentlichen", Self.website, .low),
            ("Fehlerbericht prüfen", Self.launch, .high),
            ("Belege scannen", Self.taxes, .low),
            ("Wochenplanung erstellen", Self.launch, .none),
            ("Bilder für Startseite auswählen", Self.website, .medium),
            ("Zwischenstand an Nordlicht schicken", Self.client, .medium),
            ("Kontoauszüge abgleichen", Self.taxes, .medium),
            ("Beta-Feedback sortieren", Self.launch, .high),
            ("Formular testen", Self.website, .low),
        ]
        var poolIndex = 0
        for week in 1...20 {
            let count = [3, 2, 4, 1, 3][week % 5]
            for slot in 0..<count {
                let (title, project, priority) = pool[poolIndex % pool.count]
                poolIndex += 1
                // Monday of the reference week minus `week` weeks, spread over the weekdays.
                let daysAgo = 2 + week * 7 - slot * 2
                done("\(title) (KW \(isoWeek(daysAgo: daysAgo)))", project, priority, daysAgo: daysAgo)
            }
        }

        note("Launch-Checkliste", Self.launch, """
        # Launch-Checkliste

        Alles, was vor dem Einreichen bei App Store Connect fertig sein muss.

        - [x] Screenshots Deutsch
        - [ ] Screenshots Englisch
        - [ ] Pressekit an zwölf Kontakte
        - [ ] Bewertungsdialog nach dem dritten Start
        - [ ] Datenschutzangaben im Store prüfen
        """)
        note("Gespräch Steuerberaterin", Self.taxes, """
        Termin am 4. November, 45 Minuten per FaceTime.

        Die Kleinunternehmerregelung gilt 2026 nicht mehr, weil der Umsatz über der Grenze liegt. Ab Januar \
        stellt jede Rechnung Umsatzsteuer aus. Die Voranmeldung läuft monatlich, die für Oktober ist noch offen.

        Belege für das dritte Quartal sollen bis Ende November sortiert und hochgeladen sein. Fehlende \
        Belege: Bahnfahrt nach Hamburg und die Rechnung für den Monitor.

        Für das Arbeitszimmer reicht die Pauschale. Eine Abschreibung für den neuen Rechner wird über drei \
        Jahre verteilt. Nächster Termin im Februar.
        """)
        note("Kundengespräch Nordlicht", Self.client, Self.clientMeeting)
        note("Ideen für 2.0", Self.launch, Self.ideas)
        note("Pressetext Entwurf", Self.launch, """
        **Starboard** ist das Planungstool für Solo-Gründer: Heute-Ansicht, Kanban-Boards, Notizen und \
        Kalender in einer App, ohne Abo und ohne Konto.
        """)
    }

    private mutating func open(_ title: String, _ project: String, _ priority: TaskPriority, due: Int?) {
        tasks.append(AIProbeDataset.Task(
            id: "A\(tasks.count + 1)",
            title: title,
            project: project,
            priority: priority,
            dueOn: due.flatMap { day(offset: $0) },
            completedAt: nil
        ))
    }

    private mutating func done(_ title: String, _ project: String, _ priority: TaskPriority, daysAgo: Int) {
        let completed = day(offset: -daysAgo).flatMap { calendar.date(byAdding: .hour, value: 15, to: $0) }
        tasks.append(AIProbeDataset.Task(
            id: "A\(tasks.count + 1)",
            title: title,
            project: project,
            priority: priority,
            dueOn: day(offset: -daysAgo),
            completedAt: completed
        ))
    }

    private mutating func note(_ title: String, _ project: String, _ body: String) {
        notes.append(AIProbeDataset.Note(id: "N\(notes.count + 1)", title: title, project: project, body: body))
    }

    private func day(offset: Int) -> Date? {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: reference))
    }

    private func isoWeek(daysAgo: Int) -> Int {
        day(offset: -daysAgo).map { calendar.component(.weekOfYear, from: $0) } ?? 0
    }

    // MARK: - Long notes

    static let clientMeeting: String = {
        let topics = [
            ("Ziele", "Nordlicht möchte die Terminbuchung für ihre drei Standorte zusammenführen. Bisher pflegt jeder Standort einen eigenen Kalender, was zu Doppelbuchungen führt."),
            ("Zeitplan", "Phase 1 endet im Dezember mit einem klickbaren Prototyp. Phase 2 soll im Februar starten, wenn das Angebot bis Mitte November vorliegt."),
            ("Budget", "Für Phase 2 stehen 18.000 Euro bereit. Reisekosten werden separat abgerechnet. Eine Anzahlung von dreißig Prozent ist vereinbart."),
            ("Ansprechpartner", "Frau Berger entscheidet über Inhalte, Herr Kaya über Technik. Rechnungen gehen an die Buchhaltung, nicht an Frau Berger."),
            ("Risiken", "Die bestehende Kundendatenbank ist schlecht gepflegt. Vor dem Import muss Nordlicht doppelte Einträge bereinigen."),
            ("Offene Fragen", "Ob die Buchung auch per Telefon-Assistent laufen soll, ist offen. Nordlicht prüft das intern bis zum Workshop."),
        ]
        return "# Kundengespräch Nordlicht\n\nGespräch am 3. November mit Frau Berger und Herrn Kaya.\n\n"
            + topics.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
            + "\n\n## Nächste Schritte\n\nRechnung für Phase 1 senden, Angebot für Phase 2 schreiben, Workshop am 19. November vorbereiten."
    }()

    /// Long enough that it does not fit the model's window in one piece.
    static let ideas: String = {
        let areas = [
            ("Eingang", "Lose Einfälle landen ohne Projekt in einem Eingang und werden später einsortiert."),
            ("Wiederkehrende Aufgaben", "Eine Karte kehrt nach dem Abhaken mit neuem Datum in ihre Ausgangsspalte zurück."),
            ("Wartet auf", "Karten, die auf jemand anderen warten, werden markiert und fallen aus der Heute-Ansicht."),
            ("Papierkorb", "Gelöschte Karten liegen dreißig Tage in einer Ablage und lassen sich zurückholen."),
            ("Kennzahlen", "Eine kleine Übersicht zeigt, wie viele Karten pro Woche erledigt werden und wie lange sie unterwegs sind."),
            ("Filter", "Gespeicherte Filter über alle Projekte, etwa alles mit hoher Priorität in dieser Woche."),
            ("Import", "Übernahme aus Trello, Todoist, CSV und Apples Erinnerungen."),
            ("Export", "Offene Formate: Markdown, CSV und eine Kalenderdatei."),
        ]
        var paragraphs: [String] = ["# Ideen für 2.0\n\nSammlung aus Rückmeldungen, Gesprächen und eigenen Notizen, nach Bereichen geordnet."]
        for round in 1...14 {
            for (area, idea) in areas {
                paragraphs.append("## \(area), Runde \(round)\n\n\(idea) In Runde \(round) kam dazu: Nutzer wünschen sich, dass \(area.lowercased()) auch auf dem iPhone schnell erreichbar ist, ohne zusätzliche Einstellungen, und dass bestehende Karten dabei nicht verändert werden. Offene Frage dieser Runde: Wie viel davon braucht 2.0 wirklich, und was kann warten?")
            }
        }
        return paragraphs.joined(separator: "\n\n")
    }()
}
#endif
