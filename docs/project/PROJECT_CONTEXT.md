# NZBPort Downloader project status

[Project rules](../../AGENTS.md) · [Next steps](NEXT_STEPS.md)

## Current release

The standalone macOS downloader has its own bundle identifier, settings, queue and persistent segment cache. The first public beta is [0.1.0 Beta 1, Build 31](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.1). Beta 2 is [0.1.0-beta.2, Build 44](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.2). Beta 3 was [0.1.0 Beta 3, Build 84](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.3). Beta 4 was [0.1.0 Beta 4, Build 108](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.4). The latest beta is [0.1.0 Beta 5, Build 110](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.5).

The app downloads directly over NNTP/TLS and can use multiple active servers, with up to 15 connections per server. The Mac app accepts NZB files, NZBlnk links and direct HTTPS links to NZB files. The local web interface also accepts NZB files and NZBlnk links. The optional iPhone shortcut sends an NZBlnk from the share sheet. The user confirmed the browser interface as well as both NZBlnk and local NZB-file transfer through the iPhone shortcut.

Settings can be exported to and restored from JSON. The backup includes mobile-access settings, categories, sorting templates and file filters. Credentials in backups are plain text, so backup files must remain private. The app can unpack with 7-Zip or UnRAR. Direct Unpack is an optional UnRAR setting for recognized multipart RAR archives. The NZB file list shows names, declared sizes, segment counts and recognized multipart RAR sets. Jobs support standard processing, download-only and download-with-repair modes; repair uses available PAR2 recovery files. The build bundles pinned 7-Zip, UnRAR and PAR2 helpers. The download history has its own resizable window and can be cleared without deleting downloaded files. The first-launch guide now runs in the main window and can be reopened from Settings. Built-in and custom categories can be renamed or removed. Category and default-folder views show paths only when the user has selected a custom destination.

## 1.0.0

[1.0.0, Build 115](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v1.0.0) is the first final release. It has the same features as RC 4. The user confirmed concurrent Direct Unpack and series-pack folder flattening on 26 December 2026. New features are planned for 1.1.0.

## Release candidate 4

[0.1.0 RC 4, Build 114](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-rc.4) adds a configurable limit for concurrent Direct Unpack operations, defaulting to 3. Follow-up jobs can use available server connections to prioritize early archive volumes. For series packs, matching episode files are moved out of their individual folders before sorting.

## Release candidate 3

[0.1.0 RC 3, Build 113](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-rc.3) improves direct Usenet search for dated and high-volume releases. Dated searches run a fast 2-million-article pass across configured servers first (preserving the Beta 5 path), then fall back to an unbounded deep search starting with the exact 24-hour UTC day and the smallest newsgroup first, scanning in chunks with early stop as soon as a complete NZB is found. Search settings match `nzb-monkey-go` defaults (up to 20 connections per helper, 5-second overview timeout, 500-article boundary steps, and `HealthCheck: true`). The main window streams live direct search progress (newsgroup, scanned and total articles, percentage, progress bar, server index, and deep-pass indicator) over stderr JSON lines using unbuffered reads. An optional **All servers in parallel** toggle with an info popover next to **Direct Usenet search** searches all active Usenet servers simultaneously and takes the first complete match.

## Release candidate 2

[0.1.0 RC 2, Build 112](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-rc.2) adds automatic deobfuscation for obfuscated Usenet uploads in standard and download-with-repair modes. The app recognizes PAR2 files by their `PAR2\0PKT` header, restores matching filenames from PAR2 `FileDesc` metadata, and falls back to file-signature detection (such as MKV, MP4, AVI, RAR, 7z, ZIP and NZB) when filenames still have no recognized extension. Download-only mode leaves filenames untouched. Direct NNTP line reading now uses a buffer cursor instead of shifting remaining bytes per line, NZB XML validation uses a single parser pass, and the legacy `.part` segment cache path was removed in favor of Direct Write. Five missing English strings in the settings backup UI now use the localized tables.

## Release candidate 1

[0.1.0 RC 1, Build 111](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-rc.1) adds optional progressive PAR2 verification during downloads. It is off by default. Direct Unpack receives complete, verified RAR volumes and waits for full verification or repair when early verification is unavailable. The Transparent background remains active when the window loses focus. The native gear menu aligns Settings with the other entries and shows section icons.

## Changes after Beta 4

- The main window groups file selection and editable NZBlnk or HTTPS input in Add Download.
- The Dock opens or restores the main window. The Help menu and main window link to the guide in the app’s language.
- Search settings label indexers and Easynews. Direct search fetches up to 20,000 overviews per request and can run past 90 seconds per server.
- PAR2 recovery sets retain their names when filenames are obfuscated. The Direct Unpack help explains when PAR2 verification delays extraction.

## Changes after Beta 3

- Import existing and newly added NZB files from a watched folder, with optional cleanup after import and protection against repeat imports.
- Paste copied Usenet post details on the Mac or the local web interface. Optional direct Usenet search can build an NZB using the configured servers.
- Verify with PAR2 before post-processing, fetch recovery volumes when needed, and optionally check article availability before downloading.
- See progress and active connections per file. Review possible duplicate films and episodes across resolutions. Corrected releases are allowed by default.
- Group menu toggles under Settings, show optional tooltips, and choose between resetting the configuration and fully resetting the app.

## Changes after Beta 2

| Builds | Changes |
| --- | --- |
| 45–50 | Moved settings into pages in the main window. Added category and progress details to the mobile queue, compact category display, and removal of queued jobs from the mobile interface. |
| 51–57 | Made UnRAR and Direct Unpack separate choices. Added support for multiple follow-up NZBs, with a choice prompt, and brought these options to mobile access. |
| 58–62 | Added per-job processing modes, PAR2 repair, file filters, unwanted-file patterns, and configurable movie and TV sorting templates. Added category-specific template selection and a readable placeholder guide. |
| 72–79 | Restored the native settings menu and improved setup and settings sizing. The setup can be restarted; appearance follows the macOS system setting again. |
| 80–84 | Moved setup into the main window. Settings pages expand to fit their content. Default categories no longer expose filesystem paths; users can rename or remove categories. The default download-folder row is labeled without showing its path. |

## Changes after Beta 1

| Builds | Changes |
| --- | --- |
| 32–33 | Added mobile-access settings to JSON backup and restore, retaining current mobile settings for older backups. Consolidated appearance, language, startup and queue options in the settings menu. |
| 34 | Made download history resizable and added a confirmed clear action that removes history entries only. Saved the main window size and position after manual resizing. |
| 35 | Added an archive-extractor setting for 7-Zip or UnRAR with Direct Unpack. 7-Zip remains the default; UnRAR can process recognized multipart RAR archives as verified parts arrive. ZIP and 7z continue to use 7-Zip. |
| 36 | Fixed yEnc decoding for lines whose transmitted length grows beyond the advertised payload width because of escape sequences. Decoded size and CRC checks remain in place. Four live articles from each of two configured servers passed through the production decoder. |
| 37 | Added a resizable NZB file list with filenames, declared sizes, segment counts and multipart RAR detection. The list also follows a nested follow-up NZB. |
| 38 | Ordered parts of recognized multipart RAR archives for Direct Unpack and added a running status to the NZB file list. The user confirmed Direct Unpack and sorting with a live multipart RAR download in Build 38. |
| 39 | Kept queue controls and the progress bar in place when long status text wraps in a narrow window. |
| 41–42 | Added the petrol-green system-adaptive app icon and used the same download mark in the main window and menu bar. |
| 43 | Added a first-launch guide for multiple Usenet servers, multiple search providers and credentials, and appearance settings. Corrected the User-Agent sent to search providers. |
| 44 | Replaced leftover NZBPort branding in the mobile page and search-service settings. Renamed internal Swift targets, resources and icon files to match NZBPort Downloader. |

## Validation history

- Build 114 RC 4 passed 163 Swift tests. The tests covered concurrent Direct Unpack with a shared connection limit and series packs with per-episode folders. The unchanged 92-second direct-search test was skipped. The app signature and release packages were checked.

- Build 113 RC 3 passed 162 Swift tests (156 passed, 6 env-gated helper tests skipped, including the 92-second direct-search test) and 11 Go tests (full `go test -v ./...`). App and bundled helper signatures (`7zz`, `unrar`, `par2`, `nntp-direct-search`), the DMG Applications link, ZIP, shortcut and `SHA256SUMS.txt` were checked. The user tested live progress reporting, two-pass dated direct search, and optional parallel multi-server direct search on a 2022 multi-group NZBlnk (found in ~54 seconds on Eweka alone) and a 2024 high-volume NZBlnk in `alt.binaries.frogs` (14.4M articles in the 24-hour day, 28.9M in the 48-hour window; independently confirmed by a tester running `nzb-monkey-go` to take up to 30 minutes).

- Build 112 RC 2 passed 161 Swift tests (including the 92-second direct-search test, six deobfuscation tests and bundled PAR2 helper tests; one optional UnRAR test was skipped) and eight Go tests. The user confirmed live obfuscated MKV deobfuscation, progressive PAR2 verification with Direct Unpack on a multipart RAR download, drag-and-drop and NZBlnk imports, language switching, and local NZB-file transfer through the iPhone shortcut. App and helper signatures, the DMG Applications link, ZIP, shortcut and `SHA256SUMS.txt` were checked.

- Build 110 passed 152 Swift tests and eight Go tests. In a simulated NNTP search, the first group streamed overviews for 92 seconds before the second returned a complete NZB. The release build, app and helper signatures, DMG Applications link, ZIP and shortcut were checked.

- Build 108 Beta 4 passed 146 Swift tests and five Go tests from a fresh release checkout. The signed direct-search helper returned a complete NZB in a live Newshosting test. The app and helper signatures, DMG Applications link, ZIP, shortcut payload and checksums were verified.

- Build 31 Beta 1 passed 84 automated tests. The DMG, ZIP, Applications link, app signatures and shortcut were checked. Uploaded assets matched their local copies byte for byte.
- Build 35 passed 89 automated tests. A simulated NNTP test started extracting two 13-part RAR5 archives before the second part arrived. One test archive was password protected. Extracted output matched the test data.
- Build 36 passed 90 automated tests. Four live articles from each of two configured servers decoded with the production yEnc decoder.
- Build 37 passed 91 automated tests. Tests covered missing or invalid NZB size metadata and switching the file list to a follow-up NZB.
- Build 38 passed 92 automated tests. A simulated NNTP test checked request ordering for `.rar`, `.r00` and `.r01` and the normal download path without Direct Unpack. The user later confirmed a live Direct Unpack and sorting run on this build.
- Build 39 passed 93 automated tests. An AppKit layout test checked short and wrapped status text with changing progress values.
- Build 44 passed all 95 automated tests. The local app, bundled helper signatures and release packages were checked. The test suite verifies the app’s User-Agent during simulated provider searches and NZB retrieval. No live Videothek request or visible onboarding session was tested.
- Build 84 passed all 115 automated tests. The app architecture, bundled helper signatures, DMG and ZIP contents, Applications link, iPhone shortcut and SHA-256 files were checked. The DMG and ZIP match their checked local copies. No live Usenet download was performed for this build.

The live Direct Unpack and sorting run was confirmed on Build 38. Keep runtime checks tied to the exact build observed. Build 84 package and asset checks are complete.
