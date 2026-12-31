# Lokale Import-API

[English](API.md) · [Handy-Zugriff einrichten](MOBILE.de.md) · [Projektübersicht](README.de.md)

Über die HTTP-API von NZBPort Downloader kannst du NZB-Dateien und NZBlnk-Links zur Warteschlange hinzufügen. Diese Anleitung beschreibt die aktuell verfügbaren Endpunkte.

## Verbindung einrichten

Aktiviere in der Mac-App **Einstellungen → Handy-Zugriff**. Dort stehen Host, Port und Zugangscode. Der Standardport ist `8765`. Der Zugangscode dient als Bearer-Token.

```http
Authorization: Bearer <zugangscode>
```

Die Verbindung läuft im Heimnetz über **HTTP/1.1**. Der eingebaute Server nutzt unverschlüsseltes HTTP. Das gilt auch für den Zugangscode und die übermittelten Daten. Gib den Port nicht ins Internet frei. Sende beim Upload `Content-Length`. Der Server unterstützt keine Chunked-Übertragung.

## NZB-Datei hinzufügen

Sende `POST /api/jobs?filename=beispiel.nzb&category=default` mit `Content-Type: application/x-nzb`. Der Request-Body enthält die unveränderte NZB-Datei als XML. `filename` ist Pflicht. Codiere Leer- und Sonderzeichen im Dateinamen für die URL. Das Uploadlimit beträgt 16 MiB.

```bash
BASE_URL='http://mac-adresse:8765'
TOKEN='dein-zugangscode'

curl --http1.1 \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/x-nzb' \
  --data-binary '@beispiel.nzb' \
  "$BASE_URL/api/jobs?filename=beispiel.nzb&category=default"
```

Trage das Entpackpasswort im vorhandenen `<head>` der NZB ein. Falls der Abschnitt fehlt, füge ihn vor dem ersten `<file>` ein. Maskiere XML-Sonderzeichen im Passwort.

```xml
<head>
  <meta type="password">beispielpasswort</meta>
</head>
```

Die API liest das Entpackpasswort aus diesem XML-Element. `filename` gibt den Dateinamen an. Ein Zusatz wie `{{passwort}}` im Dateinamen oder ein separater `password`-Parameter hat für das Entpacken keine Wirkung.

## NZBlnk hinzufügen

Sende `POST /api/jobs` mit `Content-Type: application/json`. Das JSON-Objekt enthält `link` und optional `category`. Die App sucht die NZB mit den eingerichteten Suchdiensten. `link` darf auch ein direkter HTTPS-Link zu einer NZB-Datei sein, den die App dann herunterlädt. Die JSON-Anfrage darf bis zu 16 KiB groß sein.

```json
{
  "link": "<NZBlnk-URL>",
  "category": "default"
}
```

## Kategorie wählen

`GET /api/state` liefert JSON mit `jobs`, `queuePaused` und `categories`. Jede Kategorie hat eine `id` und einen `title`. Sende bei der Auswahl die `id`.

- Mit `default` landet der Auftrag ohne Kategorie im Standard-Downloadordner.
- Mit einer Kategorie-ID aus `GET /api/state` wählst du den zugehörigen Zielordner.
- Ohne `category` greift die automatische Kategorieerkennung. Sind sichtbare Kategorien vorhanden, muss die Erkennung eingeschaltet sein und eine passende Kategorie finden. Andernfalls antwortet der Server mit `422`. Wenn keine Kategorien sichtbar sind, landet der Auftrag im Standard-Downloadordner.

Die App-Einstellung **Neue Downloads pausiert hinzufügen** gilt auch für API-Importe.

## Verarbeitung eines Warteschlangenauftrags ändern

Sende `POST /api/jobs/{job-id}/processing` mit `Content-Type: application/json`. Der Auftrag darf gerade nicht aktiv sein. Verwende die Auftrags-ID aus `GET /api/state`.

```json
{
  "mode": "downloadAndRepair"
}
```

`mode` akzeptiert `standard` (prüfen und entpacken), `downloadOnly` oder `downloadAndRepair`. Für die Reparatur verwendet die App verfügbare PAR2-Wiederherstellungsdateien. Bei Erfolg antwortet der Server mit `200`, bei ungültigem Inhalt mit `400`, wenn der Auftrag nicht mehr in der Warteschlange ist mit `404` und wenn er gerade nicht geändert werden kann mit `409`.

## Geschwindigkeit begrenzen

Sende `POST /api/queue/speed` mit `Content-Type: application/json`. `percent` nimmt Werte von `10` bis `100` in Zehnerschritten an; bei `100` wird nicht begrenzt.

```json
{
  "percent": 50
}
```

Läuft gerade der Zeitplan, gilt der neue Wert für dessen Zeitraum, sonst für die allgemeine Begrenzung. `GET /api/state` liefert den aktuellen Wert als `speedPercent` und bei laufendem Zeitplan dessen Ende als `speedScheduleEnd`. Der Server antwortet mit `200`, bei einem ungültigen Wert mit `400` und mit `409`, solange am Mac keine Leitungsgeschwindigkeit eingetragen ist. Dann fehlt auch `speedPercent`.

## Antworten

| Status | Bedeutung |
| --- | --- |
| `201` | Der Auftrag wurde hinzugefügt. Die Antwort enthält ein `message`-Feld. |
| `400` | Die Anfrage ist ungültig oder der Dateiname fehlt. |
| `401` | Der Bearer-Token fehlt oder ist falsch. |
| `409` | Der Auftrag wurde kürzlich hinzugefügt oder ein anderer Import läuft. |
| `413` | Die Anfrage überschreitet das Größenlimit des HTTP-Servers. |
| `415` | Der Inhaltstyp wird nicht unterstützt. |
| `422` | NZB oder Link ist ungültig, die Kategorie fehlt oder ist ungültig, oder der Import ist fehlgeschlagen. |
| `503` | Die Warteschlange ist nicht verfügbar. |

Werte den HTTP-Statuscode aus. Der Text in `message` kann sich je nach App-Sprache unterscheiden.

Der Endpunkt für die Verarbeitungsart kann außerdem mit den oben beschriebenen Statuscodes `200`, `400`, `404` und `409` antworten.
