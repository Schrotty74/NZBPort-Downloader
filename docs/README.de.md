<img src="app-icon.png" alt="NZBPort Downloader" width="112">

# NZBPort Downloader für macOS

[English](README.md) · [1.0.0 herunterladen](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v1.0.0) · [1.1.0 Beta 2 herunterladen](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v1.1.0-beta.2) · [Handy-Zugriff einrichten](MOBILE.de.md) · [Import-API](API.de.md) · [Handbuch (PDF)](NZBPort-Downloader-Handbuch-DE.pdf)

NZBPort Downloader ist ein eigenständiger Usenet-Downloader für Macs mit Apple Silicon. Du kannst NZB-Dateien, NZBlnk-Links und direkte HTTPS-Links zu NZB-Dateien öffnen und Inhalte direkt über NNTP mit TLS laden. Unterbrochene Downloads lassen sich fortsetzen. Für Archive stehen 7-Zip und optional UnRAR zur Wahl. Über ein Handy im selben Heimnetz kannst du Downloads hinzufügen und die Warteschlange steuern. Beim ersten Start kannst du mehrere Server und Suchdienste einrichten und das Erscheinungsbild wählen.

In der Einführung kannst du mehrere Usenet-Server, mehrere Suchdienste und ihre Zugangsdaten einrichten. Danach wählst du Farbschema, Farbthema und Fensterhintergrund. Du kannst die Einführung überspringen und alles später in den Einstellungen ändern.

## Screenshots

<a href="screenshots/direct-downloads.png"><img src="screenshots/direct-downloads-preview.webp" alt="Direktdownloads" width="46%"></a>
<a href="screenshots/search-providers.png"><img src="screenshots/search-providers-preview.webp" alt="Suchdienste" width="46%"></a>
<a href="screenshots/download-history.png"><img src="screenshots/download-history-preview.webp" alt="Downloadverlauf" width="46%"></a>
<a href="screenshots/categories.png"><img src="screenshots/categories-preview.webp" alt="Kategorien" width="46%"></a>

## Die zehn wichtigsten Funktionen

1. Direkte Usenet-Downloads über verschlüsselte NNTP-Verbindungen.
2. Mehrere Usenet-Server mit bis zu 15 Verbindungen pro aktivem Server. Fehlt ein Artikel, fragt die App bei den anderen aktiven Servern nach. Ein Server mit Volumen-Paket kann als Reserve dienen, die nur bei fehlenden Artikeln einspringt.
3. Überlappende Downloads und Nachbearbeitung. Der nächste Auftrag kann freie Verbindungen nutzen, während der aktuelle noch lädt, entpackt oder einsortiert wird.
4. Fortsetzen mit Direct Write. Die App schreibt Teile direkt an ihre Position, prüft sie beim Fortsetzen und lädt fehlende oder beschädigte Teile erneut.
5. Downloads vom Handy hinzufügen. Füge in der Weboberfläche einen NZBlnk ein, lade eine NZB-Datei hoch oder steuere die Warteschlange. Der optionale iPhone-Kurzbefehl übernimmt Links und Dateien aus dem Teilen-Menü.
6. NZB-Dateien, NZBlnk-Links und direkte HTTPS-NZB-Links im Hauptfenster hinzufügen. Je nach Eingabe kannst du auch Drag-and-drop, die Zwischenablage oder einen überwachten Ordner nutzen.
7. Suchdienste und eine optionale Direktsuche auf dem Usenet-Server. Du kannst die Suchreihenfolge festlegen und einen NZBlnk oder kopierte Usenet-Angaben einfügen.
8. Automatische Kategoriezuordnung für Serien, Filme und Spiele mit eigenen Regeln und Ordnern. Du kannst vorgefertigte und eigene Kategorien umbenennen oder entfernen und bei unklaren Titeln eine Kategorie wählen.
9. Warteschlange und Verlauf mit Prioritäten, Pause und Fortsetzen, aktueller Geschwindigkeit sowie Schätzungen für Restgröße und Restzeit. Das Tempo lässt sich begrenzen, auch nach Zeitplan. Aus dem Verlauf kannst du Aufträge erneut laden.
10. Archive mit 7-Zip oder optional UnRAR entpacken. Mit UnRAR und aktiviertem Direct Unpack kann die App erkannte mehrteilige RAR-Archive schon während des Downloads entpacken. Erkannte Filme und Serienfolgen benennt sie um und sortiert sie ein. Direct Unpack kann deinen Mac stärker belasten, weil Download und Entpacken gleichzeitig laufen.

[Weitere Funktionen und Einstellungen](FEATURES.de.md)

## Voraussetzungen und Installation

- Ein Mac mit Apple Silicon und macOS 26 oder neuer.
- Zugang zu mindestens einem Usenet-Server mit NNTP über TLS.

Öffne die DMG und ziehe die App in „Programme“. Du kannst auch die ZIP entpacken und die App dorthin verschieben. Die App ist ad hoc signiert und wurde von Apple nicht notarisiert.

### Gatekeeper beim ersten Öffnen von NZBPort Downloader

Erlaube nur einen Build aus den offiziellen [NZBPort-Downloader-GitHub-Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases), dem du vertraust.

1. Verschiebe die App nach „Programme“ und versuche einmal, `NZBPort Downloader.app` normal zu öffnen, damit macOS den blockierten Start registriert.
2. Öffne **Systemeinstellungen → Datenschutz & Sicherheit** und scrolle zum Bereich **Sicherheit**.
3. Klicke bei NZBPort Downloader auf **Dennoch öffnen**.
4. Bestätige mit **Öffnen** und authentifiziere dich, falls macOS dich dazu auffordert.

**Dennoch öffnen** erscheint nur für begrenzte Zeit nach dem blockierten Startversuch. Fehlt die Schaltfläche, versuche erneut, die App zu öffnen, und kehre zu diesen Einstellungen zurück. Dadurch wird eine Ausnahme für NZBPort Downloader angelegt. Gatekeeper bleibt systemweit aktiviert.

Siehe auch [Apples Anleitung zum sicheren Öffnen von Apps](https://support.apple.com/de-de/102445).

## Aus dem Quellcode bauen

Checke den Tag der gewünschten Version aus. Verwende Xcode mit dem macOS-27-SDK oder neuer und wähle es als aktive Entwicklungsumgebung aus. Führe im Projektordner folgenden Befehl aus.

```sh
zsh Scripts/build.sh
```

Das Skript lädt die festgelegten Versionen von 7-Zip, UnRAR und PAR2 und prüft ihre Prüfsummen. Für den Bau des NNTP-Suchhelfers lädt es eine Go-Toolchain nach `Build/Go` und prüft auch deren Prüfsumme. Die ad hoc signierte App enthält den Helfer und liegt unter `Build/NZBPort Downloader.app`. Mit `swift test` führst du im Projektordner die Swift-Pakettests aus.

[Sicherheit (Englisch)](SECURITY.md)

## Lizenz

[GNU General Public License v3.0](../LICENSE)

## Repo-Aktivität

![Repository-Aktivität auf GitHub](https://repobeats.axiom.co/api/embed/81ef4060e545776fd02b26948f9b26c1052c0c8a.svg)
