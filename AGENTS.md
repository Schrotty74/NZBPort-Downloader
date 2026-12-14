# NZBPort Downloader

Diese Regeln gelten für das gesamte Repository. NZBPort Downloader ist die eigenständige macOS-App für Usenet-Direktdownloads. 

Lies vor Änderungen die [Projektregeln](docs/project/AGENTS.md), den [Projektstand](docs/project/PROJECT_CONTEXT.md) und die [nächsten Schritte](docs/project/NEXT_STEPS.md). Ist in der lokalen Entwicklungskopie zusätzlich `Documentation/Project/AGENTS.md` vorhanden, beachte auch diese Regeln und die dort hinterlegte Build-Historie.

Ein Release braucht eine ausdrückliche Freigabe. Prüfe bei jedem freigegebenen Release alle öffentlichen Markdown-Dateien unter `docs/` und diese Datei. Aktualisiere die betroffenen Texte, bevor du den Release-Stand taggst. Prüfe nach dem Hochladen, ob die veröffentlichten Dateien, Versionsangaben und Links mit dem Release übereinstimmen. Private Projektunterlagen, Zugangsdaten, Einstellungen und Sicherungen bleiben lokal.

## GitHub-Stand vor dem Push abgleichen

- Führe vor jedem freigegebenen Push und vor jeder freigegebenen Veröffentlichung `git fetch origin` aus. Vergleiche den lokalen Stand mit dem aktuellen Stand des Zielbranches auf GitHub (bei Veröffentlichungen `origin/main`). Schlägt der Abruf fehl, stoppe: Ohne aktuellen Vergleich kein Push und kein Release.
- Gibt es Änderungen auf GitHub, die lokal fehlen, übernimm sie und baue die lokalen App-Änderungen darauf auf. Sichere ungesicherte lokale Arbeit vor dem Abgleich. Bei Konflikten zeige die betroffenen Dateien und warte auf ausdrückliche Freigabe zur Auflösung. Ersetze weder die GitHub-Fassung pauschal durch die lokale Kopie noch umgekehrt. Kein Force-Push.
- Prüfe unmittelbar vor dem Push die tatsächliche Fassung von `docs/README.md` und `docs/README.de.md`, die hochgeladen würde. Beide müssen weiterhin die Repobeats-Grafik unten und den jeweiligen PDF-Handbuch-Link oben enthalten. Vergleiche die README-Änderungen mit dem abgerufenen GitHub-Stand. Fehlt etwas oder wurde eine bestehende Änderung unbeabsichtigt überschrieben, stoppe und melde es. Ist GitHub inzwischen erneut weiter, wiederhole den Abgleich.
