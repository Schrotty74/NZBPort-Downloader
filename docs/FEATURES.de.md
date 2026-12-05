# Funktionen von NZBPort Downloader

[Übersicht](README.de.md) · [English](FEATURES.md)

## Import und Suche

- Öffne lokale NZB-Dateien oder übergib einen NZBlnk-Link an die App. In den Einstellungen kannst du NZBPort Downloader als Standard-App für NZBlnk-Links festlegen.
- Ein überwachter Ordner importiert vollständige NZB-Dateien automatisch. Auf Wunsch verschiebt die App die ursprüngliche NZB-Datei nach dem Import in den Papierkorb.
- Zur Auswahl stehen NZBIndex, NZBKing, BinSearch, Treasure Maps, NewzBay, NinjaCentral, DrunkenSlug, NZBFinder, Videothek.io und Easynews. Du kannst jeden Dienst einzeln ein- oder ausschalten und die Suchreihenfolge festlegen. Fehlen einem Dienst die erforderlichen Zugangsdaten, überspringt ihn die App.
- Für den Suchdiensttest kannst du einen passenden NZBlnk eingeben. Easynews bietet eine eingebaute Testsuche. Bei einer regulären Suche kannst du die gefundene NZB-Datei auch lokal speichern.

## Kategorien und Zielordner

- Verwende die mitgelieferten Kategorien oder lege eigene an. Du kannst Zielordner wählen, Favoriten markieren und umsortieren oder selten genutzte Kategorien ausblenden.
- Weise erkannten Medientypen Kategorien zu und ergänze Regeln für bestimmte Titel. Bei aktivierter Automatik verwendet die App bei eindeutiger Zuordnung den passenden Zielordner. Sonst öffnet sie die Kategorieauswahl.
- Solange ein Auftrag inaktiv ist, kannst du seine Kategorie ändern oder den Zielordner direkt auswählen.

## Warteschlange und fertige Dateien

- Direct Write schreibt jedes Segment an seine Position in der Arbeitsdatei. Beim Fortsetzen prüft die App vorhandene Segmente im Cache und lädt fehlende oder beschädigte Teile erneut.
- Unter **Einstellungen → Archiv entpacken** kannst du 7-Zip oder UnRAR wählen. 7-Zip bleibt die Voreinstellung und verarbeitet unter anderem ZIP und 7z. Mit UnRAR kann die App ein erkanntes mehrteiliges RAR-Archiv schon entpacken, während geprüfte Teile eintreffen. Die NZB-Dateiliste zeigt die enthaltenen Dateien, die angegebenen Größen und Segmentzahlen sowie, ob ein mehrteiliger RAR-Satz erkannt wurde. Sie zeigt auch an, wenn Direct Unpack läuft.

- Neue Aufträge lassen sich pausiert hinzufügen, damit du die Warteschlange vor dem Start prüfen kannst. Pausiere einzelne Aufträge oder die ganze Warteschlange und setze sie später fort. Unfertige Aufträge lassen sich nach Bestätigung entfernen.
- Gleichzeitig laufende Downloads teilen sich das Verbindungslimit pro Server. Entpacken und Einsortieren laufen in Auftragsreihenfolge.
- Abgeschlossene Aufträge verschwinden aus der aktiven Liste und bleiben im Verlauf. Den Status der Warteschlange siehst du in der Menüleiste. Für fertige und fehlgeschlagene Aufträge kannst du macOS-Mitteilungen einschalten.
- Der Verlauf lässt sich in einem eigenen Fenster öffnen und in der Größe anpassen. Über das Menü kannst du Einträge nach einer Bestätigung löschen. Heruntergeladene Dateien bleiben dabei erhalten. Größe und Position des Hauptfensters werden nach einer manuellen Größenänderung beim nächsten Start wiederhergestellt.
- Die App bevorzugt einen passenden bestehenden Serienordner ohne Jahreszusatz. Bei einem neuen Ordner kann sie das Jahr aus dem Release-Namen übernehmen. Auf Wunsch bleiben NFO-Dateien bei den fertigen Dateien.
- Bleibt nach dem Download oder Entpacken eine weitere NZB-Datei als einzige Nutzdatei übrig, kann die App daraus einen Folgeauftrag mit derselben Kategorie, demselben Ziel und derselben Priorität anlegen.

## Handy-Zugriff

[Anleitung für den Handy-Zugriff](MOBILE.de.md)

- Aktiviere **Einstellungen → Handy-Zugriff** in der Mac-App. Das Fenster zeigt die lokale Adresse und den Zugangscode. Öffne die Adresse in Safari auf dem iPhone und gib den Code ein. Beide Geräte müssen im selben Heimnetz sein.
- In der Weboberfläche kannst du einen NZBlnk einfügen, eine NZB-Datei hochladen, die Kategorie wählen und den Fortschritt sehen. Einzelne Downloads oder die ganze Warteschlange lassen sich pausieren und fortsetzen. Der Mac muss wach sein und der Downloader in der Menüleiste laufen.
- Mit dem iPhone-Kurzbefehl kannst du eine NZB-Datei oder einen NZBlnk über **Teilen** senden. Bietet Safari nur die ganze Webseite zum Teilen an, kopiere den Link und starte den Kurzbefehl aus der App „Kurzbefehle“. Gib die Mac-Adresse und den Zugangscode einmal beim Hinzufügen ein. Die Datei wird auch bei jeder veröffentlichten [GitHub-Version](https://github.com/Schrotty74/NZBPort-Downloader/releases) einzeln zum Download angeboten.

## Erster Start, macOS-Einstellungen und Sicherungen

- Bei der ersten Einrichtung kannst du mehrere Usenet-Server und Suchdienste auswählen und deren Zugangsdaten eingeben. Danach stellst du Farbschema, Farbthema und Fensterhintergrund ein. Du kannst die Einführung überspringen und die Auswahl später ändern.
- Das App-Icon passt sich der Systemdarstellung an. Im Hauptfenster und in der Menüleiste erscheint dasselbe Download-Motiv.
- Mit Autostart erscheint die App bei der Anmeldung in der Menüleiste. Das Hauptfenster bleibt geschlossen.
- Die Oberfläche ist auf Deutsch und Englisch verfügbar und kann der Systemsprache folgen. Du kannst ein Farbschema und eine helle oder dunkle Darstellung wählen oder die Systemdarstellung übernehmen.
- Du kannst Einstellungen als JSON sichern, vor dem Wiederherstellen eine Vorschau ansehen oder die Einstellungen zurücksetzen. Die Sicherung enthält auch die Konfiguration des Handy-Zugriffs. Server- und Suchdienst-Zugangsdaten werden lokal gespeichert. Bewahre Sicherungen privat auf, denn sie können diese Zugangsdaten im Klartext enthalten.
