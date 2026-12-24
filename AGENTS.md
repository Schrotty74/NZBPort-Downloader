# NZBPort Downloader

Diese Regeln gelten für das gesamte Repository. Der [Projektstand](docs/project/PROJECT_CONTEXT.md) dokumentiert Funktionen und Prüfergebnisse. Offene Aufgaben stehen unter [Nächste Schritte](docs/project/NEXT_STEPS.md). Ist `Documentation/Project/` vorhanden, nutze auch die lokale Build-Historie und die lokalen Prüfpunkte. Die globalen Agentenregeln werden hier nicht kopiert.

## Produkt und Entwicklung

- Verwende SwiftUI und AppKit. Erhalte Apple Silicon und macOS 26 als Mindestanforderungen, Systemdarstellung und manuelle Hell- und Dunkelwahl sowie die nativen Liquid-Glass-Bedienelemente. Prüfe neue APIs auf Verfügbarkeit und vermeide unbeabsichtigte Änderungen an der Titelleiste. Die Swift-App nutzt Apple-Systemframeworks und bindet keine externen Browser-Skripte ein.
- Entferne bestehende Funktionen, Menüs, Einstellungen oder Daten nur auf ausdrücklichen Auftrag. Prüfe bei Umbauten die betroffenen Bedienwege vor und nach der Änderung.
- Erhalte die eigenständige Bundle-ID, Warteschlange, Einstellungen und den persistenten Segmentcache. Ändere die macOS-Standard-App für NZBlnk ausschließlich auf ausdrückliche Auswahl. Andere Apps und deren Daten bleiben getrennt.
- Suche nacheinander in der eingestellten Dienstreihenfolge. Überspringe deaktivierte Dienste und Dienste ohne die erforderlichen Zugangsdaten. Die optionale parallele Direktsuche betrifft die Usenet-Server innerhalb dieses einen Suchdienstes. Bei neuen oder geänderten Diensten mit berechtigtem Zugang eine echte Suche ausführen und einen passenden NZB-Treffer nach Möglichkeit abrufen und prüfen. Kennzeichne simulierte und ausgebliebene Prüfungen.
- Kategorien und Zielordner werden lokal gespeichert. Bei aktivierter Automatik kann ein eindeutiger Titel den Download im zugeordneten Ordner starten. Bei unklarer Zuordnung erscheint die Kategorieauswahl.
- Verwende relative Projekt- und Ressourcenpfade. Halte Oberfläche, Themes, Lokalisierung, Suchdienste und Downloadlogik getrennt.

## Build und Datenschutz

- `Package.swift`, `Scripts/build.sh` und `Resources/Info.plist` steuern den Build. Die Swift-Targets heißen `NZBPortDownloader` und `DownloaderCore`. `swift test` startet die automatisierten Tests. `zsh Scripts/build.sh` baut und signiert die Entwicklungs-App ad hoc unter `Build/NZBPort Downloader.app`. Das Skript bündelt 7-Zip, UnRAR, PAR2 und die NNTP-Direktsuche als separat ausgeführte Helfer mit festgelegten Versionen, Prüfsummen und Lizenzen.
- Prüfe nach einem Build die Signatur und verlinke die gebaute App. Führe relevante Änderungen und Prüfergebnisse in der Projektdokumentation nach. Ordne Quellprüfung, automatisierte Tests und bestätigte Bedienung jeweils dem geprüften Stand zu.
- Private Serveradressen, persönliche NZBlnk-Links, Zugangsdaten, Archivpasswörter, lokale Einstellungen, Sicherungen und unbereinigte Screenshots gehören weder in öffentliches Git noch in Pakete. Die [Sicherheitshinweise](docs/SECURITY.md) beschreiben den Umgang der App mit Zugangsdaten. Zugangsdaten erst beim ausdrücklichen Speichern übernehmen und nur an den zuständigen Dienst senden.
- Änderungen an Zertifikaten, Teams, Accounts und global installierten Abhängigkeiten erfordern einen ausdrücklichen Auftrag.

## GitHub-Stand vor dem Push abgleichen

- Ohne ausdrücklichen Auftrag keine Commits, Pushes, Tags, Releases, Branchwechsel oder Zusammenführungen. Ein lokaler Build veröffentlicht nichts.
- Führe vor jedem freigegebenen Push und jeder freigegebenen Veröffentlichung `git fetch origin` aus. Vergleiche den lokalen Stand mit dem aktuell abgerufenen Zielbranch auf GitHub, bei Releases mit `origin/main`. Schlägt der Abruf fehl, stoppe.
- Sichere ungesicherte lokale Arbeit vor dem Abgleich und übernimm neuere GitHub-Änderungen. Zeige Konflikte und warte auf Freigabe zur Auflösung. Ersetze keine der Fassungen pauschal. Verwende keinen Force-Push.
- Vergleiche unmittelbar vor dem Push `docs/README.md` und `docs/README.de.md` mit dem abgerufenen GitHub-Stand. Beide müssen den jeweiligen PDF-Handbuch-Link oben und die Repobeats-Grafik unten behalten. Bei fehlenden Links oder unbeabsichtigt überschriebenen Änderungen stoppen. Wiederhole den Abgleich, wenn GitHub inzwischen weiter ist.

## Release vorbereiten und prüfen

- Aufträge für einen Release Candidate, eine Beta, eine Testversion oder eine Finalversion umfassen Vorbereitung, Prüfungen, Dokumentation, Commit, Push, Tag und Veröffentlichung im [GitHub-Repository](https://github.com/Schrotty74/NZBPort-Downloader). Veröffentliche Release Candidates, Betas und andere Testversionen als Vorabrelease.
- Veröffentliche am Tag den vollständigen baubaren Quellstand inklusive Manifest, App-Quellen, Build-Skripten, Ressourcen und deklarierten Testzielen. Prüfe, dass der Build mit den öffentlichen Dateien und dokumentierten Voraussetzungen möglich ist. Temporäre Testdateien, Build-Ausgaben und Inhalte unter `Documentation/` bleiben lokal.
- Prüfe bei jedem öffentlichen Release die Markdown-Dateien unter `docs/`. Aktualisiere beide READMEs und Funktionslisten bei Bedarf. Halte sie gegenseitig verlinkt, dokumentiere Voraussetzungen und Build-Befehl und erhalte den Gatekeeper-Hinweis. Eine ad hoc signierte App gilt nicht als von Apple notarisiert.
- Stelle DMG mit Applications-Verknüpfung, ZIP und den installierbaren iPhone-Kurzbefehl als eigene Dateien bereit. Der Kurzbefehl darf keine voreingestellte Mac-Adresse oder Zugangsdaten enthalten. Erzeuge eine gemeinsame `SHA256SUMS.txt` mit `sh Scripts/write-release-checksums.sh RELEASE_ORDNER DATEI.dmg DATEI.zip DATEI.shortcut`. Prüfe Signaturen, Paketinhalt, Verknüpfung und Kurzbefehl und gleiche nach dem Upload die Prüfsummen aller drei Downloads ab.
- Prüfe nach Veröffentlichung, ob Tag, Versionsangaben, Dokumentation, Links und Anhänge übereinstimmen. Nutze für die lokale DMG-Ablage die Angaben in `Documentation/Project/RELEASE_LOKAL.md`, falls vorhanden. Lege den lokalen Versionsordner unter `Build/Release` erst nach erfolgreicher Prüfung der GitHub-Downloads in den Papierkorb. Die Entwicklungs-App bleibt verfügbar.
- Schreibe Release Notes auf Englisch. Verwende je nach Inhalt `Added`, `Changed` und `Fixed`, gefolgt von `Requirements and limitations` und `Validation`. Der Versionsname steht im GitHub-Titel. Nenne nur belegte Änderungen und Prüfergebnisse der jeweiligen Version.

### PDF-Handbücher

- Prüfe **vor jedem öffentlichen Release Candidate, jeder Beta und jeder Finalversion**, ob die Handbücher zum Release passen. Haben sich Funktionen, Einstellungen, Schalter, Optionen oder Bedienwege seit dem letzten dokumentierten Stand geändert, aktualisiere **beide** Handbücher vor dem Tag. Verwende die tatsächlichen Menübezeichnungen und erkläre, wo die Einstellung zu finden ist und was sie bewirkt. Bei unverändertem Inhalt ist kein neuer PDF-Export nötig.
- [Deutsches Handbuch](docs/NZBPort-Downloader-Handbuch-DE.pdf) mit `humanizer-de`, [englisches Handbuch](docs/NZBPort-Downloader-User-Guide-EN.pdf) mit `humanizer` bearbeiten. Design und Dateinamen erhalten, Export prüfen und die Links in beiden READMEs nach der Veröffentlichung kontrollieren.
- Rein lokale Entwicklungs- und Testbuilds brauchen keinen PDF-Export.
