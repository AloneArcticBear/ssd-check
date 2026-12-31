<!-- claude -->
# SSD-Check

Eine Mac-App, die zeigt, was auf der SSD Platz belegt, und Vorschläge zum Aufräumen macht.
Angekreuztes kommt nach einer Rückfrage in den Papierkorb. Endgültig gelöscht wird nur, was du im Papierkorb eines anderen Benutzers auswählst und bestätigst.

## Herunterladen

[Neueste Version laden](https://github.com/AloneArcticBear/ssd-check/releases/latest), für macOS 14 oder neuer auf Macs mit Apple-Chip oder Intel-Prozessor.
Die App ist nicht von Apple beglaubigt. Wie du sie trotzdem öffnest, steht im Release.

![Übersicht mit Vorschlägen](Bilder/uebersicht.jpg)

| Speicher als Bild | Vergleich mit früheren Scans |
|---|---|
| ![Speicher als Bild](Bilder/bild.jpg) | ![Veränderungen](Bilder/veraenderungen.jpg) |

## Was sie kann

- Gesperrte Ordner lassen sich nach drei Warnungen freischalten, macOS selbst und ganze Benutzerordner nicht
- Ganzen Mac, einzelne Ordner, andere Benutzer oder Laufwerke scannen
- Zeigt, wie viel belegter Platz im Scan fehlt und woran das liegen kann
- Vorschläge nach Kategorien, getrennt in „sicher“ und „erst prüfen“: Caches, Entwicklung, App-Daten, alte Installer und mehr
- Alle Ordner durchsehen, als Symbole, Liste, Spalten oder Galerie wie im Finder, oder als Bild: große Fläche, viel Platz
- Doppelte Dateien finden, in der Liste bleibt immer eine Kopie stehen
- Apps samt Einstellungen, Caches und Daten entfernen
- Vergleich mit früheren Scans: was gewachsen und was geschrumpft ist
- Große Dateien nach iCloud auslagern, ohne sie zu löschen
- Auf Wunsch Warnung bei wenig Platz, mit Symbol in der Menüleiste
- Ausnahmen für alles, was nie vorgeschlagen werden soll
- Lokale Schnappschüsse von Time Machine anzeigen
- Sortieren nach allen Kriterien des Finders und nach dem rückwärts gelesenen Namen
- Vorschau mit der Leertaste
- „Für KI kopieren“: Infos zu einem Ordner kopieren und eine KI fragen, ob man ihn noch braucht
- „Alles für KI kopieren“: Vorschläge und größte Ordner als fertige Frage kopieren und sich beraten lassen
- Programme beobachten: Welches deiner Programme schreibt gerade wie viel, und in welche Dateien?
- Updates: fragt höchstens einmal am Tag bei GitHub nach und installiert neue Versionen mit einem Klick, abschaltbar im Menü „SSD-Check“
- Fünf Sprachen: Deutsch, Englisch, Französisch, Spanisch und Italienisch, umschaltbar über die Weltkugel
- Andere Benutzer mit Admin-Passwort scannen und aufräumen, mit eigener Rückfrage für jeden Eintrag

## Bauen

Voraussetzungen: macOS 14 oder neuer und die Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/AloneArcticBear/ssd-check.git
cd ssd-check
./App/build.sh
open SSD-Check.app
```

Tests: `./App/test.sh`

Für vollständige Ergebnisse braucht die App Festplattenvollzugriff
(Systemeinstellungen → Datenschutz & Sicherheit). Nach jedem neuen Bauen fragt macOS eventuell erneut nach Rechten.

`./App/certificate.sh` legt einmalig ein eigenes Zertifikat an, das auf dem Mac bleibt. Damit gebaute Versionen behalten nach Updates ihre Rechte.
Die App installiert nur Updates, die mit dem Zertifikat aus `appSigner` in `App/Sources/Updater.swift` signiert sind.

## Übersetzen

Die deutschen Texte stehen im Quellcode, die Übersetzungen in `App/Languages/<Sprache>.lproj/Localizable.strings`.
Für eine neue Sprache dort einen Ordner anlegen und sie in `App/Sources/Language.swift` eintragen.
`./App/test.sh` prüft, ob Texte fehlen. Die Übersetzungen stammen von Claude, Korrekturen sind willkommen.

## Im Terminal

`ssd_check.py` ist die ältere Version fürs Terminal. Sie braucht nur Python 3 und kann weniger als die App.

```bash
python3 ssd_check.py
```

## Hinweise

- Benutzung auf eigene Gefahr. Schau dir vor dem Löschen an, was du angekreuzt hast, und habe ein Backup.
- Das Scannen und Löschen bei anderen Benutzern ist neu und mit echten Admin-Rechten noch nicht getestet.
- Der Code ist mit Hilfe von Claude entstanden.

## Lizenz

[MIT](LICENSE)
