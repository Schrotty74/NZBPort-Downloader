# NZBPort Downloader am iPhone verwenden

[English](MOBILE.md) · [Projektübersicht](README.de.md) · [Import-API](API.de.md)

1. Aktiviere in der Mac-App **Einstellungen → Handy-Zugriff**. Dort stehen die lokale Adresse und der Zugangscode. Wenn Ethernet und WLAN aktiv sind, ist jede Adresse mit dem passenden Anschluss beschriftet.
2. Verbinde das iPhone mit demselben Heimnetz. Öffne in Safari die vollständige Adresse aus der Mac-App samt `http://` und Port. Gib dann den Zugangscode ein.

## Downloads in Safari hinzufügen

Füge in der Weboberfläche einen NZBlnk oder einen direkten HTTPS-Link zu einer NZB-Datei ein oder wähle eine `.nzb`-Datei zum Hochladen. Wähle die Kategorie und Verarbeitung für den Auftrag. Standard prüft und entpackt, die anderen Modi laden nur herunter oder laden herunter und reparieren mit vorhandenen PAR2-Dateien. In der Warteschlange siehst du die Kategorie, kannst Kategorie oder Verarbeitung ändern und inaktive Aufträge entfernen. Außerdem siehst du den Fortschritt und kannst die Warteschlange pausieren oder fortsetzen. Unter **Downloadgeschwindigkeit** begrenzt du das Tempo; dafür muss am Mac die Leitungsgeschwindigkeit eingetragen sein. Bei mehreren gefundenen Folge-NZBs legt eine Einstellung fest, ob die Weboberfläche nachfragt, welche übernommen werden sollen.

## Downloads über das Teilen-Menü senden (optional)

Öffne auf dem iPhone den [iCloud-Link zum Kurzbefehl](https://www.icloud.com/shortcuts/b9a0f8de0e0c4390b7e15ce0349e2af4) und tippe auf **Kurzbefehl hinzufügen**. Die Datei **NZBPort-Downloader.shortcut** bekommst du auch über die Weboberfläche oder auf [GitHub Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases). Gib beim Hinzufügen dieselbe Mac-Adresse ohne abschließenden Schrägstrich und denselben Zugangscode ein. Wähle danach beim Teilen den Kurzbefehl und darin **NZBlnk** (auch für HTTPS-Links zu NZB-Dateien) oder **NZB-Datei**. Falls Safari nur die ganze Webseite zum Teilen anbietet, kopiere den NZBlnk und starte den Kurzbefehl in der App „Kurzbefehle“.

Der Mac muss wach sein und NZBPort Downloader muss laufen. Das Fenster kann geschlossen bleiben.
