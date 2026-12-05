# Projektkontext für NZBPort Downloader

[Projektregeln](AGENTS.md) · [Nächste Schritte](NEXT_STEPS.md)

## Entwicklungsstand

NZBPort Downloader ist eine eigenständige macOS-App für direkte Usenet-Downloads per NNTP mit TLS. Sie hat eine eigene Bundle-ID, eigene Einstellungen, eine eigene Warteschlange und einen persistenten Segmentcache.

Die erste öffentliche Beta ist **0.1.0 Beta 1, Build 31**. Im simulierten NNTP-Test konnte der nächste Auftrag freie Verbindungen nutzen, bevor der erste abgeschlossen war. Beide Aufträge blieben zusammen innerhalb der Obergrenze pro Server. Entpacken und Einsortieren folgen der Auftragsreihenfolge.

Für Build 26 bestanden 82 automatisierte Tests. Der lokale Build und seine Ad-hoc-Signatur wurden geprüft. Die Bedienung in der laufenden App und der Übergang mit echten Usenet-Servern stehen noch aus.

Für Build 27 bestanden 83 automatisierte Tests. Ein Test über den lokalen HTTP-Listener prüfte den Zugangscode, die Übernahme von Links und Dateien und die Steuerung derselben Warteschlange. Die Weboberfläche wurde in Chrome mit simulierten Antworten bedient. App-Signatur und verpackte Ressourcen wurden geprüft. Der Praxistest mit einem iPhone im Heimnetz steht aus.

Für Build 28 bestanden 84 automatisierte Tests. Ein Test mit einem unsichtbaren AppKit-Fenster prüfte den Platz für Kopf- und Fußzeile bei verschiedenen Fensterhöhen. Signatur geprüft. Der sichtbare Neustart steht noch aus.

Für Build 29 wurden die Zuordnung der beiden aktiven Netzwerkanschlüsse, der HTTP-Zugriff und die App-Signatur geprüft. Die Anzeige im geöffneten Einstellungsfenster steht noch aus.

Der Nutzer hat den Browserzugriff im Heimnetz und die Anmeldung am iPhone bestätigt. Build 30 enthält den korrigierten Kurzbefehl mit zwei Importfragen für die einmalige Einrichtung. Der Nutzer bestätigte anschließend, dass ein über das Teilen-Menü gesendeter NZBlnk in der Warteschlange auf dem Mac ankam. Die Übergabe einer NZB-Datei auf dem iPhone steht noch aus.

Für Build 31 bestanden 84 automatisierte Tests. Das Infofenster und die Update-Suche verwenden das eigene Downloader-Repository. Die Beta erhält die geprüfte Kurzbefehldatei aus Build 30.

## Entwicklung bis Build 31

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
| 27 | Optionale Weboberfläche im Heimnetz, NZBlnk- und Datei-Import per HTTP, Steuerung der Warteschlange und signierter iPhone-Kurzbefehl. |
| 28 | Kopf- und Fußzeile bleiben innerhalb der verfügbaren Fensterfläche, auch bei kleinem Fenster. |
| 29 | WLAN- und Ethernet-Adressen sind im Handy-Zugriff beschriftet. |
| 30 | Korrigierter iPhone-Kurzbefehl mit einmaliger Eingabe von Mac-Adresse und Zugangscode beim Hinzufügen. |
| 31 | Erste öffentliche Beta mit Umstellung der Update-Suche auf das eigene GitHub-Repository und Anleitung für den Handy-Zugriff. |
