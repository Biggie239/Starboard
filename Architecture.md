# Architecture

## Zielbild

Boardify 1.0 besteht aus einem gemeinsamen fachlichen Motor und nativen Apple-Oberflächen:

```text
Boardify 1.0/
├── Boardify.xcworkspace
├── BoardifyCore/              lokales Swift Package
├── Apps/                      BoardifyApps.xcodeproj
│   ├── Shared/                gemeinsame Oberfläche für macOS und iOS/iPadOS
│   ├── macOS/
│   └── iOS/
├── Widgets/
│   ├── Shared/
│   ├── macOS/
│   └── iOS/
├── Tests/                     App-Unit- und UI-Tests je Plattform
└── Configuration/             Entitlements, Info.plists, Lokalisierung
```

`BoardifyCore` besitzt Modelle, Persistenz, Repository-Verträge und -Implementierungen, Profil-/Backup-Dienste sowie plattformneutrale Fachlogik. App-Targets besitzen Navigation, plattformspezifische Views, Systemintegration und Komposition. Die Farbwerte der Designrichtung liegen als reine Werte ohne SwiftUI in `BoardifyCore` (`DesignPalette`), damit Apps und Widgets dieselben Rollen nutzen und Tests die Kontrastregeln prüfen. SwiftUI-Farben, Schriften, Maße und Grundformen baut die App-Schicht daraus (`Apps/Shared/BoardifyStyle.swift`); die Regeln stehen in `Design.md`. Für SwiftUI-Vorschauen und Designabnahmen baut `M2AppleProfileLiveComposition.makePreview()` nur in Debug-Builds einen Beispiel-Workspace im lokalen Profil: eigene Stores in einem temporären Ordner, ohne Schlüsselbund, iCloud und CloudKit. Die iOS-App startet als Debug-Build im Simulator mit `-BoardifySampleWorkspace YES` in diesem Workspace und mit `-BoardifyStartTab projects` oder `profile` im gewünschten Tab; `-BoardifyStartProject "<Titel>"` öffnet zusätzlich das Board dieses Projekts, `-BoardifyStartTask "<Titel>"` die Aufgabe mit diesem Titel. So lassen sich Flächen im Simulator prüfen. `WorkspaceLaunch` entscheidet dafür einmal beim Start: Spotlight, tägliche Übersicht, Siri, Kurzbefehle und Widget bekommen nur einen Workspace, der mit dem System verbunden ist (`integratesWithSystem`), der Beispiel-Workspace nie; was er für Fensterauswahl und Schnellerfassung merkt, bleibt im Speicher. Die iPhone-Tabs und ihr Projektstapel folgen `CompactNavigationState` im Kern.

Die Board-Oberfläche liest und schreibt nur Sendable-Value-Typen über `BoardWorkspaceModel` und `BoardRepository`. Projektnotizen, Kalender und Heute laufen parallel über eigene Modelle (`BoardNotesModel`, `BoardCalendarModel`, `BoardTodayModel`) gegen dieselben Repository-Verträge; `BoardifyCore` bleibt dependency-frei. Wiederholungen werden rein und fensterbasiert expandiert, `Calendar` und `TimeZone` werden immer hineingereicht. Der Kalender eines Projekts zeigt Woche oder Monat: `BoardCalendarModel` hält Ansicht, gezeigten Monat und gewählten Tag und liefert mit `page(tasks:)` Raster und Liste; `BoardCalendarGrid` rechnet rein die ganzen Wochen ab dem Wochenbeginn des `Calendar`, und `BoardAgendaBuilder.days(_:addingDueTasks:…)` ergänzt die offenen fälligen Aufgaben. Die Aufgaben kommen aus dem Board, das `BoardWorkspaceModel` ohnehin hält, sodass der Kalender nichts Zweites lädt und ein Abhaken sofort sichtbar ist. Heute aggregiert überfällige Aufgaben, heutige Termine und heute fällige Aufgaben; was die Signalkarte „Als Nächstes“ zeigt, bestimmt `TodayNextUp` rein aus diesen Abschnitten und der aktuellen Uhrzeit: Beginn und Ende zählen sekundengenau, die angezeigte Restzeit in ganzen Minuten wie die Uhr, und `TodayRefreshDates` nennt die Momente, zu denen die Karte neu rechnet (jede volle Minute und jede Terminsgrenze). Abhaken erzeugt nur bei einem echten Übergang von offen zu erledigt einen Beleg, und Widerrufen prüft den aktuellen Aufgabenstand innerhalb der Repository-Mutation. Die Markdown-Darstellung nutzt `swift-markdown-ui` ausschließlich an den beiden App-Targets; Remote-Bilder in Notizen werden bewusst nicht geladen. macOS und iPad nutzen `NavigationSplitView`, das iPhone `NavigationStack`. Die Projektauswahl speichert nur die ID, getrennt je Workspace-Art. SwiftData-Objekte und `ModelContext`s verlassen die Repository-Grenze nicht. Die seitliche Scroll-Fläche des Boards trägt auf iPhone und iPad auch das Herunterziehen zum Neuladen; `ScrollDirectionLock` schaltet an genau dieser `UIScrollView` die Richtungssperre des Systems ein, damit ein Zug sie nur in eine Richtung bewegt. `scrollDisabled` taugt dafür nicht, weil es am Board auch die Spalten darin anhält. Spalten lassen sich anlegen, umbenennen, löschen (Karten hängen in eine Zielspalte um) und neu ordnen; der Schreibpfad hält höchstens eine Completion-Spalte, ein Board ohne Erledigt-Spalte bleibt gültig. Wie eine Karte Fälligkeit und Erledigt-Zeitpunkt benennt (überfällig in ganzen Kalendertagen, heute, morgen oder ein Datum), bestimmen `BoardCardDue` und `BoardCardCompletion` rein im Kern. Die Anhangzahl je Karte zählt `BoardRepository.countTaskAttachments(inProject:)` in einer Store-Abfrage ohne die Bytes; `BoardWorkspaceModel` hält sie zum angezeigten Board, und `BoardAttachmentsModel.mutationRevision` meldet jeden gespeicherten oder gelöschten Anhang, damit das Board nach Änderungen im Aufgabendetail neu zählt. Schlägt die Zählung fehl, bleiben die Karten ohne Zahl nutzbar. Welche Notiz offen ist und ihr Bearbeitungsentwurf liegen in `BoardNotesModel`; `selectNote(id:)` und `beginCreate()` lassen einen ungesicherten Entwurf stehen und melden die wartende Änderung als `pendingDiscard` (`pendingNoteChange`), wie schon Projekt- und Workspace-Wechsel. Das iPhone schiebt die Notiz auf den Projektstapel, iPad und Mac zeigen sie neben der Liste. Die Suche im Projekt ist `ProjectSearch`, rein im Kern: Jedes Wort muss in einem der Texte eines Eintrags vorkommen, ohne Groß-/Kleinschreibung und Akzente. `BoardWorkspaceModel.searchText` hält den Suchtext für Board, Notizen und Kalender und liefert `visibleColumns` (Titel, Beschreibung, Tag-Namen, Schritte); die Projektion selbst und die Übersetzung eines Ablegens am sichtbaren Spaltenende in die gespeicherte Reihenfolge (`storedPosition`) liegen in `ProjectSearch`; Notizenliste und Agenda filtern mit derselben Suche. Ein Projekt- oder Workspace-Wechsel beendet sie. Was eine Notiz in der Liste zeigt, bestimmen `NoteListSummary` (erste Zeilen ohne Markdown-Zeichen, Checklisten-Stand, Wortzahl) und `NoteListDate` rein im Kern. Die Beschreibung einer Aufgabe speichert `BoardRepository.setTaskDetails` ohne Leerzeilen und Leerzeichen am Rand, Zeilenumbrüche darin bleiben; ohne sichtbaren Text wird sie entfernt, und wie bei Notizen gelten höchstens 100.000 Zeichen. Welche Aufgabe offen ist und was in Titel und Beschreibung getippt steht, hält `BoardWorkspaceModel` (`taskBeingEdited`, `taskDrafts` als `TaskTextDrafts`), nicht die Ansicht. Jeder Weg hinaus läuft durch `showTask(_:)`: Wechsel zu einer anderen Aufgabe, „Fertig“, Zurück, der Wechsel zu Notizen oder Kalender und der Wechsel des Projekts speichern beide Texte zuerst, jeder für sich; wird einer abgelehnt (zu lang, schreibgeschützt), bleibt die Aufgabe mit ihrem Entwurf offen und fragt nach. Karte, Widget-Link, Spotlight und Siri öffnen über `showTask` bzw. `openTask`. Das iPhone schiebt die Aufgabe auf den Projektstapel, iPad und Mac zeigen sie im Inspector neben dem Projekt; „Heute“ lässt eine offene Aufgabe für später stehen. Der Inspector folgt allein diesem Zustand: Blendet das System ihn aus, erscheint er wieder, und nach einem Sprung der Fensterbreite um mehr als 100 pt (Drehen des iPads zwischen Spalte und Überlagerung) wird er neu gezeigt, weil das System ihn sonst verborgen lässt.

## Datenmodell 1.0

Der SwiftData-Produktionsvertrag bleibt bewusst klein:

- `Profile`
- `Project`
- `BoardColumn`
- `Task`
- `Subtask`
- `Tag`
- `TaskTag`
- `Note`
- `CalendarEvent`
- `Attachment`

Sync-, Team-, Timeline-, Kommentar- und Backendmodelle existieren nicht.

Alle persistierten Felder erhalten CloudKit-kompatible Defaults oder Optionalität. Unique-Constraints werden nicht verwendet. Beziehungen sind optional, besitzen explizite Inversen und verwenden keine Deny-Delete-Rule. Fachlich notwendige Eindeutigkeit wird in Repository-Transaktionen geprüft.

CloudKit legt ein Feld im Development-Schema erst an, wenn ein Datensatz dafür einen Wert trägt; Production nimmt kein Feld an, das im promoteten Schema fehlt. Vor jeder Promotion legt deshalb ein Debug-Build des Mac mit `-BoardifyInitializeCloudKitSchema YES` alle Record-Typen und Felder an (`CloudKitDevelopmentSchema`): das gespiegelte Modell über `initializeCloudKitSchema()` in einem eigenen temporären Store, die Felder des kanonischen Workspace-Records über einen eigenen Hilfsdatensatz, der danach wieder gelöscht wird. Der Code existiert nur in Debug-Builds.

**Entwicklungs-Variante (seit M9, Entscheidung E9):** Debug-Builds laufen als eigene App „Starboard Dev“ neben der Store-App: Kennungen `com.buildingvibes.boardify.dev` und `com.buildingvibes.boardify.dev.widget`, App Group `group.com.buildingvibes.boardify.dev`, URL-Schema `starboard-dev`. Release behält `com.buildingvibes.boardify`, `com.buildingvibes.boardify.widget`, die App Group `group.com.buildingvibes.boardify` und `starboard://`. Die Stores liegen im App-eigenen Ordner und sind damit getrennt; `BuildIdentity` leitet App Group und Schlüsselbund-Dienste zur Laufzeit aus der Bundle-Kennung ab, jede unbekannte Kennung bleibt bei den Store-Werten. Beide Varianten nutzen denselben CloudKit-Container, Debug über die Entitlements im Development-Bereich. Sign in with Apple läuft für die Variante als eigene, nicht gruppierte App. Im `.xcproj`-Format setzt sich ein allgemeiner Wert gegen `KEY[config=…]` durch; Einstellungen, die je Konfiguration abweichen, stehen deshalb nur als Debug- und Release-Eintrag (`DevelopmentVariantConfigurationTests`).

Das lokale Profil liegt als `Profile` in `Local.store`. Die kanonische Identität des Apple-Workspaces liegt dagegen in genau einem direkt verwalteten Record der privaten CloudKit-Datenbank. Dieser Record verwendet einen festen Record-Namen und entsteht ausschließlich nach der ausdrücklichen Aktion „Apple-Workspace erstellen“. Das verhindert, dass zwei Geräte aus gleichzeitig leeren SwiftData-Caches zwei verschiedene Apple-Profile erzeugen. Im Cloud-SwiftData-Store wird kein Apple-`Profile` angelegt und kein synchronisierter Profilspiegel geführt.

`BoardColumn` ist ein eigener Datensatz mit stabiler ID, Sortierreihenfolge und Spaltenrolle (`none` oder `completion`). Die Completion-Rolle steuert die Erledigt-Automagic unabhängig vom Anzeigetitel. Das Feld `role` kam additiv als Schema-Schritt `BoardifySchemaV1_1` hinzu; vorhandene V1-Stores werden beim Öffnen migriert, unbekannte Rohwerte gelten als `none`. `BoardifySchemaV1_2` ergänzt ebenso additiv `NoteTag`, die Verknüpfung Notiz ↔ Tag nach dem Muster von `TaskTag`; Notiz, Projekt und Tag löschen ihre Verknüpfungen im Schreibpfad mit. `WorkspaceSnapshot` trägt `noteTags`, der Fingerabdruck `v3` schließt sie ein (gespeicherte `v2`- und `v1`-Abdrücke bleiben prüfbar), und das Backup führt sie als zusätzliches, optionales Feld in Format 1: Ein Backup ohne das Feld wird mit leerer Liste gelesen. Das CloudKit-Schema bekommt den Datensatztyp `CD_NoteTag` nur in Development. `Attachment` speichert Metadaten und Binärdaten mit externer Speicherung; Dateien über 25 MB werden vor jeder Mutation abgewiesen.

## Zwei getrennte Stores

Boardify verwendet nicht einen Store mit wechselnden Filtern, sondern zwei physisch getrennte Stores:

1. `Local.store`: lokaler SwiftData-Store ohne CloudKit.
2. `Cloud.store`: CloudKit-gestützter SwiftData-Store für das Apple-Profil.

Eine zentrale `ProfileSession` entscheidet, welcher Store aktiv ist. Repositories werden beim Profilwechsel vollständig neu aufgebaut; Views erhalten keine Objekte aus dem vorherigen `ModelContext`. Schreibbare Cloud-Repositories werden ausschließlich nach einer kanonisch bestätigten Entscheidung veröffentlicht: entweder nach der atomaren Übernahme als `startedWithoutCopy` oder nach einer abgeschlossenen Erstkopie. Die freie Cloud-Aktivierung und direkte öffentliche Repository-Konstruktion sind deshalb nicht Teil des Produktionsvertrags. SwiftData-Schema, Workspace-Modelle, Store-Fabrik, CloudKit-Gateway und rohe Transferübergänge bleiben modul-intern; App-Code erreicht den Cloud-Writer nur über die abgesicherte Session beziehungsweise die koordinierte Erstübertragung.

`Cloud.store` ist eine Datei je Gerät und enthält genau einen Apple-Workspace. Die Datei `Cloud.store-binding` daneben hält fest, zu welchem kanonischen Apple-Workspace er gehört. `ProfileSession` prüft diese Bindung, bevor ein Container für den Cloud-Store entsteht, auch für die Prüfung und das Kopieren der Erstübernahme. Nur ein neuer Store, von dem noch keine Datei existiert, wird beim ersten mit CloudKit bestätigten Öffnen gebunden. Ein an einen anderen Workspace gebundener Store öffnet nie, ebenso wenig Store-Dateien ohne Bindung aus einer älteren Version und eine unlesbare Bindung: Keins davon belegt, welchem Workspace die Daten gehören. Boardify bleibt dann lokal. Der Store kann Änderungen enthalten, die nie in iCloud angekommen sind, deshalb entfernt Boardify ihn nur nach ausdrücklicher Bestätigung dieses Verlusts: über „Apple-Daten neu laden“, das die Anmeldung behält und den Workspace in einen neuen Store lädt, oder über die Abmeldung, die in diesem Zustand ebenso warnt. Als Store-Dateien zählen wie bei der Abmeldung `Cloud.store`, alle Dateien mit dem Präfix `Cloud.store-` außer der Bindung und `.Cloud.store_SUPPORT`. Automatisch wird dabei nichts gelöscht.

Für die Oberfläche projiziert `ProfileSession` beide Speicherformen auf denselben unveränderlichen Profilwert: lokal aus SwiftData, für Apple aus dem kanonischen CloudKit-Record. Die eigentlichen Apple-Workspace-Inhalte bleiben im getrennten Cloud-SwiftData-Store.

Der lokale Store bleibt beim Apple-Login unangetastet. Eine bestätigte Erstübernahme liest einen konsistenten lokalen Snapshot und schreibt eine vollständige Kopie in den Cloud-Store. Die Operation ist wiederholbar abgesichert und darf keine gemischten Teilzustände als Erfolg melden.

Vor der ersten Mutation reserviert der kanonische Apple-Workspace-Record die Kopie für den versionierten Fingerabdruck des vollständigen lokalen Snapshots und eine eindeutige Claim-ID. Neue Fingerprints sind Format v2 und hashen die Spaltenrolle mit; gespeicherte v1-Fingerprints bleiben für eine unveränderte Quelle gültig. Der zugehörige Besitznachweis liegt ausschließlich lokal in einem nicht synchronisierbaren ThisDeviceOnly-Keychain-Eintrag. Nur das Gerät mit diesem lokalen Nachweis darf eine angefangene Kopie schreiben oder abschließen; die aus CloudKit lesbare Claim-ID allein genügt ausdrücklich nicht. Der Zwischenzustand und der abschließende Beleg werden mit CloudKits bedingtem Save geschrieben. Neue Claim-Datensätze verwenden Vertragsversion 2. Alte V1-Zwischenstände ohne Besitzer bleiben lesbar, sind aber nicht automatisch fortsetzbar und werden als reparaturbedürftig gemeldet.

Die Kopier-Orchestrierung hält diese Reihenfolge strikt ein: Quelle lesen und validieren, lokalen Besitznachweis anlegen, kanonischen Claim reservieren, den vollständigen serverseitigen Änderungsstrom der Core-Data-CloudKit-Zone prüfen, den leeren Cloud-Store vollständig schreiben und prüfen, anschließend den Claim abschließen. Ist nach einem Neustart auf demselben Besitzergerät bereits genau der reservierte Snapshot im Cloud-Store vorhanden, wird nur der Abschluss nachgeholt. Ein anderes Gerät erreicht selbst bei identischer Quelle und noch leerem lokalen Cloud-Cache keinen Writer. Ein abweichender lokaler Fingerabdruck, serverseitig bereits vorhandener Workspace-Inhalt oder ein belegter, nicht exakt passender Cloud-Store wird ohne weitere Mutation gestoppt; ein bereits gültig vorhandener Cloud-Workspace wird davon getrennt als bestehender Workspace behandelt. Boardify führt keinen automatischen Merge und keine automatische Fremddatenbereinigung aus.

## Identität und iCloud

Ein Apple-Profil benötigt:

- eine gültige Sign-in-with-Apple-Sitzung für Boardifys Produktidentität;
- `CKAccountStatus.available` für Zugriff auf die private CloudKit-Datenbank.

Diese Identitäten können technisch verschieden sein. Boardify behauptet daher niemals, dass die Apple-ID von Sign in with Apple identisch mit der Geräte-iCloud-ID ist. Die UI nennt beide Voraussetzungen getrennt.

Die Apple-Workspace-Erstellung ist kein automatischer Nebeneffekt des Logins. Nach beiden grünen Voraussetzungen bestätigt der Nutzer „Apple-Workspace erstellen“. Boardify liest anschließend den fest adressierten Profilrecord oder legt genau diesen Record mit CloudKits bedingtem Save an. Gleichzeitige Geräte akzeptieren nach Konflikt oder unklarer Save-Antwort den erneut gelesenen Serverrecord als Kanon. Offline entsteht kein vorläufiges Apple-Profil.

Bei vorübergehend fehlendem Netz bleibt der bereits vorhandene Cloud-Store lokal les- und schreibbar; die Oberfläche zeigt „Synchronisierung wartet“. Damit das auch nach einem Kaltstart ohne Netz gilt, merkt sich die gespeicherte Apple-Sitzung im Schlüsselbund die ID des Apple-Workspace, den dieses Gerät zuletzt mit Netz geöffnet hat. Sind Apple-Sitzung und Geräte-iCloud auf dem Gerät bestätigt und scheitert nur das Lesen des kanonischen Workspace vorübergehend (Netz, Dienst, Rate-Limit, verlorene Antwort), öffnet Boardify genau diesen Workspace aus dem lokalen Cloud-Store, ohne CloudKit. Er bleibt unbestätigt, bis eine Prüfung mit Netz ihn bestätigt: Eine endgültige Antwort schließt ihn sofort. Nennt der Server einen anderen Workspace, wird der offene Store geschlossen und bleibt wegen seiner Bindung für den Server-Workspace zu; er wird nie umetikettiert. Offline öffnet der Store nur, wenn seine Bindung der gemerkten ID entspricht. Ist die Sitzung nicht prüfbar, öffnet offline nichts, weil der lokale Cloud-Store zu einem anderen Konto gehören könnte. Eine neue Anmeldung, die Abmeldung und ein Widerruf entfernen die gemerkte ID mit der Sitzung; meldet der Server keinen kanonischen Workspace mehr, wird sie vergessen. Wenn iCloud für Boardify ausdrücklich deaktiviert oder auf dem Gerät nicht eingerichtet ist, wird der Apple-Workspace geschlossen, ohne die Sign-in-with-Apple-Sitzung oder Cloud-Daten zu löschen; das gilt auch, solange die Sitzung gerade nicht prüfbar ist. Nach erneuter iCloud-Verfügbarkeit öffnet er ohne neue Apple-Anmeldung wieder. Bei fehlender Sign-in-with-Apple-Sitzung wird der Apple-Workspace ebenfalls geschlossen. Nur eine ausdrückliche Abmeldung entfernt anschließend dessen lokale Store-Artefakte und aktiviert wieder das lokale Profil; für einen gesperrten Store gilt zusätzlich das bestätigte Neu-Laden.

Beim Start ist die `ProfileSession` zunächst lokal; erst die erste Identitätsprüfung öffnet gegebenenfalls den Apple-Workspace. Ist eine Apple-Sitzung gespeichert, zeigt die Oberfläche deshalb erst nach dieser Prüfung einen Workspace, spätestens nach zwei Sekunden (`WorkspaceLaunchReadiness`), damit der lokale Workspace nicht vor dem Apple-Workspace aufblitzt; ohne gespeicherte Sitzung sofort. Jedes Fenster startet in „Heute“, ein Profilwechsel öffnet „Heute“, und Projekt-Ziele aus einem anderen Workspace werden ignoriert. Abgeschlossene CloudKit-Importe (`WorkspaceSyncEvents`) lösen ein stilles Neuladen aus, das die aktuelle Ansicht behält.

## Anhänge

Anhänge sind First-Class-Daten und kein externer Uploadpfad. Der Importablauf ist:

1. Sicherheitsbereich und Dateizugriff korrekt übernehmen.
2. Größe und unterstützte Metadaten prüfen.
3. Bis maximal 25 MB in eine stabile lokale Darstellung übernehmen.
4. `Attachment` und Zielbeziehung in einer kontrollierten Mutation speichern.
5. Vorschau und Export aus der gespeicherten Quelle erzeugen.

CloudKit darf große Binary-Attribute als Assets transportieren. Die Produktlogik verlässt sich nicht auf sofortige Übertragung und muss fehlende lokale Asset-Bytes als ladenden beziehungsweise nicht verfügbaren Zustand darstellen.

Ein Import trägt sein Ziel (`AttachmentImportTarget`: Aufgabe/Notiz plus zum Auswahlzeitpunkt aktiver Workspace) vom Öffnen des Pickers bis zum Speichern; nach einem Profilwechsel wird nichts gespeichert. Temporäre Kopien (Vorschau, gewählte Fotos, Backup-Staging) liegen über `AttachmentTemporaryFiles` in privaten Ordnern `<Wurzel>/<Prozess-ID>/<UUID>/` (0700/0600), werden nach Gebrauch entfernt und beim Start nur für beendete Prozesse aufgeräumt.

Ablegen aus anderen Apps: Am Mac nimmt der ganze Editor Dateien und Fotos per `dropDestination` mit Dateirepräsentation an. In iOS-Formularen erreichen Ablagen aus anderen Apps keine SwiftUI-Ziele, weder am Formular noch in Zeilen (gemessen auf iPadOS 27.2). Auf dem iPad trägt deshalb eine eigene Zeile im Anhang-Abschnitt eine `UIDropInteraction`. Beide Wege kopieren gedeckelt wie die Fotoauswahl und binden das Ziel zum Zeitpunkt des Ablegens.

## Backup

Das Format ist ein versioniertes ZIP-Paket:

```text
Boardify-Backup.zip
├── manifest.json
├── data.json
└── attachments/
    └── <attachment-id>.<extension>
```

`manifest.json` enthält Formatversion, App-Version, Exportzeit und Prüfsummen. `data.json` enthält ausschließlich die 1.0-Fachmodelle. Export und Restore sind für lokale und Apple-Profile verfügbar. Restore unterstützt in 1.0 „Ersetzen“; ein Merge-Modus ist nicht Teil des Startumfangs.

Die Einstellungen steuern Backup und Restore über ein `WorkspaceBackupModel`, das die App einmal je Start anlegt und an alle Fenster und Seiten reicht; so überlebt ein laufender Schritt die Seite oder das Mac-Einstellungsfenster, in dem er begann. Der Export entsteht in einem privaten Staging-Ordner und wird über den Systemdialog der Plattform an den gewählten Ort kopiert (iOS/iPadOS `UIDocumentPickerViewController` im Kopiermodus, macOS `NSSavePanel`); SwiftUIs `fileExporter` wird bewusst nicht verwendet, weil es eine weitere Kopie des ganzen Workspace im App-Cache hinterlässt. Für den Restore wird die gewählte Datei zuerst gedeckelt ins Staging kopiert, vollständig geprüft und mit Zusammenfassung (jetzt/im Backup) zur Bestätigung angeboten; erst dann legt `WorkspaceRestorer` das Sicherheits-Backup an und ersetzt. Sicherheits-Backups liegen je Profilart getrennt unter „Application Support/Boardify Sicherheits-Backups/`local`|`apple`“, jeweils die neuesten drei. Ein Profilwechsel zwischen Prüfung und Bestätigung bricht den Restore ab; hat sich der Workspace seit der Prüfung geändert (etwa in einem zweiten Fenster), wird nicht ersetzt, sondern die Übersicht aktualisiert und erneut bestätigt. Nach dem gespeicherten Ersetzen gilt jeder weitere Fehler als „ersetzt, aber nicht bestätigt“ (`WorkspaceBackupError.replacedButUnverified`) und nie als „unverändert“; das Sicherheits-Backup bleibt dann erreichbar. Am Mac ersetzt `ReplacingFileCopy` eine vorhandene Zieldatei erst, wenn die neue Kopie vollständig ist. Export, Prüfung und Restore laufen abseits des Main Actors. Während Export und Restore hält die Sitzung eine Backup-Sperre (`ProfileSession.beginBackup`, Zustand `.backupInProgress`): Repository-Mutationen, Profilwechsel, Abmelden und Profilaktionen werden abgewiesen, und ein Profil-Refresh hebt sie nicht auf. Die Sperre gilt nicht für iCloud-Importe; deshalb vergleicht die ersetzende Transaktion den Arbeitsbereich selbst noch einmal mit dem bestätigten Stand.

## Widgets und App Intents

Alle Mutationen laufen im App-Prozess gegen den aktiven Store des Geräts: Siri und Kurzbefehle (die Intents sind nur in die App-Targets kompiliert), die Schnellerfassung in der Mac-Menüleiste und ab iOS 27 das Abhaken im Widget, das das System per `allowedExecutionTargets = .main` an die App übergibt. Die Widget-Extension öffnet keinen Store; sie liest nur den Heute-Snapshot in der App Group.

- **Profilrichtigkeit:** Jede `ProfileSession` merkt sich beim Aktivieren ihren `WorkspaceScope` (Profilart plus Workspace-ID). Integrationen tragen ihn in `ScopedEntityID`s, weil beide Workspaces nach der Erstübernahme dieselben IDs haben; Einträge des anderen Profils werden nie ausgeliefert. Das `IntegrationWorkspaceGate` lässt Integrationen nur in dem Workspace arbeiten, den die Identitätsprüfung freigibt. Ist eine Apple-Sitzung gespeichert und der lokale Workspace offen, wartet es höchstens 5 Sekunden auf die erste Prüfung und lehnt sonst mit Grund ab, statt lokal zu schreiben.
- **Änderungssignal:** `WorkspaceChangeFeed` meldet jede gespeicherte Änderung, jeden abgeschlossenen iCloud-Import (Quelle `cloudImport`), jeden Restore und jeden Workspace-Wechsel. Offene Fenster laden nach Änderungen durch Integrationen still nach; Importe verfolgen sie selbst. Snapshot (1 Sekunde), Spotlight, Übersicht und Siri-Sätze (je 2 Sekunden) behalten nur das neueste Ereignis und arbeiten eine Serie von Speicherungen deshalb in einem Lauf ab.
- **Heute-Snapshot v2:** `BoardifyTodaySnapshot-v2.json`, atomar mit Datei-Sperre geschrieben. Er enthält überfällige, heute und morgen fällige Aufgaben sowie die Termine von heute und morgen, je Liste höchstens 20 Einträge plus die exakte Anzahl, dazu die Zeitzone, in der die Tage gezählt wurden. Beschreibungen, Notizen, Anhänge und Tags stehen nicht darin. Lehnt das Gate ab, wird ein neutraler Snapshot ohne Inhalt geschrieben.
- **Widget „Heute“:** Die Timeline wechselt um Mitternacht (in der Zeitzone des Snapshots) und bei Terminbeginn und -ende; ein älterer Snapshot zeigt „Öffne Boardify“. Abhaken gibt es ab iOS 27 auf iPhone und iPad; am Mac und unter iOS 26 öffnet ein Link die Aufgabe. Nur eine erledigte Aufgabe gilt als Erfolg; jedes andere Ergebnis lässt den Intent scheitern und lädt das Widget neu.
- **Spotlight:** Projekte, Aufgaben und Notizen sind `IndexedEntity`s. Ein Manifest mit Fingerabdrücken hält fest, was indiziert ist; nur Unterschiede werden geschrieben. Fehlt es oder gehört es zum anderen Profil, wird alles geleert und neu aufgebaut; ohne Manifest wird auch geleert, wenn das Gate ablehnt.
- **Tägliche Übersicht:** Lokale Mitteilungen nur mit Zahlen, 14 Tage im Voraus, eine Kennung je Workspace und Tag. Neu geplant wird erst vollständig, dann werden überzählige Anfragen entfernt; ein Fehler behält den alten Plan. Die Einstellung gilt pro Gerät.
- **Menüleiste (Mac):** `MenuBarExtra` im Fensterstil, Erfassung nach derselben Regel wie Siri (`TaskCaptureService`). Der Schalter wird nur bei echter Änderung gespeichert: An `@AppStorage` gebunden, schrieb das Symbol den unveränderten Wert bei jeder Aktualisierung zurück, und die App lief in eine Endlosschleife.
- **Navigation:** Links aus Widget und Mitteilung (`BoardifyLink`) und Öffnen-Intents laufen über den `IntegrationNavigator`; das vorderste Fenster übernimmt das Ziel, auch ein gerade dafür geöffnetes.
- **Abmeldung:** Vor dem ersten Säuberer wird ein Merker gesetzt und erst nach Erfolg aller Säuberer gelöscht: Snapshot, Einstellungsschlüssel des Apple-Scopes, geplante und zugestellte Übersichten, Spotlight-Manifest. Findet ein Start den Merker, wiederholt er die Säuberung, bevor etwas neu indiziert oder geplant wird; scheitert sie wieder, bietet die Profilfläche die Wiederholung an. Workspace-Daten werden nie gelöscht.
- **Apple-Daten löschen:** die einzige Stelle, die Workspace-Daten in iCloud löscht, und nur nach ausdrücklicher Bestätigung. Der Apple-Workspace besteht in iCloud aus zwei Teilen: den Inhalten in der Zone, die SwiftData abgleicht, und dem kanonischen Identitäts-Datensatz daneben. `AppleCloudDataDeleter` hält die Reihenfolge ein, die die Zwei-Geräte-Probe vom 12.10.2026 erzwingt: Ein Gerät mit offenem Workspace legt eine gelöschte Zone binnen Sekunden neu an und lädt seinen Stand wieder hoch, und die anderen Geräte bemerken eine Löschung von selbst nie. Deshalb wird zuerst der Identitäts-Datensatz zur **Löschmarke** (Kennung bleibt, Name, Bild und Übernahmestand werden geleert; der Wert steht im vorhandenen Statusfeld, also ohne Schemaänderung), dann schließt der Workspace, erst dann wird die Zone gelöscht und geprüft, dass sie fehlt. Gelöscht wird nur der Workspace, dessen Kennung beim Stellen der Rückfrage feststand; nennt der Server inzwischen einen anderen oder keinen, geschieht nichts. Danach räumt das Gerät auf wie bei einer Abmeldung. Jeder Schritt ist wiederholbar. Ein anderes Gerät liest die Löschmarke bei jeder Identitätsprüfung, immer wenn die App aktiv wird, und nach einem abgeschlossenen Abgleich (höchstens alle 20 Sekunden; `checkForWorkspaceDeletedElsewhere`), schließt den Workspace und löscht, was es inzwischen wieder hochgeladen hat, solange die Marke dieser Kennung steht. Sein lokaler Stand bleibt liegen, bis der Nutzer ihn entfernt; vorher lässt er sich als ZIP sichern. Dafür wird `Cloud.store` neben iCloud geöffnet, nur lesend und ohne Abgleich (`makeDetachedCloudContainer`). Solange dieser Stand liegt, wird kein neuer Apple-Workspace angelegt; ein neuer Workspace ersetzt die Löschmarke und bekommt eine neue Kennung. Das lokale Profil wird nie berührt. **Bekannte Grenze:** Die Zone ist für alle Workspaces eines iCloud-Kontos dieselbe (SwiftData legt ihren Namen fest), und CloudKit kann Identitäts-Datensatz und Zone nicht in einem Schritt ändern. Die Marke wird deshalb unmittelbar vor jeder Zonenlöschung noch einmal gelesen; legt ein anderes Gerät genau zwischen diesem Lesen und dem Löschen einen neuen Workspace an, kann dessen bereits Hochgeladenes mitgelöscht werden. Das anlegende Gerät hält diese Daten lokal und lädt sie wieder hoch.

## Fehler- und Sicherheitsmodell

- Lokale Schreibvorgänge sind auch ohne Netzwerk möglich.
- Kein Auth-, Account- oder CloudKit-Fehler löscht Daten automatisch.
- Profilwechsel verwerfen keine ungespeicherten Änderungen; laufende Mutationen werden beendet oder sauber abgebrochen.
- ZIP-Import validiert Version, Pfade, IDs, Größen, Prüfsummen und Referenzen vor dem Schreiben.
- Dateipfade aus ZIPs werden gegen Path Traversal abgesichert.
- Secrets und Apple-Tokens liegen ausschließlich in der Keychain.

## Verifikationsebenen

1. Pure Unit-Tests für Regeln und Transformationen.
2. In-Memory-SwiftData-Tests für Repositories.
3. Persistent-Store-Tests für Profilwechsel, Backup und Anhänge.
4. Plattform-Builds und UI-Smokes.
5. Zwei-Geräte-Tests für CloudKit, Löschung, Offline-Verhalten und Anhänge.

CloudKit-Schema-Promotion ist ein separates Release-Gate und erfolgt erst nach bestandener Ebene 5.

