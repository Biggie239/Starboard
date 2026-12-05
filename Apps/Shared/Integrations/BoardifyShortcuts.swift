import AppIntents

/// Siri phrases in German and English (AppShortcuts.xcstrings). Every phrase names the app;
/// the phrases are a public contract once released.
struct BoardifyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "Aufgabe in \(.applicationName) hinzufügen",
                "Neue Aufgabe in \(.applicationName)",
            ],
            shortTitle: "Aufgabe hinzufügen",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: CompleteTaskIntent(),
            phrases: [
                "Aufgabe in \(.applicationName) erledigen",
            ],
            shortTitle: "Aufgabe erledigen",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: OpenTodayIntent(),
            phrases: [
                "Heute in \(.applicationName) öffnen",
                "Was steht heute in \(.applicationName) an",
            ],
            shortTitle: "Heute öffnen",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: OpenProjectIntent(),
            phrases: [
                "\(\.$target) in \(.applicationName) öffnen",
                "Projekt in \(.applicationName) öffnen",
            ],
            shortTitle: "Projekt öffnen",
            systemImageName: "folder"
        )
    }
}
