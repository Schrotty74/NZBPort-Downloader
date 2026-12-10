<img src="app-icon.png" alt="NZBPort Downloader" width="112">

# NZBPort Downloader für macOS

[English](README.md) · [Beta 3 herunterladen](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.3) · [Handy-Zugriff einrichten](MOBILE.de.md) · [Import-API](API.de.md)

NZBPort Downloader ist ein eigenständiger Usenet-Downloader für Macs mit Apple Silicon. Du kannst NZB-Dateien und NZBlnk-Links öffnen und Inhalte direkt über NNTP mit TLS laden. Unterbrochene Downloads lassen sich fortsetzen. Für Archive stehen 7-Zip und optional UnRAR zur Wahl. Über den Browser auf dem Handy kannst du im selben Heimnetz Downloads hinzufügen und die Warteschlange steuern. Beim ersten Start kannst du mehrere Server und Suchdienste einrichten und das Erscheinungsbild wählen.

In der Einführung kannst du mehrere Usenet-Server, mehrere Suchdienste und ihre Zugangsdaten einrichten. Danach wählst du Farbschema, Farbthema und Fensterhintergrund. Du kannst die Einführung überspringen und alles später in den Einstellungen ändern.

## Die zehn wichtigsten Funktionen

1. Direkte Usenet-Downloads über verschlüsselte NNTP-Verbindungen.
2. Mehrere Usenet-Server mit bis zu 15 Verbindungen pro aktivem Server. Fehlt ein Artikel, fragt die App bei den anderen aktiven Servern nach.
3. Überlappende Downloads und Nachbearbeitung. Der nächste Auftrag kann freie Verbindungen nutzen, während der aktuelle noch lädt, entpackt oder einsortiert wird.
4. Fortsetzen mit Direct Write. Die App schreibt Teile direkt an ihre Position, prüft sie beim Fortsetzen und lädt fehlende oder beschädigte Teile erneut.
5. Öffne die Weboberfläche im Browser auf dem iPhone oder auf Android, während die Mac-App im selben Netzwerk läuft. Füge einen NZBlnk ein, lade eine NZB-Datei hoch oder steuere die Warteschlange. Auf dem iPhone kannst du Links und Dateien zusätzlich über einen optionalen Kurzbefehl aus dem Teilen-Menü senden. Für die Weboberfläche brauchst du keinen Kurzbefehl.
6. NZB- und NZBlnk-Import je nach Eingabe über Dateiauswahl, Drag-and-drop, Zwischenablage oder einen optional überwachten Ordner.
7. Zehn Suchdienste, darunter Easynews. Die Reihenfolge ist einstellbar und jeder Dienst lässt sich einzeln testen.
8. Automatische Kategoriezuordnung für Serien, Filme und Spiele mit eigenen Regeln und Ordnern. Du kannst vorgefertigte und eigene Kategorien umbenennen oder entfernen und bei unklaren Titeln eine Kategorie wählen.
9. Warteschlange und Verlauf mit Prioritäten, Pause und Fortsetzen, aktueller Geschwindigkeit sowie Schätzungen für Restgröße und Restzeit.
10. Archive mit 7-Zip oder optional UnRAR entpacken. Mit UnRAR und aktiviertem Direct Unpack kann die App erkannte mehrteilige RAR-Archive schon während des Downloads entpacken. Erkannte Filme und Serienfolgen benennt sie um und sortiert sie ein. Direct Unpack kann deinen Mac stärker belasten, weil Download und Entpacken gleichzeitig laufen.

[Weitere Funktionen und Einstellungen](FEATURES.de.md)

## Voraussetzungen und Installation

- Ein Mac mit Apple Silicon und macOS 26 oder neuer.
- Zugang zu mindestens einem Usenet-Server mit NNTP über TLS.

Öffne die DMG und ziehe die App in „Programme“. Du kannst auch die ZIP entpacken und die App dorthin verschieben. Die Beta ist ad hoc signiert und wurde von Apple nicht notarisiert.

### Gatekeeper beim ersten Öffnen von NZBPort Downloader

Erlaube nur einen Build aus den offiziellen [NZBPort-Downloader-GitHub-Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases), dem du vertraust.

1. Verschiebe die App nach „Programme“ und versuche einmal, `NZBPort Downloader.app` normal zu öffnen, damit macOS den blockierten Start registriert.
2. Öffne **Systemeinstellungen → Datenschutz & Sicherheit** und scrolle zum Bereich **Sicherheit**.
3. Klicke bei NZBPort Downloader auf **Dennoch öffnen**.
4. Bestätige mit **Öffnen** und authentifiziere dich, falls macOS dich dazu auffordert.

**Dennoch öffnen** erscheint nur für begrenzte Zeit nach dem blockierten Startversuch. Fehlt die Schaltfläche, versuche erneut, die App zu öffnen, und kehre zu diesen Einstellungen zurück. Dadurch wird eine Ausnahme für NZBPort Downloader angelegt. Gatekeeper bleibt systemweit aktiviert.

Siehe auch [Apples Anleitung zum sicheren Öffnen von Apps](https://support.apple.com/de-de/102445).

## Aus dem Quellcode bauen

Checke den Tag der gewünschten Version aus. Verwende Xcode mit dem macOS-26-SDK oder neuer und wähle es als aktive Entwicklungsumgebung aus. Führe im Projektordner folgenden Befehl aus.

```sh
zsh Scripts/build.sh
```

Das Skript lädt die festgelegten Versionen von 7-Zip, UnRAR und PAR2, prüft ihre Prüfsummen und legt die ad hoc signierte App unter `Build/NZBPort Downloader.app` ab. Mit `swift test` führst du im selben Ordner die Pakettests aus.

[Projektstand und Planung](project/PROJECT_CONTEXT.md) · [Sicherheit (Englisch)](SECURITY.md)

## Lizenz

[GNU General Public License v3.0](../LICENSE)

## Repo activity

![Alt](https://repobeats.axiom.co/api/embed/81ef4060e545776fd02b26948f9b26c1052c0c8a.svg "Repobeats analytics image")
