# Funktionen von NZBPort Downloader

[Übersicht](README.de.md) · [English](FEATURES.md)

## Import und Suche

- Öffne lokale NZB-Dateien oder gib im Hauptfenster einen NZBlnk oder direkten HTTPS-Link ein. Ein direkter Link muss eine gültige NZB-Datei liefern. In den Einstellungen kannst du NZBPort Downloader als Standard-App für NZBlnk-Links festlegen.
- Ein überwachter Ordner importiert vollständige NZB-Dateien beim Start der Überwachung und sobald neue Dateien hinzukommen. Bereits importierte Dateien im Ordner werden nach einem Neustart erkannt. Auf Wunsch verschiebt die App die ursprüngliche NZB-Datei nach dem Import in den Papierkorb.
- Zur Auswahl stehen NZBIndex, NZBKing, BinSearch, Treasure Maps, NewzBay, NinjaCentral, DrunkenSlug, NZBFinder, Videothek.io und Easynews. Du kannst jeden Dienst einzeln ein- oder ausschalten und die Suchreihenfolge festlegen. Fehlen einem Dienst die erforderlichen Zugangsdaten, überspringt ihn die App. Die Einstellungen kennzeichnen Indexer und den Usenet-Suchdienst Easynews.
- Du kannst Usenet-Angaben mit Header und mindestens einer Gruppe einfügen. Archivpasswort, Release-Name und Upload-Datum sind optional. Die Direktsuche lässt sich in die Suchreihenfolge einordnen und baut die NZB aus Artikelübersichten deiner Usenet-Server. Ohne Datum durchsucht sie bis zu 500.000 der neuesten Artikelnummern je Gruppe. Mit Datum startet zuerst ein schneller Durchgang bis 2 Millionen Artikelnummern; erst danach folgt eine unbegrenzte Tiefensuche, die mit dem exakten 24-Stunden-UTC-Tag und der kleinsten Gruppe beginnt und sofort beim ersten vollständigen Treffer stoppt. Über **Alle Server gleichzeitig** lassen sich alle aktiven Usenet-Server parallel durchsuchen, wobei der erste vollständige Treffer übernimmt. Während der Suche siehst du Gruppe, gelesene und gesamte Artikel, Prozentwert und Fortschrittsbalken; abbrechen kannst du jederzeit. Die Artikelübersichten fragt sie in Blöcken von bis zu 20.000 Artikeln mit bis zu 20 Verbindungen je Helfer, 5 Sekunden Timeout und 500-Artikel-Schritten bei der Grenzsuche ab.
- Unterstützte Suchdienste kannst du mit einem passenden NZBlnk testen. Easynews bietet eine eingebaute Testsuche. Bei einer regulären Suche kannst du die gefundene NZB-Datei auch lokal speichern.

## Kategorien und Zielordner

- Verwende die mitgelieferten Kategorien oder lege eigene an. Vorgefertigte und eigene Kategorien lassen sich umbenennen oder entfernen. Du kannst Zielordner wählen, Favoriten markieren und umsortieren oder selten genutzte Kategorien ausblenden. Ein Ordnerpfad erscheint erst, wenn du für die Kategorie selbst einen Ordner auswählst; der Standard-Downloadordner wird ohne Pfadangabe angezeigt.
- Weise erkannten Medientypen Kategorien zu und ergänze Regeln für bestimmte Titel. Bei aktivierter Automatik verwendet die App bei eindeutiger Zuordnung den passenden Zielordner. Sonst öffnet sie die Kategorieauswahl.
- Solange ein Auftrag inaktiv ist, kannst du seine Kategorie ändern oder den Zielordner direkt auswählen.

## Warteschlange und fertige Dateien

- Direct Write schreibt jedes Segment an seine Position in der Arbeitsdatei. Beim Fortsetzen prüft die App vorhandene Segmente im Cache und lädt fehlende oder beschädigte Teile erneut.
- Unter **Einstellungen → Archiv entpacken** kannst du 7-Zip oder UnRAR wählen. 7-Zip bleibt die Voreinstellung und verarbeitet unter anderem ZIP und 7z. Wenn du UnRAR wählst, kannst du Direct Unpack zuschalten. Die App beginnt dann bei erkannten mehrteiligen RAR-Archiven mit dem Entpacken, sobald geprüfte Teile eintreffen. Mit „PAR2 schon während des Downloads prüfen“ prüft die App empfangene Blöcke frühzeitig. UnRAR erhält vollständige, bestätigte RAR-Teile. Falls die frühe Prüfung scheitert, wartet das Entpacken auf die vollständige Prüfung oder Reparatur. Die Option ist standardmäßig aus. Die Anzahl paralleler Direct-Unpack-Vorgänge stellst du neben dem Schalter ein. Die Voreinstellung ist 3. Die Informationen zu Direct Unpack in den Einstellungen erklären diesen Zusammenhang. Gleichzeitiger Download und Entpacken können das System stärker belasten. Die NZB-Dateiliste zeigt die enthaltenen Dateien, Größen und Segmentzahlen, ob ein mehrteiliger RAR-Satz erkannt wurde, ob Direct Unpack läuft und wie viele Verbindungen gerade an welcher Datei arbeiten.
- Für jeden Auftrag kannst du die Verarbeitung wählen: Standard mit Prüfung und Entpacken, nur herunterladen oder herunterladen und mit PAR2 reparieren. Im Standardmodus prüft die App den Auftrag mit der ersten verfügbaren PAR2-Datei und lädt weitere Wiederherstellungsdaten bei Bedarf. Die optionale Verfügbarkeitsprüfung vor dem Download ist standardmäßig aus. Erlaubnis- oder Sperrliste für Dateiendungen und Muster für unerwünschte Dateien steuern, welche entpackten Dateien bleiben. Im Modus „Nur herunterladen“ greifen diese Filter nicht. Eigene Sortiervorlagen für Filme und Serien können dokumentierte Platzhalter nutzen und auf ausgewählte Kategorien beschränkt werden.
- Automatische Deobfuskierung stellt verschleierte Dateinamen im Standard- und Reparaturmodus wieder her. Die App erkennt PAR2-Dateien anhand ihres Headers, übernimmt passende Dateinamen aus den PAR2-Metadaten und greift bei Dateien ohne bekannte Endung auf Dateisignaturen (u. a. MKV, MP4, AVI, RAR, 7z, ZIP und NZB) zurück. Im Modus „Nur herunterladen“ bleiben die Dateinamen unverändert.

- Neue Aufträge lassen sich pausiert hinzufügen, damit du die Warteschlange vor dem Start prüfen kannst. Pausiere einzelne Aufträge oder die ganze Warteschlange und setze sie später fort. Unfertige Aufträge lassen sich nach Bestätigung entfernen.
- Gib Aufträgen eine Priorität von **Niedrig**, **Normal**, **Hoch** oder **Sofort** und benenne sie bei Bedarf um.
- Vor doppelten Downloads und Varianten eines Releases warnt die App. Du entscheidest, ob sie den Auftrag trotzdem hinzufügt. Mit **Korrigierte Releases zulassen** kommt die erste als PROPER, REAL oder REPACK erkannte Korrektur ohne Variantenwarnung durch.
- Gleichzeitig laufende Downloads teilen sich das Verbindungslimit pro Server. Direct Unpack kann für mehrere Aufträge bis zur eingestellten Anzahl laufen. Die übrige Nachbearbeitung folgt der Auftragsreihenfolge.
- Abgeschlossene Aufträge verschwinden aus der aktiven Liste und bleiben im Verlauf. Den Status der Warteschlange siehst du in der Menüleiste. Für fertige und fehlgeschlagene Aufträge kannst du macOS-Mitteilungen einschalten.
- Der Verlauf lässt sich in einem eigenen Fenster öffnen und in der Größe anpassen. Über das Menü kannst du Einträge nach einer Bestätigung löschen. Heruntergeladene Dateien bleiben dabei erhalten. Größe und Position des Hauptfensters werden nach einer manuellen Größenänderung beim nächsten Start wiederhergestellt.
- Bei Serienpaketen verschiebt die App erkannte Episodendateien vor dem Einsortieren aus passenden Folgen-Unterordnern. Die App bevorzugt einen passenden bestehenden Serienordner ohne Jahreszusatz. Bei einem neuen Ordner kann sie das Jahr aus dem Release-Namen übernehmen. Auf Wunsch bleiben NFO-Dateien bei den fertigen Dateien.
- Bleibt nach dem Download oder Entpacken eine weitere NZB-Datei als einzige Nutzdatei übrig, kann die App daraus einen Folgeauftrag mit derselben Kategorie, demselben Ziel und derselben Priorität anlegen.

## Handy-Zugriff

[Anleitung für den Handy-Zugriff](MOBILE.de.md)

- Aktiviere **Einstellungen → Handy-Zugriff** in der Mac-App. Das Fenster zeigt die lokale Adresse und den Zugangscode. Öffne die Adresse in Safari auf dem iPhone und gib den Code ein. Beide Geräte müssen im selben Heimnetz sein.
- In der Weboberfläche kannst du einen NZBlnk einfügen, eine NZB-Datei hochladen, Kategorie und Verarbeitung eines inaktiven Auftrags wählen und den Fortschritt sehen. Du kannst einzelne Aufträge pausieren, fortsetzen, ihre Kategorie oder Verarbeitung ändern und inaktive Aufträge entfernen. Eine Einstellung legt fest, ob die App bei mehreren Folge-NZBs nachfragt. Der Mac muss wach sein und der Downloader in der Menüleiste laufen.
- Mit dem iPhone-Kurzbefehl kannst du eine NZB-Datei oder einen NZBlnk über **Teilen** senden. Bietet Safari nur die ganze Webseite zum Teilen an, kopiere den Link und starte den Kurzbefehl aus der App „Kurzbefehle“. Gib die Mac-Adresse und den Zugangscode einmal beim Hinzufügen ein. Die Datei wird auch bei jeder veröffentlichten [GitHub-Version](https://github.com/Schrotty74/NZBPort-Downloader/releases) einzeln zum Download angeboten.

## Erster Start, macOS-Einstellungen und Sicherungen

- Bei der ersten Einrichtung kannst du mehrere Usenet-Server und Suchdienste auswählen und Zugangsdaten eingeben. Danach wählst du Farbschema, Farbthema und Fensterhintergrund. Die Einführung läuft im Hauptfenster, lässt sich erneut öffnen und überspringen.
- Das App-Icon passt sich der Systemdarstellung an. Im Hauptfenster und in der Menüleiste erscheint dasselbe Download-Motiv.
- Mit Autostart erscheint die App bei der Anmeldung in der Menüleiste. Das Hauptfenster bleibt geschlossen.
- Die Oberfläche ist auf Deutsch und Englisch verfügbar und kann der Systemsprache folgen. Du kannst ein Farbschema und eine helle oder dunkle Darstellung wählen oder die Systemdarstellung übernehmen. Der transparente Fensterhintergrund bleibt auch sichtbar, wenn das Fenster nicht aktiv ist. „System“ richtet sich danach, ob das Fenster aktiv ist.
- Unter **Über NZBPort Downloader** siehst du die Version und suchst auf GitHub nach Updates, auf Wunsch auch nach Vorabversionen. Neue Versionen lädst du selbst herunter.
- **Tooltips anzeigen** blendet Hinweise zu den Bedienelementen ein oder aus.
- Du kannst Einstellungen als JSON sichern, vor dem Wiederherstellen eine Vorschau ansehen oder die Einstellungen zurücksetzen. Die Sicherung enthält Kategorien, Sortiervorlagen, Dateifilter, die Konfiguration des Handy-Zugriffs und weitere Einstellungen. Server- und Suchdienst-Zugangsdaten werden lokal gespeichert. Bewahre Sicherungen privat auf, denn sie können diese Zugangsdaten im Klartext enthalten.
- Du kannst nur die Konfiguration oder die ganze App zurücksetzen. Der vollständige Reset leert Warteschlange, Verlauf und Cache und startet die Einrichtung. Fertige Downloads bleiben auf dem Datenträger.

Die App erscheint auch im Dock. Über **Hilfe → Handbuch öffnen** oder den Handbuch-Link im Hauptfenster öffnest du das PDF in der gewählten Sprache.
