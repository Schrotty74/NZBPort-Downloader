# NZBPort Downloader

[English](README.md)

NZBPort Downloader ist ein eigenständiger Usenet-Downloader für Macs mit Apple Silicon. Die App öffnet NZB-Dateien und NZBlnk-Links, lädt Artikel direkt über NNTP mit TLS und kann Archive entpacken und die Dateien im gewünschten Zielordner ablegen.

## Die zehn wichtigsten Funktionen

1. Direkte Usenet-Downloads über verschlüsselte NNTP-Verbindungen.
2. Mehrere Usenet-Server mit bis zu 15 Verbindungen pro aktivem Server. Fehlt ein Artikel, fragt die App bei den anderen aktiven Servern nach.
3. Überlappende Downloads und Nachbearbeitung. Der nächste Auftrag kann freie Verbindungen nutzen, während der aktuelle noch lädt, entpackt oder einsortiert wird.
4. Fortsetzen nach einem Neustart. Die App speichert geladene Teile auf dem Datenträger, prüft sie beim Fortsetzen und lädt fehlende oder beschädigte Teile erneut.
5. Direct Write schreibt dekodierte Segmente direkt an ihre Position in der Arbeitsdatei.
6. NZB- und NZBlnk-Import je nach Eingabe über Dateiauswahl, Drag-and-drop, Zwischenablage oder einen optional überwachten Ordner.
7. Zehn Suchdienste, darunter Easynews. Die Reihenfolge ist einstellbar und jeder Dienst lässt sich einzeln testen.
8. Automatische Kategoriezuordnung für Serien, Filme und Spiele mit eigenen Regeln und Ordnern. Bei unklaren Titeln kannst du die Kategorie wählen.
9. Warteschlange und Verlauf mit Prioritäten, Pause und Fortsetzen, aktueller Geschwindigkeit sowie Schätzungen für Restgröße und Restzeit.
10. Automatisches Entpacken mit 7-Zip. Erkannte Filme und Serienfolgen benennt die App um und sortiert sie ein.

[Weitere Funktionen und Einstellungen](FEATURES.de.md)

## Voraussetzungen und Installation

- Ein Mac mit Apple Silicon und macOS 26 oder neuer.
- Zugang zu mindestens einem Usenet-Server mit NNTP über TLS.

Die App befindet sich in Entwicklung. Der erste öffentliche Download erscheint unter [Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases). Sobald er verfügbar ist, öffne die DMG und ziehe die App in „Applications“, oder entpacke die ZIP und verschiebe die App nach „Programme“. Der Entwicklungsbuild ist ad hoc signiert und wurde von Apple nicht notarisiert.

### Gatekeeper beim ersten Öffnen von NZBPort Downloader

Erlaube nur einen Build aus den offiziellen [NZBPort-Downloader-GitHub-Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases), dem du vertraust.

1. Verschiebe die App nach „Programme“ und versuche einmal, `NZBPort Downloader.app` normal zu öffnen, damit macOS den blockierten Start registriert.
2. Öffne **Systemeinstellungen → Datenschutz & Sicherheit** und scrolle zum Bereich **Sicherheit**.
3. Klicke bei NZBPort Downloader auf **Dennoch öffnen**.
4. Bestätige mit **Öffnen** und authentifiziere dich, falls macOS dich dazu auffordert.

**Dennoch öffnen** erscheint nur für begrenzte Zeit nach dem blockierten Startversuch. Fehlt die Schaltfläche, versuche erneut, die App zu öffnen, und kehre zu diesen Einstellungen zurück. Dadurch wird eine Ausnahme für NZBPort Downloader angelegt. Gatekeeper bleibt systemweit aktiviert.

Siehe auch [Apples Anleitung zum sicheren Öffnen von Apps](https://support.apple.com/de-de/102445).

## Aus dem Quellcode bauen

Sobald der Quellcode veröffentlicht ist, checke den Tag der gewünschten Version aus. Verwende Xcode mit dem macOS-26-SDK oder neuer und wähle es als aktive Entwicklungsumgebung aus. Führe im Projektordner folgenden Befehl aus.

```sh
zsh Scripts/build.sh
```

Das Skript lädt den 7-Zip-Helper in der festgelegten Version, prüft seine Prüfsumme und legt die ad hoc signierte App unter `Build/NZBPort Downloader.app` ab. Mit `swift test` führst du im selben Ordner die Pakettests aus.

[Projektstand und Planung](project/PROJECT_CONTEXT.md) · [Sicherheit (Englisch)](SECURITY.md)

## Lizenz

[GNU General Public License v3.0](../LICENSE)
