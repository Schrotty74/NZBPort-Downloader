# Projektkontext für NZBPort Downloader

[Projektregeln](AGENTS.md) · [Nächste Schritte](NEXT_STEPS.md)

## Entwicklungsstand

NZBPort Downloader ist eine eigenständige macOS-App für direkte Usenet-Downloads per NNTP mit TLS. Sie hat eine eigene Bundle-ID, eigene Einstellungen, eine eigene Warteschlange und einen persistenten Segmentcache. Die Entwicklung erfolgt getrennt vom ursprünglichen NZBPort mit SABnzbd-Anbindung.

Der dokumentierte lokale Stand ist **0.1.0, Build 26**. Im simulierten NNTP-Test konnte der nächste Auftrag freie Verbindungen nutzen, bevor der erste abgeschlossen war. Beide Aufträge blieben zusammen innerhalb der Obergrenze pro Server. Entpacken und Einsortieren folgen der Auftragsreihenfolge.

Für Build 26 bestanden 82 automatisierte Tests. Der lokale Build und seine Ad-hoc-Signatur wurden geprüft. Die Bedienung in der laufenden App und der Übergang mit echten Usenet-Servern stehen noch aus.

## Entwicklung bis Build 26

| Builds | Änderungen |
| --- | --- |
| 1–3 | Eigenständige Downloader-App mit NNTP/TLS, persistenten Segmenten und parallelen Serververbindungen. Einstellungen für einen einzelnen Server werden in ein Serverprofil übernommen. |
| 4–6 | NZBlnk-Verarbeitung mit Kategorieauswahl, zehn Suchdiensten und Unterstützung der HTTP- und HTTPS-Namensräume in NZB-Dateien. |
| 7–10 | Entpacken mit 7-Zip, Ablage in Kategorieordnern, Status und Kategorie in der Warteschlange sowie optional pausiertes Hinzufügen. Abgeschlossene Aufträge verlassen die aktive Liste. |
| 11–14 | Segmentspeicherung im Download-Arbeitsordner für neue Aufträge, Übertragungsgeschwindigkeit und Direct Write. Hinzu kamen optionales Behalten von NFO-Dateien, Nachbearbeitung über Datenträgergrenzen und bestätigtes Entfernen unfertiger Aufträge. |
| 15–18 | Autostart, erweiterte Funktionen für Kategorien und Warteschlange, Menüleiste, Verlauf und Einstellungen als JSON-Sicherung. Verbesserte Medienerkennung und Verarbeitung einer NZB als Folgeauftrag. |
| 19–21 | Anpassungen an Fenstergröße und Fortschrittsanzeige, effizientere CRC32-Prüfung, Zielwechsel bei inaktiven Aufträgen und schnellerer Beginn beim Fortsetzen. |
| 22–25 | Unterstützung weiterer yEnc-Varianten und wechselnder Artikelnamen, bevorzugte Nutzung vorhandener Serienordner ohne Jahreszusatz und frühere Anzeige vorhandener Segmente beim Fortsetzen. |
| 26 | Überlappende Transfers mit gemeinsamem Verbindungslimit pro Server und Nachbearbeitung in Auftragsreihenfolge. |
