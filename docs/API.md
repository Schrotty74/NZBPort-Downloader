# Local import API

[Deutsch](API.de.md) · [Mobile access setup](MOBILE.md) · [Project overview](README.md)

NZBPort Downloader exposes an HTTP API for adding NZB files and NZBlnk links to the queue. This guide describes the currently available endpoints.

## Connection settings

Enable **Settings → Mobile Access** in the Mac app. Use the host and port shown there. The default port is `8765`. Use the Mobile Access code as the bearer token.

```http
Authorization: Bearer <access-code>
```

Connect over **HTTP/1.1** on the home network. The built-in server uses plain HTTP, so the token and request body are sent without encryption. Keep the port off the public internet. Send a `Content-Length` header with uploads. Chunked transfer encoding is unsupported.

## Add an NZB file

Send `POST /api/jobs?filename=example.nzb&category=default` with `Content-Type: application/x-nzb`. Put the raw NZB XML in the request body. The query parameter `filename` is required. URL-encode it if it contains spaces or special characters. The maximum upload size is 16 MiB.

```bash
BASE_URL='http://mac-address:8765'
TOKEN='your-access-code'

curl --http1.1 \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/x-nzb' \
  --data-binary '@example.nzb' \
  "$BASE_URL/api/jobs?filename=example.nzb&category=default"
```

The archive password belongs in the NZB’s existing `<head>` element. If the file has no `<head>`, add one before its first `<file>` element. Escape any XML special characters in the password.

```xml
<head>
  <meta type="password">example-password</meta>
</head>
```

The API reads the archive password from that XML element. The `filename` field supplies the filename. A `{{password}}` suffix or separate `password` request parameter has no special meaning.

## Add an NZBlnk

Send `POST /api/jobs` with `Content-Type: application/json`. The JSON object contains `link` and an optional `category`. The app uses its configured search providers to resolve the link. The JSON body limit is 16 KiB.

`link` may also be a direct HTTPS link to an NZB file, which the app then downloads.

```json
{
  "link": "<NZBlnk URL>",
  "category": "default"
}
```

## Choose a category

`GET /api/state` returns JSON with `jobs`, `queuePaused`, and `categories`. Each category has an `id` and `title`. Use the `id` when sending a request.

- Use `default` to send the job to the default download folder without assigning a category.
- Use a category ID from `GET /api/state` to select that category.
- Omit `category` to use automatic categorization. If visible categories exist, automatic categorization must be enabled and find a matching category or the API returns `422`. When no categories are visible, the job uses the standard download folder.

The app’s **Add new downloads paused** setting applies to API imports as well.

## Change a queued job's processing mode

Send `POST /api/jobs/{job-id}/processing` with `Content-Type: application/json`. The job must be inactive. Use the job ID returned by `GET /api/state`.

```json
{
  "mode": "downloadAndRepair"
}
```

`mode` accepts `standard` (verify and unpack), `downloadOnly`, or `downloadAndRepair`. Repair uses available PAR2 recovery files. The response is `200` when the mode is saved, `400` for an invalid body, `404` when the job is no longer in the queue, or `409` when the job cannot currently be changed.

## Limit the download speed

Send `POST /api/queue/speed` with `Content-Type: application/json`. `percent` accepts values from `10` to `100` in steps of ten; `100` means no limit.

```json
{
  "percent": 50
}
```

While the schedule is active, the new value applies to its time window, otherwise to the general limit. `GET /api/state` returns the current value as `speedPercent` and, during the schedule, its end time as `speedScheduleEnd`. The response is `200` on success, `400` for an invalid value, or `409` if no line speed is set on the Mac. In that case `speedPercent` is missing as well.

## Responses

| Status | Meaning |
| --- | --- |
| `201` | The job was added to the queue. The response has a `message` field. |
| `400` | The request is malformed or the filename is missing. |
| `401` | The bearer token is missing or incorrect. |
| `409` | The submission is a recent duplicate or another import is in progress. |
| `413` | The request exceeds the HTTP server’s size limit. |
| `415` | The content type is unsupported. |
| `422` | The NZB or link is invalid, the category is missing or invalid, or the import failed. |
| `503` | The download queue is unavailable. |

Use the HTTP status code when handling responses. The `message` text can vary with the app language.

The processing-mode endpoint can also return `200`, `400`, `404`, or `409` as described above.
