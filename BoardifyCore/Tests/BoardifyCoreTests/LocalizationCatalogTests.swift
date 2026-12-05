import Foundation
import Testing

struct LocalizationCatalogTests {
    @Test("the shared diagnosis catalog contains an English translation for every German source")
    func everyDiagnosisStringHasEnglishTranslation() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Configuration/Localization/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let catalog = try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let strings = try #require(catalog["strings"] as? [String: Any])

        for source in diagnosisSourceStrings {
            let entry = try #require(strings[source] as? [String: Any], "Missing catalog entry: \(source)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            let english = try #require(localizations["en"] as? [String: Any], "Missing English translation: \(source)")
            let stringUnit = try #require(english["stringUnit"] as? [String: Any])
            let value = try #require(stringUnit["value"] as? String)
            #expect(!value.isEmpty)
        }
    }

    @Test("each widget bundle contains its Today texts in German and English")
    func eachWidgetBundleContainsCompleteMetadataLocalization() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let expectations = [
            (path: "Widgets/iOS/Localizable.xcstrings", targetName: "Boardify-iOS-Widget", platformSources: iOSWidgetOnlySourceStrings),
            (path: "Widgets/macOS/Localizable.xcstrings", targetName: "Boardify-macOS-Widget", platformSources: [])
        ]
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)

        for expectation in expectations {
            let data = try Data(contentsOf: projectRootURL.appendingPathComponent(expectation.path))
            let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let strings = try #require(catalog["strings"] as? [String: Any])

            for source in widgetMetadataSourceStrings {
                #expect(try localizedValue(for: source, language: "de", in: strings) == source)
            }
            for source in widgetMetadataSourceStrings + widgetTextSourceStrings + expectation.platformSources {
                #expect(try localizedValue(for: source, language: "en", in: strings).isEmpty == false)
            }
            #expect(strings["Boardify Fundament"] == nil, "The M1 probe texts are gone")
            #expect(project.membership(ofFileAt: expectation.path) == ["\(expectation.targetName)/resources"])
        }
    }

    /// Without the compiler, Xcode guesses `%@` for numbers and marks the real entries stale.
    @Test("the compiler extracts the texts for the catalogs")
    func compilerExtractsStrings() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        #expect(project.projectBuildSettings["SWIFT_EMIT_LOC_STRINGS"] as? String == "YES")
    }

    // Checks only keys already in the catalog. A new text reaches the catalog with a build
    // in Xcode; `xcodebuild` alone does not add it.
    @Test("every active app catalog entry has an English translation")
    func everyActiveAppCatalogEntryHasEnglishTranslation() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Configuration/Localization/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let catalog = try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let strings = try #require(catalog["strings"] as? [String: Any])

        let untranslated = strings.compactMap { key, value -> String? in
            guard let entry = value as? [String: Any] else { return key }
            if entry["shouldTranslate"] as? Bool == false { return nil }
            if entry["extractionState"] as? String == "stale" { return nil }
            let localizations = entry["localizations"] as? [String: Any]
            guard let english = localizations?["en"] as? [String: Any] else { return key }
            if english["variations"] != nil { return nil }
            let stringUnit = english["stringUnit"] as? [String: Any]
            let value = stringUnit?["value"] as? String ?? ""
            return value.isEmpty ? key : nil
        }
        #expect(untranslated.isEmpty, "Missing English translations: \(untranslated.sorted())")
    }

    // A convention for the catalog files: no entry carries the stale mark. The mark alone does
    // not prove an entry unused (with extraction off, an export marks active texts too), so
    // before removing one, check its call sites, interpolated and indirect ones included.
    @Test("no catalog keeps an entry marked stale")
    func noCatalogKeepsStaleEntries() throws {
        for path in allCatalogPaths {
            let strings = try catalogStrings(at: path)
            let stale = strings.compactMap { key, value -> String? in
                (value as? [String: Any])?["extractionState"] as? String == "stale" ? key : nil
            }
            #expect(stale.isEmpty, "Stale entries in \(path): \(stale.sorted())")
        }
    }

    @Test("texts that count a noun have a singular and a plural in German and English")
    func countedNounsHavePluralVariants() throws {
        let strings = try catalogStrings(at: "Configuration/Localization/Localizable.xcstrings")
        for source in countedNounSourceStrings {
            let entry = try #require(strings[source] as? [String: Any], "Missing catalog entry: \(source)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for language in ["de", "en"] {
                let localization = try #require(localizations[language] as? [String: Any], "Missing \(language): \(source)")
                let variations = try #require(localization["variations"] as? [String: Any], "No plural in \(language): \(source)")
                let plural = try #require(variations["plural"] as? [String: Any])
                for category in ["one", "other"] {
                    let variant = try #require(plural[category] as? [String: Any], "No \(category) in \(language): \(source)")
                    let stringUnit = try #require(variant["stringUnit"] as? [String: Any])
                    let value = try #require(stringUnit["value"] as? String)
                    #expect(value.contains("%lld"), "\(language) \(category) keeps the count: \(source)")
                }
            }
        }
    }

    // Two numbers, one noun: the noun follows the total, so only the second argument varies.
    @Test("progress texts follow their total in German and English")
    func progressTextsVaryByTheirTotal() throws {
        let strings = try catalogStrings(at: "Configuration/Localization/Localizable.xcstrings")
        let expectations = [
            (source: "%lld von %lld Schritten erledigt", de: ("Schritt", "Schritten"), en: ("step", "steps")),
            (source: "%lld von %lld Punkten erledigt", de: ("Punkt", "Punkten"), en: ("item", "items")),
        ]
        for expectation in expectations {
            let entry = try #require(strings[expectation.source] as? [String: Any], "Missing catalog entry: \(expectation.source)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for (language, nouns) in [("de", expectation.de), ("en", expectation.en)] {
                let localization = try #require(localizations[language] as? [String: Any], "Missing \(language): \(expectation.source)")
                let template = try #require((localization["stringUnit"] as? [String: Any])?["value"] as? String)
                #expect(template.contains("%1$lld"), "\(language) keeps the first count: \(template)")
                let substitutions = try #require(localization["substitutions"] as? [String: Any])
                let total = try #require(substitutions["total"] as? [String: Any], "No total in \(language): \(expectation.source)")
                #expect(total["argNum"] as? Int == 2)
                #expect(total["formatSpecifier"] as? String == "lld")
                let variations = try #require(total["variations"] as? [String: Any])
                let plural = try #require(variations["plural"] as? [String: Any])
                for (category, noun) in [("one", nouns.0), ("other", nouns.1)] {
                    let variant = try #require(plural[category] as? [String: Any], "No \(category) in \(language): \(expectation.source)")
                    let stringUnit = try #require(variant["stringUnit"] as? [String: Any])
                    #expect(stringUnit["value"] as? String == "%arg \(noun)")
                }
            }
        }
    }

    // `Text("Jetzt \(row.current), im Backup \(row.backup)")` with two `Int` values looks up
    // "Jetzt %lld, im Backup %lld". The text export lists it as "%@" and so reported it as
    // missing (B-007); this is the key the restore summary uses at runtime.
    @Test("the restore comparison is translated under the key SwiftUI looks up")
    func restoreComparisonIsTranslated() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Configuration/Localization/Localizable.xcstrings")
        let data = try Data(contentsOf: catalogURL)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])

        let english = try localizedValue(for: "Jetzt %lld, im Backup %lld", language: "en", in: strings)
        #expect(english.contains("%1$lld") && english.contains("%2$lld"), "English keeps both counts: \(english)")
    }

    @Test("both apps ship the App Shortcuts catalog, and every Siri phrase names the app in English")
    func appShortcutCatalogIsCompleteInBothApps() throws {
        let projectRootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: projectRootURL.appendingPathComponent("Configuration/Localization/AppShortcuts.xcstrings"))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])

        #expect(Set(strings.keys) == Set(appShortcutPhrases))
        for phrase in appShortcutPhrases {
            let english = try localizedValue(for: phrase, language: "en", in: strings)
            #expect(english.contains("${applicationName}"), "Siri drops a phrase without the app name: \(phrase)")
            if phrase.contains("${target}") {
                #expect(english.contains("${target}"))
            }
        }

        let project = try XcodeProjectFile(projectRootURL: projectRootURL)
        let membership = project.membership(ofFileAt: "Configuration/Localization/AppShortcuts.xcstrings")
        #expect(Set(membership) == ["Boardify-iOS/resources", "Boardify-macOS/resources"])
    }
}

private let allCatalogPaths = [
    "Configuration/Localization/Localizable.xcstrings",
    "Configuration/Localization/AppShortcuts.xcstrings",
    "Widgets/iOS/Localizable.xcstrings",
    "Widgets/macOS/Localizable.xcstrings",
]

/// Keys whose noun changes with the count; "1 Aufgaben" must not appear.
private let countedNounSourceStrings = [
    "%lld ANHANG",
    "%lld Anhänge",
    "%lld Aufgaben",
    "%lld Aufgaben überfällig",
    "%lld Tage überfällig",
    "%lld Termine",
    "%lld WÖRTER",
    "Heute fällig: %lld Aufgaben",
    "Es gibt %lld lokale Einträge. Du kannst sie einmalig in den Apple-Workspace kopieren oder ohne Übernahme starten. Das lokale Original bleibt erhalten.",
]

private func catalogStrings(at path: String) throws -> [String: Any] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(path)
    let catalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    return try #require(catalog["strings"] as? [String: Any])
}

private func localizedValue(
    for source: String,
    language: String,
    in strings: [String: Any]
) throws -> String {
    let entry = try #require(strings[source] as? [String: Any], "Missing catalog entry: \(source)")
    let localizations = try #require(entry["localizations"] as? [String: Any])
    let localization = try #require(localizations[language] as? [String: Any], "Missing \(language) translation: \(source)")
    let stringUnit = try #require(localization["stringUnit"] as? [String: Any])
    return try #require(stringUnit["value"] as? String)
}

/// Widget name and description; the compiler does not extract them, so they are kept by hand.
private let widgetMetadataSourceStrings = [
    "Heute",
    "Überfällige und heute fällige Aufgaben und Termine.",
]

private let widgetTextSourceStrings = [
    "Öffne Starboard, um „Heute“ zu sehen.",
    "Öffne Starboard, um „Heute“ zu aktualisieren.",
    "Nichts fällig",
    "%lld heute fällig",
    "%lld überfällig",
    "%lld heute fällig · %lld überfällig",
    "%lld fällig",
    "%lld fällig · %lld überfällig",
    "+%lld weitere",
    "Nächster Termin %@",
    "Termin bis %@",
    "ÜBERFÄLLIG",
    "Überfällig · %@",
    "TERMINE HEUTE",
    "FÄLLIG HEUTE",
    "Ganztägig",
    "Für heute ist nichts geplant",
]

/// The check-off exists only in the iPhone and iPad widget; its App Intent texts are kept
/// by hand because the compiler does not extract them.
private let iOSWidgetOnlySourceStrings = [
    "„%@“ als erledigt markieren",
    "Aufgabe erledigen",
    "Aufgabe",
    "Profil",
    "Öffne Starboard, um die Aufgabe zu erledigen.",
]

/// The Siri phrases of `BoardifyShortcuts`, as the App Shortcuts catalog keys them.
private let appShortcutPhrases = [
    "Aufgabe in ${applicationName} hinzufügen",
    "Neue Aufgabe in ${applicationName}",
    "Aufgabe in ${applicationName} erledigen",
    "Heute in ${applicationName} öffnen",
    "Was steht heute in ${applicationName} an",
    "${target} in ${applicationName} öffnen",
    "Projekt in ${applicationName} öffnen",
]

private let diagnosisSourceStrings = [
    "Profil",
    "Lokales Profil",
    "Apple-Profil",
    "Das aktive Profil konnte nicht geladen werden. Bitte versuche es erneut.",
    "Profil wird geladen",
    "Mit Apple anmelden",
    "Geräte-iCloud",
    "Bereit",
    "Noch nicht angemeldet",
    "Status wird erneut geprüft",
    "Verfügbar",
    "Auf diesem Gerät nicht verfügbar",
    "Die Anmeldung konnte nicht abgeschlossen werden.",
    "Die Anmeldung konnte nicht sicher gespeichert werden. Bitte erneut versuchen.",
    "Das Apple-Profil kann diesen Geräte-iCloud-Account verwenden.",
    "Melde dich mit Apple an, um das Apple-Profil zu verwenden.",
    "Melde dieses Gerät bei iCloud an, um das Apple-Profil zu verwenden.",
    "Die Synchronisierung wartet. Deine lokalen Daten bleiben unverändert.",
    "Das lokale Profil bleibt auf diesem Gerät.",
    "Apple-Profil abmelden",
    "Das Apple-Profil wurde abgemeldet. Der lokale Cloud-Cache konnte nicht vollständig entfernt werden. Bitte versuche es erneut.",
    "Der lokale Workspace ist aktiv, aber die Apple-Sitzung konnte nicht entfernt werden. Bitte versuche die Abmeldung erneut.",
    "Bereinigung erneut versuchen",
    "Das Apple-Profil konnte nicht sicher abgemeldet werden. Deine Daten wurden nicht entfernt.",
    "Das lokale Profil konnte nicht geöffnet werden. Bitte starte Starboard erneut.",
    "Neu laden",
    "Apple-Workspace erstellen",
    "Abbrechen",
    "Der Apple-Workspace wird in deinem Geräte-iCloud angelegt. Bestehende lokale Daten bleiben auf diesem Gerät.",
    "Lokalen Workspace übernehmen?",
    "Lokalen Workspace kopieren",
    "Ohne Übernahme starten",
    "Dein lokales Original bleibt in beiden Fällen auf diesem Gerät erhalten.",
    "Kopie fortsetzen",
    "Die lokale Quelle hat sich seit dem Kopierversuch geändert. Eine automatische Fortsetzung ist nicht möglich.",
    "Apple-Workspace wird vorbereitet",
    "Der Apple-Workspace-Status konnte nicht geladen werden. Bitte versuche es erneut.",
    "Der Apple-Workspace ist bereit.",
    "Der Apple-Workspace wurde ohne Übernahme gestartet.",
    "Der lokale Workspace wurde in den Apple-Workspace kopiert. Das lokale Original bleibt erhalten.",
    "Apple-Anmeldung und Geräte-iCloud müssen bereit sein.",
    "Der Apple-Workspace existiert bereits.",
    "Es gibt noch keinen Apple-Workspace. Bitte zuerst einen erstellen.",
    "Ein Vorgang läuft bereits. Bitte warte einen Moment.",
    "Diese Übernahme ist gerade nicht möglich. Bitte lade den Status neu.",
    "Der lokale Workspace ist leer.",
    "Für diesen Apple-Workspace wurde bereits ohne Übernahme gestartet.",
    "Im Apple-Workspace sind bereits Daten vorhanden. Es findet keine Übernahme statt.",
    "Die Kopie konnte nicht sicher fortgesetzt werden. Deine lokalen Daten bleiben unverändert.",
    "Der Apple-Workspace-Vorgang ist fehlgeschlagen. Bitte versuche es erneut.",
    "Du kannst den lokalen Workspace einmalig kopieren oder ohne Übernahme starten. Das lokale Original bleibt erhalten.",
    "Apple-Workspace erneut öffnen",
    "Der Apple-Workspace ist bestätigt, konnte aber noch nicht geöffnet werden. Deine lokalen Daten bleiben unverändert.",
    "Apple-Workspace erneut starten",
    "Der leere Apple-Workspace konnte noch nicht geöffnet werden. Deine lokalen Daten bleiben unverändert.",
    "Status erneut prüfen",
    "Die Übernahmeentscheidung konnte noch nicht geladen werden. Deine lokalen Daten bleiben unverändert.",
    "Bearbeiten",
    "Profil bearbeiten",
    "Öffnet die Bearbeitung von Anzeigename und Profilbild",
    "Profilbearbeitung ist gerade nicht verfügbar",
    "Anzeigename",
    "Foto auswählen",
    "Bild entfernen",
    "Standardnamen verwenden",
    "Setzt den Anzeigenamen wieder auf den Systemstandard",
    "Speichern",
    "Der Anzeigename darf nicht leer sein.",
    "Das Profilbild konnte nicht geladen werden.",
    "Das Profilbild konnte nicht verarbeitet werden.",
    "Der Standardname wird wieder verwendet.",
    "Während einer laufenden Kopie kann das Profil nicht bearbeitet werden.",
    "Das Apple-Profil ist gerade nicht bereit für Änderungen.",
    "Das lokale Profil konnte nicht gespeichert werden. Bitte starte Starboard erneut.",
    "Das Profil wurde auf einem anderen Gerät geändert. Deine Eingabe bleibt erhalten — bitte speichere erneut.",
    "Das Profil konnte nicht gespeichert werden. Bitte versuche es erneut.",
]
