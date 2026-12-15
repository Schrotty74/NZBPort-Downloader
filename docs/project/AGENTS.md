# Projektregeln für NZBPort Downloader

Die [AGENTS.md im Projektstamm](../../AGENTS.md) verweist auf diese projektweiten Regeln. Den belegten Stand findest du im [Projektkontext](PROJECT_CONTEXT.md), offene Aufgaben unter [Nächste Schritte](NEXT_STEPS.md). Für die Fortsetzung steht eine [Chatvorlage](CHAT_TEMPLATE.md) bereit.

## Produkt und Entwicklung

- Verwende SwiftUI und AppKit. Erhalte Apple Silicon und macOS 26 als Mindestanforderungen, Systemdarstellung und manuelle Hell- und Dunkelwahl sowie die nativen Liquid-Glass-Bedienelemente.
- Entferne bestehende Funktionen, Menüs, Einstellungen oder Daten nur auf ausdrücklichen Auftrag. Prüfe bei Umbauten die betroffenen Bedienwege vor und nach der Änderung.
- Erhalte die eigenständige Bundle-ID, Warteschlange, Einstellungen und den persistenten Segmentcache. Ändere die macOS-Standard-App für NZBlnk ausschließlich auf ausdrückliche Auswahl.
- Suche nacheinander in der eingestellten Reihenfolge. Überspringe deaktivierte Suchdienste und Dienste, denen erforderliche Zugangsdaten fehlen. Prüfe geänderte Suchdienste mit berechtigtem Zugang durch eine echte Suche und nach Möglichkeit durch Abruf und Prüfung einer NZB. Kennzeichne simulierte und ausgebliebene Prüfungen.
- Kategorien und Zielordner werden lokal gespeichert. Bei aktivierter Automatik kann ein eindeutiger Titel den Download im zugeordneten Ordner starten. Bei unklarer Zuordnung erscheint die Kategorieauswahl.
- Verwende relative Projekt- und Ressourcenpfade. Halte die Oberfläche, Themes, Lokalisierung, Suchdienste und Downloadlogik getrennt.

## Build und Datenschutz

- `swift test` startet die automatisierten Tests. `zsh Scripts/build.sh` baut und signiert die Entwicklungs-App ad hoc unter `Build/NZBPort Downloader.app`. Das Skript bündelt 7-Zip, UnRAR, PAR2 und die NNTP-Direktsuche als separat ausgeführte Helfer. Versionen, Prüfsummen und Lizenztexte der Abhängigkeiten sind festgelegt.
- Prüfe nach einem Build die Projektdokumentation. Halte fest, welche Version du per Quellprüfung, Build, Test oder tatsächlicher Bedienung geprüft hast. Führe Nachweise nur dem Stand zu, für den sie vorliegen.
- Veröffentliche ausschließlich geprüfte Dateien. Private Serveradressen, persönliche NZBlnk-Links, Zugangsdaten, Archivpasswörter, lokale Einstellungen, Sicherungen und unbereinigte Screenshots gehören weder in öffentliches Git noch in Pakete. Die [Sicherheitshinweise](../SECURITY.md) beschreiben den Umgang der App mit Zugangsdaten.
- Änderungen an Zertifikaten, Teams, Accounts und global installierten Abhängigkeiten erfordern einen ausdrücklichen Auftrag.

## Releases

- Veröffentliche Releases im [Repository von NZBPort Downloader](https://github.com/Schrotty74/NZBPort-Downloader) erst nach ausdrücklicher Freigabe. Lokale Entwicklungsbuilds bleiben lokal. Git-Verknüpfungen und andere Git-Veröffentlichungen brauchen einen Auftrag.
- Veröffentliche mit jedem Release den vollständigen baubaren Quellstand im selben Repository. Zum Tag gehören Manifest, App-Quellen, Build-Skripte, Ressourcen und die im Paket deklarierten Testziele. Temporäre Testprogramme, Testaufnahmen, lokale Build-Ausgaben und private Einstellungen bleiben lokal.
- Erkläre in beiden READMEs die Voraussetzungen und den Build-Befehl. Prüfe vor der Freigabe, ob sich die App mit den vorgesehenen öffentlichen Dateien bauen lässt. Leite Projektpfade aus dem Checkout ab und vermeide Abhängigkeiten von privaten Rechnern, Benutzerpfaden und lokalen Datenträgern.
- Stelle bei jedem Release eine DMG mit Applications-Verknüpfung, eine ZIP und den installierbaren iPhone-Kurzbefehl als eigene Datei bereit. Prüfe nach dem Upload App-Signatur, Paketinhalt, Verknüpfung, Kurzbefehldatei und Prüfsummen. Testversionen erscheinen als Vorabrelease. Die Kurzbefehldatei enthält keine voreingestellte Mac-Adresse oder Zugangsdaten.
- Erstelle bei jeder öffentlichen Beta und Final nach dem Verpacken eine `SHA256SUMS.txt` für DMG, ZIP und Kurzbefehl. Rufe dazu `sh Scripts/write-release-checksums.sh RELEASE_ORDNER DATEI.dmg DATEI.zip DATEI.shortcut` mit den tatsächlichen Dateinamen auf. Lade nur die Sammeldatei hoch, keine einzelnen `.sha256`-Anhänge. Prüfe nach dem Upload, dass die Sammeldatei alle drei veröffentlichten Dateien mit ihren jeweiligen SHA-256-Werten aufführt.
- Schreibe den Changelog ausschließlich auf Englisch. Verwende je nach Inhalt `Added`, `Changed` und `Fixed`, gefolgt von `Requirements and limitations` und `Validation`. Der Name der Version steht im GitHub-Release-Titel.
- Prüfe bei jedem Release alle öffentlichen Markdown-Dateien. Aktualisiere nach Bedarf die englische und deutsche README samt Funktionsseiten, den Projektstand und die nächsten Schritte sowie betroffene Regeln, Hinweise und Links. Pflege die Änderungen vor dem Tag ein. Gleiche die veröffentlichte Dokumentation nach dem Upload mit Version, Dateipaketen und Prüfergebnissen ab. Eine ad hoc signierte App gilt nicht als von Apple notarisiert.

### PDF-Handbücher

- Prüfe bei jeder freigegebenen öffentlichen Beta und jedem freigegebenen Final-Release, ob sich Einstellungen, Schalter, Optionen oder ihre Bedienpfade seit dem letzten dokumentierten Stand geändert haben. Sobald etwas neu ist, sich ändert oder entfällt, aktualisiere als Teil der Release-Vorbereitung beide Handbücher: [Deutsch](../NZBPort-Downloader-Handbuch-DE.pdf) und [Englisch](../NZBPort-Downloader-User-Guide-EN.pdf). Übernimm die genauen Menübezeichnungen und erkläre, wo die Einstellung zu finden ist und was sie bewirkt. Bei unveränderten Einstellungen ist kein neuer PDF-Export nötig.
- Redigiere die deutsche Fassung mit `humanizer-de`, die englische mit `humanizer`. Erhalte App-Design und kompakte Seiten, prüfe beide PDFs nach dem Export und behalte die Dateinamen bei. Stelle vor dem Tag sicher, dass beide Fassungen zum freigegebenen Stand passen. Prüfe nach der Veröffentlichung die Links auf der deutschen und der englischen Startseite.
- Erstelle oder aktualisiere für rein lokale Test- oder Entwicklungsbuilds keine PDF-Handbücher. Die Handbuchpflege gehört zur Vorbereitung eines freigegebenen öffentlichen Releases.
