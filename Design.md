# Design

## Identität

Boardify 1.0 soll wie ein fokussiertes Apple-Produkt für die tägliche Gründerarbeit wirken: klar, warm, schnell und verlässlich. Die verbindliche Designrichtung heißt **„Tinte & Signal“** (gewählt am 28.09.2026, M7 Slice 0).

Die Idee dahinter: Papier und Tinte, und Orange bedeutet nur eines, nämlich das, was jetzt dran ist.

- Der Tag beginnt mit der großen Tageszahl und einer einzigen Signalkarte „Als Nächstes“.
- Darunter stehen flache Listen mit Linien statt Kartenstapeln.
- Alles Zählbare steht in SF Mono.
- Priorität ist eine Form, kein Farbfleck.

Maßgeblich sind diese Regeln, die Werte in `BoardifyCore/Sources/BoardifyCore/DesignPalette.swift` und die Stilschicht in `Apps/Shared/BoardifyStyle.swift`.

## Marke, Icon und Start

- **Marke:** drei Tinte-Spalten eines Boards und ein Signal-Stern mit vier Zacken über der kürzesten Spalte. Der Stern ist die einzige Signalfläche der Marke. Als Teil des Logos ist er die eine Ausnahme von der Signal-Regel unten: Er steht in Signal direkt auf Papier, trägt aber keine Information und keinen Zustand, sodass die Kontrastgrenze für Text und Symbole nicht gilt. In der Oberfläche bleibt Orange auf Papier verboten. Die Geometrie ist fest (120er-Raster: Spalten x14/y48/h58, x45/y26/h80, x76/y70/h36, Breite 22, Radius 7; Stern mittig bei 87/44, Größe 44) und gilt für Icon, Startbild und Intro gleich.
- **App-Icon:** ein Icon-Composer-Paket für alle Plattformen (`Apps/Shared/AppIcon.icon`): Papier als Füllfarbe, darüber zwei Vektor-Ebenen, die Spalten und der Stern. Alle Größen und die Varianten hell, dunkel, getönt und klar erzeugt das System daraus; im Dunkeln ist der Grund die eigene Tinte-Farbe (#161412), die Spalten werden hell und der Stern trägt das dunkle Signal; Material, Glanz und Form legt das System darüber. Am Mac gibt das System auch die Form. Schatten und Glanz stehen auf Apples Standardwerten.
- **Startbild (iPhone, iPad):** nur die Papierfläche in der Farbe `LaunchBackground` (hell #F5F1EA, dunkel #161412), damit zwischen Systemstart und Intro nichts aufblitzt.
- **Intro (iPhone, iPad):** „Tinte zuerst, Signal zuletzt“. Die Spalten setzen sich von links nach rechts ohne Federn. Der Stern setzt ein, während die dritte Spalte ausläuft, und landet als einziger Federmoment; die Wortmarke steigt auf, während er noch nachfedert. Die Abläufe greifen also ineinander, statt nacheinander zu stehen. Danach blendet das Intro in die App über. Rund 2 Sekunden, bei jedem Kaltstart und in jedem neuen Fenster (iPad), auch wenn die App über Widget, Siri, Spotlight oder eine Mitteilung mit einem Ziel geöffnet wird (Nutzerentscheid 12.10.2026); ein Tippen überspringt es. Die App lädt währenddessen darunter. Bei „Bewegung reduzieren“ steht die fertige Marke sofort und blendet nur über. VoiceOver liest ein Element „Starboard“. Der Mac hat kein Intro.

## Onboarding

Erscheint einmal je Gerät beim allerersten Start, nach dem Intro: auf iPhone und iPad über der App, am Mac als Blatt über dem Fenster.

- **Fünf Seiten:** Willkommen, Projekte, Heute, Notizen und Kalender, Profil wählen. Oben „Überspringen“ (führt immer zur Profilseite, nie daran vorbei) und ab der zweiten Seite ein Zurück-Pfeil; unten die Seitenpunkte, der aktive als Tintenkapsel, und „Weiter“ als Primäraktion. Wischen blättert wie die Knöpfe.
- **Bilder:** Board, Heute-Ansicht sowie Notizen und Wochenkalender sind gezeichnete Skizzen in den Farbrollen, keine Bildschirmfotos; ihre Beispielinhalte sind Platzhalter. Je Seite höchstens eine Signalfläche neben der Primäraktion. VoiceOver liest jedes Bild als ein Bild mit Beschreibung. Bei Bedienungshilfen-Schriftgrößen entfällt das Bild zugunsten des Textes.
- **Profil wählen:** „Lokal starten“ (Sekundär-Kapsel mit Tintenrand) bleibt im lokalen Profil. „Mit Apple anmelden“ ist der Systemknopf, hell schwarz und dunkel weiß. Am Mac kommt er aus AppKit und nimmt dieselbe Kapsel wie „Lokal starten“ an (40 pt hoch, zusammen höchstens 320 pt breit), weil der SwiftUI-Systemknopf dort seine eigene Höhe behält; Zeichen und Wortlaut bleiben die von Apple. Wer den Anmeldedialog schließt, bekommt keine Fehlermeldung. Nach der Anmeldung endet das Onboarding und die App öffnet „Einstellungen › Profil“, wo der Apple-Arbeitsbereich wie bei jeder Anmeldung angelegt oder geöffnet wird (Nutzerentscheid 12.10.2026).
- **Bewegung reduzieren:** Seiten blenden über, statt zu gleiten.
- **Breite Ansicht:** Ab 720 pt Breite (iPad, Mac) stehen Bild und Text nebeneinander, links das Bild, rechts Überschrift und Erklärung; auf der Profilseite links die Frage, rechts die beiden Profile. Seitenpunkte und Knöpfe bleiben mittig darunter. Entschieden wird nach dem Platz des Fensters, nicht nach dem Gerät; bei Bedienungshilfen-Schriftgrößen bleibt die einspaltige Ansicht. Am Mac ist das Blatt 940 × 620 pt groß.

## Farben

Alle Farben kommen aus der Palette in `DesignPalette.swift`; Tests prüfen dort die Kontrastregeln für hell und dunkel. Views nutzen nur die Rollen (`.boardifyInk` usw.), keine eigenen Farbwerte und keine Systemfarben für Text und Flächen.

| Rolle | Hell | Dunkel | Verwendung |
| --- | --- | --- | --- |
| Papier (`paper`) | #F5F1EA | #161412 | Fenster- und Seitengrund |
| Karte (`card`) | #FCFAF6 | #1E1B18 | Kanban-Karten, Felder, Tags |
| Fläche 2 (`surface2`) | #ECE6DC | #29251F | abgesetzte Bereiche |
| Fläche 3 (`surface3`) | #DED6C9 | #363028 | Spur von Fortschrittslinien |
| Linie (`line`) | #281E0F · 14 % | #F5EEE1 · 13 % | Haarlinien zwischen Zeilen und um Karten |
| Tinte (`ink`) | #1A1612 | #F4EFE7 | Text, Abschnittslinien, Auswahl, Erledigt |
| Nebentext (`inkSecondary`) | #5F574D | #B7AFA4 | Projekt, Datum, Zähler, Erklärungen |
| Symbole (`inkTertiary`) | #8A8177 | #857D72 | nur Symbole und Platzhalterrahmen, nie Text |
| Signal (`signal`) | #E0821A | #F09A2E | Signalkarte und Primäraktion |
| Auf Signal (`onSignal`) | #3A2604 | #3A2604 | Schrift und Symbole auf Signal |
| Signal weich (`signalSoft`) | #E0821A · 12 % | #F09A2E · 14 % | seltene Hervorhebung auf Karte |
| Signal-Symbol (`signalSymbol`) | #B76A15 | #F09A2E | Symbol des gewählten Tabs, mindestens 3:1 |
| Gefahr (`danger`) | #B8291F | #FF7066 | Überfällig, Löschen, Fehler |
| Gefahr-Fläche (`dangerSurface`) | #B8291F · 10 % | #FF7066 · 14 % | Grund von Fehlermeldungen |

**Kontrast:** Text erreicht auf Papier, Karte und Fläche 2 mindestens 4,5:1, Symbole und bedeutungstragende Linien mindestens 3:1. Nebentext liegt hell bei 5,7–6,8:1, dunkel bei 7–8,5:1.

**Signal-Regel:** Orange steht nur als Fläche mit Tinte „Auf Signal“ darauf (5,1:1). Als Text-, Linien- oder Symbolfarbe auf Papier erreicht es nur 2,5:1 und ist dort verboten; für das Symbol des gewählten Tabs gibt es das dunklere „Signal-Symbol“. Je Bildschirm gibt es höchstens eine Signalkarte und eine Primäraktion.

**Akzent wie im Entwurf (vorläufig, Entscheidung vom 28.09.2026):**
- Orange markiert den ausgewählten Tab mit gefülltem Symbol in „Signal-Symbol“; die Beschriftung steht in Tinte. Das dunklere Orange erreicht hell 3,3:1 auf der Auswahlkapsel (Entscheidung vom 28.09.2026).
- Orange markiert außerdem die Hauptaktion als Signalfläche.
- Text, Zurück-Buttons, Links sowie ausgewählte Chips, Karten und Seitenleisten-Zeilen stehen in Tinte, Erledigt ebenfalls. Das Erledigt-Grün des Vorgängers entfällt.
- Orange steht nie als Schrift auf Papier. Wo ein Systemelement das nicht erlaubt, wird die Fläche gemessen und das Ergebnis im M7-Plan geführt.

**Spaltenfarben:** Spalten und Projekte tragen eine Farblinie aus zehn Farben. Hell sind sie abgedunkelt (mindestens 3:1), dunkel hell (mindestens 4,7:1). Die Farbe folgt der Position und ist nicht gespeichert: Die Erledigt-Spalte ist Grün, alle anderen Spalten und die Projekte der Seitenleiste nehmen die übrigen neun Farben in der Reihenfolge der Tabelle. Orange steht als Signalfarbe am Ende und erscheint erst als neunte offene Spalte (Nutzerentscheid vom 12.11.2026, ab 1.4; vorher war es die zweite Farbe, deshalb wechseln bestehende Spalten und Projekte ab Position 2 einmalig ihre Farbe). Eine wählbare Spaltenfarbe gibt es in 1.x nicht.

| Farbe | Hell | Dunkel |
| --- | --- | --- |
| Blau | #0A6FD6 | #5AA9FF |
| Lila | #9A3FD6 | #CD84F7 |
| Pink | #C72552 | #FF5C7E |
| Cyan | #16808F | #40C8E0 |
| Gelb | #8A6D00 | #FFD60A |
| Indigo | #5452D6 | #8584F0 |
| Mint | #1F807B | #66D4CF |
| Rot | #C4351F | #FF6B5E |
| Orange | #B85F05 | #FFB340 |
| Grün (nur Erledigt) | #1E8039 | #62D47E |

Die Erledigt-Spalte ist grün. Alle anderen Spalten wechseln der Reihe nach durch die übrigen neun Farben, sodass keine offene Spalte fertig aussieht (`DesignColumnColor.forColumn`). Farbe ist nie die einzige Information: Der Spaltenname steht immer daneben.

## Typografie

Prosa steht in SF Pro, alles Zählbare (Zeit, Datum, Fortschritt, Priorität, Zähler) in SF Mono. Alle Stile sind Textstile und wachsen mit Dynamic Type. Die Namen stehen in `BoardifyStyle.swift`.

| Element | Stil (iOS) | Mac |
| --- | --- | --- |
| Tageszahl | 72 pt Light, wächst mit `largeTitle` (`DayNumber`) | 88 pt |
| Seitentitel (Board) | `title`, fett (28 pt) | Systemgröße |
| Spaltenkopf | `headline`, fett | Systemgröße |
| Signalkarte, Titel | `title2`, fett | Systemgröße |
| Aufgabenzeile | `body`, Medium | Systemgröße |
| Kartentitel | `callout`, Semibold | Systemgröße |
| Nebentext | `footnote` in Nebentext-Farbe | Systemgröße |
| Abschnittslabel | `caption`, SF Mono, fett, Versalien, Laufweite 0,8 | Systemgröße |
| Metazeile | `caption2`, SF Mono | Systemgröße |
| Termin-Uhrzeit | `subheadline`, SF Mono, Semibold | Systemgröße |

Abschnittslabels wie „ÜBERFÄLLIG“ stehen im String-Katalog bereits in Versalien, auf Deutsch und Englisch. Eine Umwandlung zur Laufzeit gibt es nicht, damit jede Sprache ihre Schreibung selbst bestimmt. Vom Nutzer eingegebene Texte bleiben, wie sie sind.

## Formen und Maße

- **4-pt-Raster:**
  - iPhone und iPad: Seitenrand 20, Zeilen vertikal 12.
  - Mac: Seitenrand 24–32, Zeilen 10.
  - Überall: Karte innen 12–14, Abschnitte 22–26 auseinander.
- **Radien, immer „continuous“:**
  - Signalkarte 18 auf iPhone und iPad, 16 am Mac.
  - Karte 14 auf iPhone und iPad, 12 am Mac.
  - Seitenleisten-Zeile und Banner 8.
  - Chips und Buttons als Kapsel.
- **Linien:** Haarlinie 1 pt in Linienfarbe, Abschnittslinie 1,5 pt Tinte, Spaltenlinie 2 pt Spaltenfarbe, Fortschrittslinie 2 pt (Spur Fläche 3, Anteil Tinte).
- **Keine Schatten, keine Verläufe, kein Glas als Schmuck.** Seitenleiste, Board und am Mac auch die Fensterleiste liegen auf Papier (Nutzerentscheid vom 30.09.2026); Systemmaterialien bleiben dort, wo die Plattform sie selbst zeichnet, etwa bei Tab-Leiste, Knöpfen und dem Titelbereich über dem Inspector.

## Grundbausteine

- **Abschnittskopf** (`SectionHeader`): Label in Versalien über einer 1,5-pt-Tintenlinie, rechts optional ein Zähler. Überfällige Abschnitte zeigen Label und Zähler in Gefahr-Rot.
- **Zeilen:** flach auf Papier, getrennt durch Haarlinien, ohne Kartenstapel. Eine Aufgabenzeile hat:
  - links den Abhak-Kreis,
  - den Titel in `body` Medium,
  - darunter die Metazeile in SF Mono mit Priorität, Projekt und Fälligkeit.

  Überfälliges steht als „−1 T“ in Gefahr-Rot.
- **Abhak-Kreis** (`CheckCircle`): 22 pt, am Mac 20 pt, bei Unterschritten 16–20 pt und im Aufgabentitel 26 pt. Offen ist er ein Tintenring mit 1,5 pt. Erledigt ist er mit Tinte gefüllt und trägt einen Haken in Papierfarbe; der Titel wird dann durchgestrichen und in Nebentext-Farbe gesetzt. Der umgebende Button trägt das VoiceOver-Label.
- **Priorität** (`PriorityMark`): P1 ist ein volles, P2 ein halbes und P3 ein leeres Quadrat, immer mit dem Kürzel daneben. In der Aufgabe steht zusätzlich das Wort: „P1 · Hoch“. Ohne Priorität gibt es keine Marke. VoiceOver spricht „Priorität hoch“ statt der Form.
- **Kanban-Karte:**
  - Kartenfläche mit Haarlinie, links der Abhak-Kreis (20 pt, am Mac 18 pt), daneben der Titel in `callout` Semibold. Nutzerentscheid vom 28.09.2026: Der Kreis bleibt, die Prioritätsmarke steht wie in „Heute“ in der Metazeile.
  - Die Metazeile in SF Mono nennt Prioritätsmarke mit Kürzel, Fälligkeit, Unterschritte („2/5“) und Anhänge („1 ANHANG“). Fälligkeit: Überfälliges als „−1 T“ fett in Gefahr-Rot, „HEUTE“ fett in Tinte, „MORGEN“, sonst das Datum als „30.09.“, in einem anderen Jahr mit Jahr. Wird die Zeile zu lang, bricht sie um.
  - Tags stehen in einer eigenen Mono-Zeile („#launch #design“). Der Fortschritt läuft als 2-pt-Linie an der Unterkante, sobald ein Unterschritt erledigt ist.
  - Erledigte Karten sind kompakt: gefüllter Kreis, Titel durchgestrichen in Nebentext-Farbe, darunter der Zeitpunkt („HEUTE 08:12“, „GESTERN“, „27.09.“). Die Erledigt-Spalte zeigt alle erledigten Karten, ohne Einklappen (Nutzerentscheid vom 28.09.2026).
  - Eine ausgewählte Karte bekommt einen 1,5-pt-Tintenrand und keine Tönung; so zeigt sich auch der Tastaturfokus.
  - VoiceOver liest den Kreis als eigenen Button („„Titel“ als erledigt markieren“) und den Rest der Karte als einen Button mit Titel, Priorität, Fälligkeit, Unterschritten, Anhängen und Tags.
- **Spaltenkopf:** Name in `headline` fett, daneben die Zahl der Karten in SF Mono, rechts „···“ mit „Spalte bearbeiten“ und den Verschiebe-Aktionen, darunter die 2-pt-Linie in Spaltenfarbe. Ein Tipp auf den Namen öffnet die Spalte zum Bearbeiten. „Aufgabe hinzufügen“ steht unter den Karten jeder offenen Spalte hinter einer gestrichelten Haarlinie und legt die Aufgabe in dieser Spalte an; die Erledigt-Spalte hat keinen. Nach der letzten Spalte folgt „+ Spalte“ mit gestricheltem Rahmen in Symbolfarbe.
- **Signalkarte „Als Nächstes“:** Signalfläche mit Label in SF Mono Versalien, rechts die Restzeit („IN 40 MIN.“). Darunter stehen der Titel in `title2` fett und eine Zeile mit Uhrzeit und der ersten Zeile der Terminnotiz; einen eigenen Ort kennt ein Termin nicht. Was sie zeigt (Nutzerentscheid vom 28.09.2026, `TodayNextUp`):
  - den Termin von heute, der gerade läuft oder als Nächstes beginnt. Läuft er, heißt das Label „JETZT“ und rechts steht „NOCH 20 MIN.“. Ganztägige Termine und solche, die an einem früheren Tag begonnen haben, zählen nicht.
  - ohne solchen Termin die oberste Aufgabe unter Überfällig, sonst unter Fällig heute, rechts „ÜBERFÄLLIG“ oder „FÄLLIG HEUTE“, darunter Priorität und Projekt.
  - Ist nichts offen, entfällt die Karte.

  Die Restzeit zählt Minuten wie die Uhr: Um 9:20 beginnt ein Termin um 10:00 in 40 Minuten. Beginn und Ende gelten dagegen sekundengenau; die Karte aktualisiert sich zu jeder vollen Minute und genau zu Beginn und Ende eines Termins. Ein Tipp öffnet den Termin zum Bearbeiten beziehungsweise das Board des Projekts.
- **Chips:** Kapseln mit SF-Mono-Text. Der aktive Filter ist mit Tinte gefüllt und trägt Papierschrift, die anderen haben einen Haarlinienrand. Tags liegen auf Kartenfläche; „+ Tag“ hat einen gestrichelten Rand in Symbolfarbe.
- **Buttons:**
  - Primär (`BoardifyPrimaryButtonStyle`): Signal-Kapsel mit Schrift „Auf Signal“. Gesperrt steht sie auf Fläche 2 mit Nebentext.
  - Sekundär: Kapsel mit 1,5-pt-Tintenrand.
  - Zerstörend: Text in Gefahr-Rot mit Auslassungspunkten und immer mit Bestätigung.
- **Leerzustand** (`BoardifyEmptyState`): eine große „0“ in Light und Nebentext-Farbe, ein Titel, ein Satz Erklärung und höchstens zwei Handlungen, davon eine primär.
- **Fehlermeldung** (`BoardifyErrorBanner`): Banner mit Radius 8 auf Gefahr-Fläche mit 1-pt-Rand in Gefahr-Rot. Darin stehen ein „!“, der Titel, die Erklärung in Nebentext und die nächste Handlung als Textbutton mit Symbol.
- **Widerrufen-Hinweis:** Banner mit Radius 8 in Tinte mit Papierschrift, unten über dem Inhalt; „Widerrufen“ ist ein Textbutton. Er bleibt, solange er den VoiceOver- oder Tastaturfokus hat.

## Plattformregeln für die Umsetzung

Die Entwürfe zeichnen einige Bedienelemente selbst; umgesetzt werden die Systemelemente der Plattform, in den Farben und Schriften dieser Regeln:

- **Navigation:**
  - Das iPhone nutzt eine System-Tab-Leiste mit SF Symbols statt der gezeichneten Glyphen: Heute · Projekte · Einstellungen (Entscheidung vom 28.09.2026; der dritte Tab heißt seit dem 11.10.2026 „Einstellungen“ mit dem Zahnrad). Die Auswahl zeigt die System-Kapsel und das gefüllte Symbol in „Signal-Symbol“, die Beschriftung bleibt in Tinte.
  - Notizen und Kalender öffnen im Projekt. Projektübergreifende Notizen und einen globalen Kalender gibt es in 1.0 nicht, auch nicht in der Seitenleiste.
  - iPad und Mac nutzen `NavigationSplitView` mit Seitenleiste, Toolbar und Inspector. Die Aktionen (+) hängen am Inhaltsbereich, damit sie auch bei ausgeblendeter Seitenleiste sichtbar bleiben.
  - iPhone Duo: Das Außendisplay folgt dem iPhone-Aufbau. iOS stellt dort Kamera, Statusleiste, Aktionen und Tabs in eine eigene Spalte am rechten Rand; eigene Bedienelemente liegen nie in diesem Bereich, und die Spalten des Boards enden seitlich am Rand dieser Spalte, statt darunter durchzulaufen (Nutzerentscheid vom 11.10.2026). Das Innendisplay folgt dem iPad-Aufbau mit Seitenleiste (Entscheidung vom 28.09.2026). Was nur im breiten Aufbau erscheint, etwa die Zeile „Dateien hierher ziehen“ bei den Anhängen, richtet sich nach dem Platz des Fensters und nicht nach dem Gerätetyp.
- **Begriff:** Die App sagt „Projekt“, auch wo der Entwurf „Board“ schreibt (Entscheidung vom 28.09.2026). „Board“ heißt nur die Kanban-Ansicht im Projekt.
- **Seitenleiste auf iPad und Mac:**
  - Oben steht „Heute“ mit Sonnen-Symbol und der Zahl überfälliger Aufgaben als „2!“ in Gefahr-Rot. Auf einer Auswahl steht die Zahl in der Auswahlschrift, denn Rot erreicht auf der grauen Auswahl nur 3,7–4,3:1; das „!“ trägt die Bedeutung.
  - Darunter folgen das Label PROJEKTE und je Projekt eine Zeile: Farblinie an der Stelle des Symbols, Titel und rechts die Zahl offener Aufgaben in SF Mono. Alle Titel beginnen auf einer Linie.
  - Am Ende steht „Neues Projekt“ in Nebentext-Farbe.
  - Symbole bleiben einfarbig und nehmen nicht die Akzentfarbe an.
  - Am Fuß steht hinter einer Haarlinie das aktive Profil: Bild oder Initialen, Name und die Art (LOKALES PROFIL oder APPLE-PROFIL). Ein Klick öffnet die Einstellungen: am Mac das Einstellungsfenster, auf dem iPad das Blatt.
  - Auf dem iPad trägt die Seitenleiste den Titel „Boardify“.
  - Die Seitenleiste liegt auf iPad und Mac auf Papier statt auf dem grauen Systemmaterial (Nutzerentscheid vom 30.09.2026).
  - Auswahl auf iPad und Mac: eine Kapsel in Tinte mit Papierschrift, hell und dunkel; Titel, Zahlen und „2!“ stehen darauf in Papier. Die Systemliste bleibt für Auswahl, Tastatur und VoiceOver, nur ihre eigene Hervorhebung ist durchsichtig.
- **Tab „Projekte“ auf dem iPhone:** dieselben Projektzeilen flach auf Papier mit Haarlinien unter dem großen Titel, ohne eigenes Label. Der Tab „Einstellungen“ zeigt die Übersicht der Einstellungen unter dem großen Titel „Einstellungen“.
- **Umschalter Board · Notizen · Kalender:** Unterstrich-Reiter wie im Entwurf (vorläufig, Entscheidung vom 28.09.2026): eigene Reiterleiste mit Tintenunterstrich unter dem aktiven Reiter und Haarlinie darunter. Als eigenes Bedienelement braucht sie volle Zugänglichkeit:
  - VoiceOver nennt jeden Reiter als Tab mit Zustand „ausgewählt“.
  - Tastatur und Fokus funktionieren auf Mac und iPad.
  - Die Bedienfläche ist auf dem iPhone mindestens 44 pt hoch.
  - Die Schrift wächst mit Dynamic Type. Passen die Reiter bei den größten Schriftgrößen nicht nebeneinander, scrollt die Leiste seitlich.
- **Hauptaktion auf dem iPhone:** Eine frei schwebende Taste gibt es nicht. „Aufgabe hinzufügen“ liegt im „+“ oben und unter jeder offenen Spalte (Nutzerentscheid vom 28.09.2026). Eine System-Toolbar-Aktion unten erscheint neben der Tab-Leiste nicht.
- **Board:**
  - Die Spalten liegen flach auf Papier nebeneinander und scrollen seitlich; jede Spalte scrollt ihre Karten für sich.
  - Spaltenbreite: iPhone 296 pt, sodass die nächste Spalte am Rand hereinschaut; iPad 272 pt, Mac 248 pt; bei Bedienungshilfen-Schriftgrößen 360 pt, am Mac 320 pt.
  - Filter-Chips aus dem Entwurf gibt es in 1.0 nicht (Nutzerentscheid vom 28.09.2026). Die Suche kam am 02.10.2026 als Projektsuche dazu (siehe „Suche im Projekt“).
  - Ohne Projekt, ohne Auswahl oder ohne Spalten zeigt das Board den Leerzustand, bei einem Ladefehler die Fehlermeldung. Hinweise wie „Nur Lesen“, „Kopie läuft“ oder „Keine Erledigt-Spalte“ stehen als Banner mit Radius 8 auf Fläche 2 mit Haarlinie und Symbol über dem Board.
- **Heute:**
  - Die Tageszahl ist die Überschrift der Seite; die Leiste trägt „Heute“ deshalb klein.
  - Unter 720 pt Breite (iPhone, iPhone Duo außen, iPad hochkant neben der Seitenleiste) steht alles in einer Spalte: Tageszahl mit Wochentag und Monat, rechts daneben die Zähler „2 überfällig · 2 Termine · 3 fällig“, dann die Signalkarte, ÜBERFÄLLIG, TERMINE HEUTE und FÄLLIG HEUTE. Passen die Zähler nicht daneben, stehen sie in einer Zeile darunter.
  - Ab 720 pt (Mac, iPad quer): links eine 300-pt-Spalte mit Tageszahl, Monat und Kalenderwoche, Zählern, Signalkarte und Terminen, rechts die Aufgaben einzeilig. Gibt es keine Aufgaben, stehen die Termine rechts.
  - Bei Bedienungshilfen-Schriftgrößen gilt immer die eine Spalte; Tageszahl, Datum und Zähler stehen untereinander.
  - Eine Aufgabenzeile öffnet beim Tippen das Board ihres Projekts; der Abhak-Kreis erledigt sie, und das Kontextmenü bietet beides.
  - Eine Terminzeile zeigt links die Beginnzeit in SF Mono und unter dem Titel Dauer, Wiederholung und Projekt („45 Min. · Wöchentlich · Website Relaunch“). Die Zeitspalte ist nie leer (Nutzerentscheid vom 12.10.2026): Ein ganztägiger Termin und der mittlere Tag eines mehrtägigen zeigen dort „GANZ-/TÄGIG“ in zwei Zeilen SF Mono Versalien, der letzte Tag eines mehrtägigen Termins mit Uhrzeit „BIS“ über der Endzeit; unter dem Titel steht dann nur noch „Tag 2 von 3“ samt Wiederholung und Projekt. Bei sehr großer Schrift entfällt die Spalte, und „Ganztägig“ oder „bis 17:00“ stehen wie bisher unter dem Titel.
  - Erledigtes verschwindet nach dem Widerrufen-Hinweis; der Zähler von FÄLLIG HEUTE nennt die offenen Aufgaben. Das „1 / 3“ des Entwurfs mit durchgestrichenen Aufgaben gibt es in 1.0 nicht (Nutzerentscheid vom 28.09.2026).
- **Aufgabe:** Auf dem iPhone öffnet sie als eigener Bildschirm über ihrem Projekt, mit Zurück-Pfeil und „Fertig“; solange ungesicherter Text im Feld steht, fehlt der Zurück-Pfeil, und „Fertig“ speichert oder erklärt, warum nicht. Auf iPad und Mac erscheint sie im Inspector rechts neben dem Board (320–560 pt, ideal 400); reicht die Breite nicht, etwa auf dem iPad hochkant, legt das System den Inspector über das Board. Drehen lässt die Aufgabe offen, „Heute“ lässt sie für später stehen; sie schließt mit „Fertig“, beim Löschen, wenn eine andere Aufgabe öffnet oder ein anderes Projekt gewählt wird. Wird dabei ein getippter Text abgelehnt, bleibt sie offen und erklärt, warum. Der Inhalt liegt flach auf Papier (Nutzerentscheide vom 29.09.2026):
  - oben der Abhak-Kreis mit 26 pt und der Titel in `title2` fett; erledigt ist der Titel durchgestrichen in Nebentext-Farbe.
  - darunter zwischen zwei Haarlinien das Schlüssel-Wert-Raster mit Labels in SF Mono: PRIORITÄT („P1 · Hoch“, Menü), FÄLLIG AM (Datum, überfällig in Gefahr-Rot mit „−1 T“, sonst mit HEUTE oder MORGEN wie auf der Karte; ein Tipp öffnet Schalter und Kalender), SPALTE (Farblinie und Name, Menü; die Erledigt-Spalte erledigt die Aufgabe) und PROJEKT nur als Anzeige, weil Aufgaben das Projekt nicht wechseln. Bei Bedienungshilfen-Schriftgrößen steht der Wert unter dem Label.
  - die Beschreibung als mehrzeiliger Text, gespeichert beim Verlassen des Felds.
  - SCHRITTE mit „2/5“ und Fortschrittslinie; je Schritt Abhak-Kreis, Titel und „···“ mit Umbenennen, Nach oben, Nach unten und Löschen (auch im Kontextmenü und für VoiceOver), darunter „Schritt hinzufügen“.
  - TAGS als Chips mit „+ Tag“; beides öffnet die Tag-Auswahl zum Zuweisen, Anlegen, Umbenennen und Löschen. Ein Chip lässt sich per Kontextmenü oder VoiceOver-Aktion entfernen.
  - ANHÄNGE mit „BIS 25 MB“, danach „Aufgabe löschen …“ in Gefahr-Rot mit Bestätigung.
- **Notizen** (Nutzerentscheide vom 01.10.2026):
  - Die Liste liegt flach auf Papier mit Haarlinien. Jede Zeile zeigt den Titel, rechts in SF Mono das Änderungsdatum („GERADE EBEN“, „VOR 9 MIN.“, „HEUTE 08:12“, „GESTERN“, „23.09.“), darunter die ersten beiden Textzeilen, wie die Notiz sie zeigt (ohne Markdown-Zeichen, Code unverändert), je in einer eigenen Zeile in Nebentext-Farbe; bei Bedienungshilfen-Schriftgrößen darf jede einmal umbrechen, und eine Metazeile: den Stand der Checkliste („1/4“) oder sonst die Wortzahl („312 WÖRTER“). Passt das Datum nicht neben den Titel, steht es darunter.
  - Unter der Liste steht „Neue Notiz“ mit Plus in Nebentext-Farbe, wie „Aufgabe hinzufügen“ im Board.
  - Leerzustand und Ladefehler nutzen die Boardify-Bausteine.
  - Eine Notiz öffnet wie die Aufgabe: auf dem iPhone als eigener Bildschirm über der Liste, auf iPad und Mac rechts neben der Liste (Liste 340 pt, am Mac 300 pt, getrennt durch eine Haarlinie). Die geöffnete Notiz ist in der Liste mit Fläche 2 und einem 3-pt-Tintenstrich am Rand markiert; ohne geöffnete Notiz steht rechts ein kurzer Hinweis, und während eine neue Notiz geschrieben wird, ist keine Zeile markiert. Reicht die Breite nicht für Liste und mindestens 320 pt Notiz (schmales Mac-Fenster, iPad hochkant neben der Seitenleiste), zeigt die Fläche eines von beiden: die Liste oder die Notiz mit „Notizen“ als Weg zurück.
  - Die Notiz zeigt zuerst den Lesemodus: Titel in `title2` fett, das Änderungsdatum in SF Mono, eine Haarlinie, den Text und die Anhänge. Überschriften im Text bleiben unter dem Titel: halbfett, die erste Stufe 1,2-mal, die zweite 1,1-mal so groß wie der Text, alle weiteren in Textgröße; bei Bedienungshilfen-Schriftgrößen stehen alle in Textgröße und unterscheiden sich nur durch das Gewicht. Checklisten zeigen den Abhak-Kreis der Aufgaben; VoiceOver liest den Eintrag, aber noch nicht, ob er abgehakt ist (Nutzerentscheide vom 12.11.2026, ab 1.4). In der Leiste steht „Bearbeiten“ als Wort und „Löschen“ abgesetzt in eigener Gruppe als Papierkorb-Symbol, damit der Titel „Notiz“ auch bei größter Schrift ganz stehen bleibt. Eine neue Notiz heißt in der Leiste „Notiz anlegen“, wie im Plus-Menü. „Bearbeiten“ schaltet dieselbe Fläche um: Titel als Feld, Umschalter Bearbeiten · Vorschau, Quelltext in SF Mono auf Kartenfläche mit Haarlinie, darunter ANHÄNGE. Es gibt keine Blätter mehr.
  - Im Bearbeiten-Modus führen nur „Abbrechen“ und „Sichern“ hinaus; auf dem iPhone fehlt dann der Zurück-Pfeil. Ungesicherte Änderungen fragen nach, bevor eine andere Notiz, eine neue Notiz, ein anderes Projekt oder das Schließen sie verwerfen würde.
  - Die Projektsuche zeigt in der Liste nur die Notizen, die sie findet; eine geöffnete Notiz bleibt offen, auch wenn die Suche sie ausblendet.
  - Tags (Nutzerentscheid vom 02.10.2026): Notizen tragen dieselben Tags wie Aufgaben. Die Metazeile der Liste nennt sie nach Checkliste oder Wortzahl („1/4 · #launch“); in der Notiz stehen sie im Lesemodus unter dem Datum als Chips mit „+ Tag“, wie in der Aufgabe. Chip oder „+ Tag“ öffnen dieselbe Tag-Auswahl; Zuweisen speichert sofort und gehört nicht zum Textentwurf. Ein Tag-Wechsel zählt als Änderung der Notiz: Datum und Platz in der Liste folgen. Die Projektsuche findet Notizen auch über ihre Tag-Namen. Ein gelöschter Tag verschwindet von Aufgaben und Notizen.
  - Tag-Auswahl (Nutzerrückmeldung vom 02.10.2026, für Aufgabe und Notiz): ein Blatt auf Papier statt des Systemformulars. Unter TAGS mit „2/3“ steht je Tag eine Zeile mit Abhak-Kreis, Farbpunkt und „#name“; die Zeile weist zu oder entfernt, „···“ bietet Bearbeiten und Löschen. Unter NEUER TAG stehen das Namensfeld auf Kartenfläche, die sechs Farben als Punkte (die gewählte mit Tintenring, VoiceOver nennt den Farbnamen) und „Tag anlegen“ als Hauptaktion. „Tag bearbeiten“ nutzt dasselbe Feld und dieselben Farbpunkte. Am Mac zeichnet das Blatt Titel und Tasten selbst, weil die Leisten eines Mac-Blatts sonst auf dem Systemhintergrund blieben.
  - Blätter zum Anlegen und Bearbeiten (Nutzerentscheid vom 04.10.2026): „Aufgabe anlegen“, „Projekt anlegen“, „Spalte anlegen“ und „Spalte bearbeiten“, „Schritt bearbeiten“, der Termin-Editor und „Profil bearbeiten“ liegen wie die Tag-Auswahl auf Papier statt im Systemformular. Der Titel steht in einem Feld auf Karte mit Haarlinie, der Platzhalter in Nebentext. „Aufgabe anlegen“ zeigt darunter dieselben Zeilen wie die offene Aufgabe (PRIORITÄT · FÄLLIG AM · SPALTE). Schalter, Datum und Auswahl stehen als Zeilen mit Haarlinie darunter; bei sehr großer Schrift rutscht der Wert unter die Beschriftung. Löschen steht unten als roter Text ohne Fläche, wie „Aufgabe löschen …“. Auf iPhone und iPad stehen oben links das Kreuz und rechts der Haken als Systemzeichen statt Textknöpfen, damit der Titel ganz stehen bleibt; der Haken ist mit Tinte gefüllt, sobald er bestätigen kann, und VoiceOver liest „Abbrechen“ und „Sichern“. Bestätigt wird überall mit „Sichern“, am Mac als Wort; nur die Tag-Auswahl und die offene Aufgabe sagen „Fertig“, weil sie nur schließen. Die Blätter heißen wie die Einträge im Plus-Menü, etwa „Termin anlegen“ (Nutzerentscheide vom 12.11.2026, ab 1.4). Am Mac zeichnet das Blatt Titel und Knöpfe selbst. Die Backup-Wiederherstellung folgte mit dem Profil (0d-7); nicht umgestellt ist die Schnellerfassung in der Menüleiste.
  - Verweise zwischen Notizen gibt es in 1.0 nicht.
- **Kalender** (Look nach Nutzerentscheid vom 02.10.2026; Woche · Monat und fällige Aufgaben nach Nutzerentscheid vom 04.10.2026):
  - Oben steht der Monat in `title3` halbfett, in der Wochenansicht mit der Kalenderwoche („Oktober 2026 · KW 40“); rechts die Pfeile für zurück und vor und „Heute“ in Tinte; darunter eine Haarlinie. „Heute“ ist nur dann ausgegraut, wenn heute gezeigt und gewählt ist. Die Pfeile bewegen einen Monat, in der Wochenansicht eine Woche. Bei großen Schriftgrößen stehen die Bedienelemente unter dem Monat.
  - Darunter der Umschalter Woche · Monat und das Raster: die Wochentage in SF Mono („MO DI MI …“, Wochenbeginn nach Region) und je Tag seine Zahl. Der gewählte Tag steht in einem Tintenkreis mit Papierschrift, heute in einem Tintenring; Tage der Nachbarmonate stehen in Nebentext. Unter der Zahl zeigt ein gefüllter Punkt Termine und ein offener Ring fällige Aufgaben, also zwei Formen statt zwei Farben. Tippen wählt den Tag und rollt die Liste zu ihm oder, wenn an ihm nichts ansteht, zum nächsten Tag mit Einträgen; das gilt auch beim erneuten Tippen auf den gewählten Tag, für „Heute“ und die Pfeile, bei reduzierter Bewegung ohne Animation; ein Tag des Nachbarmonats zeigt diesen Monat. VoiceOver liest je Tag Wochentag, Datum und „2 Termine, 3 fällig“.
  - Das Raster bleibt über der Liste stehen, damit ein gewählter Tag es nicht wegrollt, solange es höchstens 55 % der Höhe braucht und mindestens 440 pt da sind. Sonst ist es die erste Zeile der Liste und rollt mit: beim Monat auf dem iPhone, beim iPhone quer und bei sehr großer Schrift (Nutzerentscheid vom 12.11.2026, ab 1.4; vorher stand der Monat auf dem iPhone fest und ließ der Liste ein Fünftel). Entschieden wird nach dem Platz, nicht nach dem Gerät; die Woche bleibt auf dem iPhone stehen. Das Raster wächst bis zur Schriftgröße XXXL mit; darüber trägt die Liste die Angaben in voller Größe, und langes Drücken zeigt einen Tag groß.
  - Die Liste zeigt die Tage des Monats oder der gewählten Woche flach auf Papier, je Tag ein Abschnitt: das Label in SF Mono („FR 02.10. · HEUTE“, „SA 03.10. · MORGEN“, sonst „FR 09.10.“) über der Tintenlinie, rechts die Zahl der Termine und fälligen Aufgaben.
  - Eine Terminzeile ist die von „Heute“ ohne Projekt: links die Beginnzeit in SF Mono, daneben der Titel und darunter Dauer und Wiederholung („1 Std. · Wöchentlich“); zwischen den Zeilen eines Tages eine Haarlinie.
  - Unter den Terminen eines Tages stehen die offenen Aufgaben des Projekts, die an diesem Tag fällig sind: die Zeile aus „Heute“ ohne Projekt, mit Abhak-Kreis, Priorität und bei Überfälligkeit „−1 T“, die wichtigste zuerst. Der Abhak-Kreis steht in der Zeitspalte der Termine, sodass alle Titel eines Tages an derselben Kante beginnen und vorn immer Uhrzeit, „GANZ-/TÄGIG“ oder der Kreis steht. Die Spalte ist so breit wie ihr breitester Inhalt in der Liste, mindestens 52 pt: Jede Zeile meldet ihre Breite, die Liste gibt allen die größte. Die Messung gilt für den gezeigten Zeitraum, die Schriftgröße und die Region und beginnt bei einem Wechsel neu; innerhalb davon wird die Spalte beim Rollen nur breiter, nie schmaler. So stimmt die Kante auch bei 12-Stunden-Uhr, anderen Schriften und größerem Text. Der Kreis hakt ab, die Zeile öffnet die Aufgabe im Board. Erledigte Aufgaben verschwinden wie in „Heute“; zurückholen lässt sich eine Aufgabe in der Erledigt-Spalte.
  - Löschen: Wischen auf iPhone und iPad, Kontextmenü und VoiceOver-Aktion überall, außerdem im Termin selbst.
  - Leerzustand und Ladefehler nutzen die Boardify-Bausteine.
- **Suche im Projekt** (Nutzerentscheid vom 02.10.2026): Ein Systemsuchfeld „Im Projekt suchen“ filtert die Fläche, die gerade zu sehen ist, und behält seinen Text beim Wechsel zwischen Board, Notizen und Kalender.
  - Es steht auf iPad und Mac in der Leiste, auf dem iPhone unter dem großen Titel. Dort klappt es mit dem Titel ein, sobald Board-Spalte, Notizliste oder Kalenderliste nach unten rollen, und kommt am Anfang des Inhalts oder beim Herunterziehen zurück; eine laufende Suche bleibt stehen (Nutzerentscheid vom 12.11.2026, ab 1.4). Bei Bedienungshilfen-Schriftgrößen beginnt eine Fläche mit eingeklapptem Feld, Herunterziehen zeigt es. Weil Reiterzeile und seitliches Board zwischen Leiste und Listen liegen, melden die Listen ihr Rollen selbst an die Leiste.
  - Board: Nur passende Karten bleiben in ihren Spalten, die Spalten und ihre Zahl bleiben stehen. Gesucht wird in Titel, Beschreibung, Tag-Namen und Schritten. Verschieben bleibt möglich: Eine Karte, die ans Ende einer gefilterten Spalte gezogen wird, landet hinter der letzten sichtbaren Karte, nicht hinter den ausgeblendeten.
  - Notizen: Titel, Text und Tag-Namen. Kalender: Titel und Notiz der Termine sowie Titel und Beschreibung der fälligen Aufgaben im gezeigten Monat oder in der gezeigten Woche; Tage ohne Treffer entfallen aus der Liste, das Raster bleibt stehen.
  - Groß-/Kleinschreibung und Akzente spielen keine Rolle; mehrere Wörter müssen alle vorkommen. Ohne Treffer steht unter den Reitern „Keine Treffer“ mit dem Suchtext.
  - Ein anderes Projekt oder ein anderer Workspace beendet die Suche. Eine Suche über alle Projekte gibt es in 1.0 nicht.
- **Schnellerfassung:** Die Menüleisten-Erfassung am Mac liegt auf Papier: der Titel im Feld auf Karte, darunter „Projekt“ und „Fällig“ als Zeilen mit Haarlinie und Auswahlmenü, „Hinzufügen“ als Hauptaktion. Bestätigung und Fehler stehen als Wort mit Symbol in Tinte.
- **Widget „Heute“:** Es liegt auf Papier und nutzt dieselben Rollen: Titel und Aufgaben in Tinte, Nebenzeilen in Nebentext, Abschnittslabels in Großbuchstaben, Uhrzeiten in der Zahlenschrift, „Überfällig“ als Wort in Rot. Es bleibt in allen Rendering-Modi lesbar: akzentuiert und vibrierend (auch auf dem Sperrbildschirm) übernimmt das System die Farben, und „Überfällig“ steht dort nur als Wort.

## Plattformverhalten

- **Mac-Fenster:** Starboard öffnet am Mac bei jedem Start bildschirmfüllend (die Fläche ohne Menüleiste und Dock, kein Vollbildmodus). Eine zuletzt gewählte kleinere Fenstergröße wird nicht wiederhergestellt (Nutzerentscheid 12.10.2026).
- macOS: `NavigationSplitView`, Sidebar, Toolbar, Inspector, Menüleiste, Tastatur und Pointer.
- iPhone: kompakte native Navigation mit gut erreichbaren primären Aktionen.
- iPad: mehrspaltige Navigation und produktive Tastatur-/Pointer-Nutzung.
- Plattformspezifische Navigation wird nicht durch ein künstlich identisches Layout ersetzt.
- Board auf iPhone und iPad (Nutzerentscheid vom 04.10.2026): Ein Zug, der klar seitwärts beginnt, bewegt nur das Board; einer, der klar nach unten beginnt, zieht es nur zum Neuladen herunter. Die Richtung gilt, bis der Finger loslässt. Beginnt ein Zug genau schräg, lässt das System beide Richtungen zu.
- Offene Aufgabe (Nutzerentscheid vom 04.10.2026): Sie gehört zum Board. Der Wechsel zu Notizen oder Kalender schließt sie und speichert ihre Texte; wird ein Text abgelehnt, bleibt sie mit dem Board offen.
- Griffe am Mac (Nutzerentscheid vom 04.10.2026): Wo sich eine Spalte mit dem Zeiger ziehen lässt, steht bündig an ihrer Kante ein kurzer Griff in der Symbolfarbe (4 × 36 pt): an der rechten Kante der Seitenleiste und an der linken Kante der offenen Aufgabe. Er zeigt nur die Stelle; VoiceOver liest ihn nicht.
- Herunterziehen auf iPhone und iPad lädt neu und bestätigt das für einen Moment in der Leiste oben: grünes Häkchen (Spaltengrün) und „Aktualisiert“ in Tinte auf Karte. VoiceOver sagt es an; bei reduzierter Bewegung blendet es nur ein. Schlägt das Laden fehl, erscheint statt der Bestätigung die Fehlermeldung. Am Mac lädt ⌘R ohne Bestätigung.

## Kernzustände

Jedes Feature gestaltet mindestens:

- leer
- Inhalt
- Laden
- Fehler mit nächster Handlung
- offline beziehungsweise „iCloud wartet“
- nicht verfügbares iCloud-Konto
- Sign-in-with-Apple-Sitzung fehlt
- Attachment wird geladen oder ist lokal nicht verfügbar

## Profile

Das Profilmodell wird verständlich statt technisch formuliert:

- „Lokales Profil“: Daten bleiben auf diesem Gerät; ZIP-Backup ist die Sicherung.
- „Apple-Profil“: Mit Apple angemeldet und über das Geräte-iCloud-Konto synchronisiert.

Beim ersten Apple-Login erklärt ein einzelner Übernahmeschritt, dass der lokale Workspace kopiert wird und das Original erhalten bleibt. Sign in with Apple und Geräte-iCloud werden als zwei getrennte Voraussetzungen dargestellt.

Profil und Einstellungen sind eine Fläche namens „Einstellungen“ (Nutzerentscheid vom 11.10.2026). Sie liegt in „Tinte & Signal“ flach auf Papier:

- **Seiten:** Profil, Backup, Erinnerungen, am Mac Schnellerfassung, Erscheinungsbild, Datenschutz, Über Boardify. Jede Seite trägt ihren Namen als Titel und beginnt, wo es etwas zu erklären gibt, mit einem Satz in Nebentext; Aktionen, Schalter und Werte folgen als Zeilen mit Haarlinie.
- **iPhone und iPad:** eine Übersicht mit einer Zeile je Seite (Symbol, Name, rechts der aktuelle Wert, wo es einen gibt, und ein Pfeil). Die erste Zeile ist das aktive Profil: Bild oder das Symbol seiner Art auf Fläche 2, die Art in SF Mono, der Name fett. Ein Tipp öffnet die Seite. Auf dem iPad liegt das Ganze als Blatt über dem Board, mit „Fertig“.
- **Mac:** ein eigenes Einstellungsfenster über ⌘, und über den Profil-Fuß der Seitenleiste. Links stehen die Seiten als Liste mit der Tinten-Kapsel der Seitenleiste, rechts die gewählte Seite. Das Fenster ist so hoch, wie die Seite es braucht; passt eine Seite nicht auf den Bildschirm, scrollt nur die rechte Seite.
- **Seite „Profil“:** Oben steht das aktive Profil: Bild oder Symbol auf Fläche 2, darüber die Art in SF Mono („LOKALES PROFIL“, „APPLE-PROFIL“), der Name in `title2` fett und rechts „Bearbeiten“ in Tinte; darunter eine Haarlinie. Der Abschnitt APPLE-PROFIL zeigt die zwei Voraussetzungen als Zeilen mit Haarlinie (Symbol, Name, darunter der Stand in Worten), den Satz zum Gesamtstand und „Mit Apple anmelden“ als System-Knopf, hell schwarz und dunkel weiß. Der eine Schritt, den der Apple-Workspace gerade braucht, ist die Primäraktion der Seite; alle anderen Aktionen sind Text in Tinte. „Apple-Profil abmelden“ steht als roter Text ohne Fläche, darunter ebenso „Apple-Daten löschen …“; die Rückfrage dazu sagt, was gelöscht wird, dass es für alle Geräte gilt und wo vorher ein Backup entsteht. Hält ein Gerät noch einen Stand gelöschter Apple-Daten, stehen an derselben Stelle ein Satz in Tinte und zwei Textaktionen: „Stand als Backup sichern …“ und „Stand von diesem Gerät entfernen …“.
- **Hinweise** stehen linksbündig in Fußnotengröße: Erklärungen in Nebentext, Ergebnisse in Tinte, Fehler in Gefahr-Rot. Ein Fehler sagt immer in Worten, was nicht geklappt hat.
- **Seite „Backup“:** „Wiederherstellen?“ ist ein Blatt auf Papier: die Zahlen „Jetzt“ und „Im Backup“ als Raster, darunter die Folge in Worten und „Arbeitsbereich ersetzen“ als roter Text. Die Leiste trägt nur „Abbrechen“. Ein laufender Export oder eine Wiederherstellung läuft weiter, wenn die Seite oder das Fenster verlassen wird.
- **Seite „Erscheinungsbild“:** „Wie das System“, „Hell“ oder „Dunkel“ als drei Zeilen, die gewählte mit Haken. Die Wahl gilt je Gerät für die App; Widgets folgen dem System, und das steht als Satz über den Zeilen.
- **Seite „Über Starboard“:** Version und Build als Zeilen, die Werte in Nebentext; danach „Im App Store bewerten“ und „Feedback senden“ als Links nach außen (Pfeil nach rechts oben) und „Open-Source-Lizenzen“ als Zeile mit Chevron. Sie öffnet ein Blatt, oben Starboard selbst: Name als Überschrift, Lizenz `GPL-3.0-or-later`, ein Satz, dass Name und App-Icon ausgenommen sind, und der unterstrichene Link „Quellcode auf GitHub“ mit der ausgeschriebenen Adresse darunter. Danach die Open-Source-Projekte in der App: Name als Überschrift, Lizenzname und unterstrichener Link „Projektseite“, darunter der vollständige Lizenztext in Absätzen auf einer zurückgenommenen Fläche, auswählbar. Der Text wird für den Bildschirm neu umbrochen (`LicenseText`), der Wortlaut bleibt unverändert.

## Accessibility und Sprache

- Deutsch als Source Language, vollständige englische Übersetzung.
- Dynamic Type auf iOS/iPadOS; skalierbare Typografie auf macOS.
- VoiceOver-Namen beschreiben Zweck statt Symbol.
- Status nie ausschließlich über Farbe: Priorität als Form plus Kürzel, Spalten mit Namen, Überfälliges mit „−1 T“ und Abschnittslabel.
- Die Farbrollen halten die Kontrastregeln aus „Farben“ ein; neue Rollen kommen nur mit Test in `DesignPaletteTests`.
- Formen, die nur schmücken oder neben ihrem Text stehen (Prioritätsmarke, Abhak-Kreis, Linien), sind für VoiceOver ausgeblendet; ihr Zustand steht im Label des Elements.
- ausreichende Bedienflächen und Kontraste.
- Reduce Motion respektieren.
- vollständige Tastatur-, Fokus- und Pointer-Bedienung auf macOS/iPadOS.
