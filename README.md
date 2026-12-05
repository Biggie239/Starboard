# Starboard

Starboard ist ein persönliches Projekt- und Kanban-Planungstool für Solo Founder im Apple-Ökosystem, für Mac, iPhone und iPad. Die App ist [im App Store](https://apps.apple.com/app/id6822067911) erhältlich; dieses Repository enthält ihren Quelltext ab Version 1.4.

_English below._

## Was Starboard kann

- Projekte mit frei konfigurierbaren Kanban-Spalten
- Aufgaben, Teilschritte, Tags, Prioritäten und Fälligkeiten
- Notizen in Markdown, Kalender und eine Heute-Übersicht
- Anhänge bis 25 MB und vollständige ZIP-Backups inklusive Anhängen
- ein lokales Profil oder ein Apple-Profil mit iCloud-Sync über die private CloudKit-Datenbank
- Widgets, Siri und Kurzbefehle, Spotlight und die Schnellerfassung in der Mac-Menüleiste

Starboard hat keinen eigenen Server, kein Tracking und keine Analyse-Werkzeuge.

## Technik

- Swift 6, SwiftUI, Observation und SwiftData
- `BoardifyCore`: lokales Swift Package mit Modellen, Persistenz, Repositories und Fachlogik
- getrennte native Targets für macOS sowie iOS/iPadOS, jeweils mit Widget
- Fremdcode: [swift-markdown-ui](https://github.com/gonzalezreal/swift-markdown-ui) (MIT) und die beiden Pakete, die es mitbringt ([NetworkImage](https://github.com/gonzalezreal/NetworkImage), MIT; [swift-cmark](https://github.com/swiftlang/swift-cmark), BSD-2-Clause)

„Boardify“ ist der interne Projektname und taucht in Ordnern, Targets und Kennungen auf. Aufbau und Designsprache stehen in [Architecture.md](Architecture.md) und [Design.md](Design.md).

## Bauen

Voraussetzungen: ein Mac mit Apple Silicon, macOS 26 und Xcode 27 (geprüft mit Xcode 27.2). Die Apps laufen ab macOS 26 und iOS/iPadOS 26. Warnungen gelten als Fehler.

```sh
# Kerntests (BoardifyCore) direkt auf macOS
(cd BoardifyCore && xcodebuild test -scheme BoardifyCore -destination 'platform=macOS')

# macOS- und iOS-App ohne Signierung bauen
xcodebuild build -workspace Boardify.xcworkspace -scheme Boardify-macOS \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO
xcodebuild build -workspace Boardify.xcworkspace -scheme Boardify-iOS \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

Die Befehle nehmen das mit `xcode-select` gewählte Xcode, ein anderes über `DEVELOPER_DIR`. Ein Kerntest legt kurz einen Eintrag im Anmelde-Schlüsselbund dessen an, der ihn startet, und entfernt ihn danach; mit `TEST_RUNNER_BOARDIFY_CI_NO_LOGIN_KEYCHAIN=1` vor dem Testbefehl entfällt er.

Am schnellsten probierst du die App im iOS-Simulator aus: `Boardify.xcworkspace` öffnen, das Schema `Boardify-iOS` starten und als Startargument `-BoardifySampleWorkspace YES` setzen. Debug-Builds öffnen dann einen Beispiel-Arbeitsbereich ohne iCloud. Verlangt Xcode dafür ein Team, trägst du in den Target-Einstellungen dein eigenes ein.

Für eigene Geräte, Widgets und iCloud brauchst du eine Mitgliedschaft im Apple Developer Program und eigene Kennungen. Die Kennungen in diesem Repository gehören zur veröffentlichten App und funktionieren nur mit dem Team des Herausgebers. Zu ersetzen sind Developer Team und Bundle-IDs in den Target-Einstellungen, App Group und iCloud-Container in `Configuration/Entitlements` sowie dieselben Werte in `BoardifyCore/Sources/BoardifyCore/BuildIdentity.swift` und `BuildInfo.swift` samt den Tests, die sie prüfen.

## Mitwirken

Dieses Repository ist ein Schaufenster: Fehlerberichte und Vorschläge sind als Issue willkommen, Pull Requests werden nicht angenommen. Details in [CONTRIBUTING.md](CONTRIBUTING.md).

## Lizenz

Alle Dateien stehen unter der [GNU General Public License](LICENSE), Version 3 oder später. Die Lizenz gibt keine Markenrechte an Name und App-Icon „Starboard“; diese Zusatzbedingung nach §7(e) steht in [NOTICE](NOTICE) und gilt für jede Datei dieses Repositorys. Wer eine veränderte Fassung weitergibt, ersetzt daher Name und App-Icon durch eigene.

---

# Starboard (English)

Starboard is a personal project and kanban planner for solo founders in the Apple ecosystem, on Mac, iPhone and iPad. The app is [available on the App Store](https://apps.apple.com/app/id6822067911); this repository contains its source code from version 1.4 on.

**Features:** projects with freely configurable kanban columns; tasks, subtasks, tags, priorities and due dates; Markdown notes, calendar and a Today overview; attachments up to 25 MB and full ZIP backups including attachments; a local profile or an Apple profile with iCloud sync through the private CloudKit database; widgets, Siri and Shortcuts, Spotlight and quick capture in the Mac menu bar. Starboard has no server of its own, no tracking and no analytics.

**Technology:** Swift 6, SwiftUI, Observation and SwiftData. `BoardifyCore` is a local Swift package with models, persistence, repositories and domain logic; macOS and iOS/iPadOS have separate native app and widget targets. Third-party code: swift-markdown-ui (MIT) and the two packages it brings along, NetworkImage (MIT) and swift-cmark (BSD-2-Clause). “Boardify” is the internal project name used in folders, targets and identifiers. The architecture and design documents are written in German.

**Building:** requires a Mac with Apple silicon, macOS 26 and Xcode 27 (tested with Xcode 27.2); warnings are treated as errors. The commands in the German section above run the core tests and build both apps without signing. They use the Xcode selected with `xcode-select`, or the one in `DEVELOPER_DIR`. One core test briefly writes an item to the login keychain of whoever runs it and removes it again; prefix the test command with `TEST_RUNNER_BOARDIFY_CI_NO_LOGIN_KEYCHAIN=1` to skip it. The quickest way to try the app is the iOS Simulator: open `Boardify.xcworkspace`, run the `Boardify-iOS` scheme with the launch argument `-BoardifySampleWorkspace YES`, and Debug builds open a sample workspace without iCloud; if Xcode asks for a team, set your own in the target settings. Your own devices, widgets and iCloud need an Apple Developer Program membership and your own identifiers; the ones in this repository belong to the published app and only work with the publisher's team. Replace the team and bundle IDs in the target settings, the App Group and iCloud container in `Configuration/Entitlements`, and the same values in `BoardifyCore/Sources/BoardifyCore/BuildIdentity.swift` and `BuildInfo.swift` together with the tests that check them.

**Contributing:** issues with bug reports and suggestions are welcome; pull requests are not accepted. See [CONTRIBUTING.md](CONTRIBUTING.md).

**License:** all files are licensed under the [GNU General Public License](LICENSE), version 3 or later. The license grants no trademark rights to the name and app icon “Starboard”; this additional term under section 7(e) is stated in [NOTICE](NOTICE) and applies to every file in this repository. If you distribute a modified version, replace the name and app icon with your own.
