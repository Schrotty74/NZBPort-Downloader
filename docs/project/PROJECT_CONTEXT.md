# NZBPort Downloader project status

[Project rules](AGENTS.md) · [Next steps](NEXT_STEPS.md)

## Current release candidate

The standalone macOS downloader has its own bundle identifier, settings, queue and persistent segment cache. The first public beta is [0.1.0 Beta 1, Build 31](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v0.1.0-beta.1). The current public beta is version 0.1.0-beta.2, Build 44.

The app downloads directly over NNTP/TLS and can use multiple active servers, with up to 15 connections per server. It accepts NZB files and NZBlnk links, including imports through a local home-network web interface. The optional iPhone shortcut sends an NZBlnk from the share sheet. A user confirmed the browser interface and NZBlnk shortcut transfer on an iPhone. The shortcut's NZB-file transfer from iPhone has not yet been confirmed.

Settings can be exported to and restored from JSON. The backup includes mobile-access settings. Credentials in backups are plain text, so backup files must remain private. The app can unpack with 7-Zip or, when selected in settings, UnRAR. With UnRAR, recognized multipart RAR archives can unpack while parts arrive. The NZB file list shows names, declared sizes, segment counts and recognized multipart RAR sets. The download history has its own resizable window and can be cleared without deleting downloaded files. The main window restores its size and position after manual resizing. New installations can use a first-launch guide to set up multiple servers, multiple search providers and their credentials, and the app’s appearance.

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

- Build 31 Beta 1 passed 84 automated tests. The DMG, ZIP, Applications link, app signatures and shortcut were checked. Uploaded assets matched their local copies byte for byte.
- Build 35 passed 89 automated tests. A simulated NNTP test started extracting two 13-part RAR5 archives before the second part arrived. One test archive was password protected. Extracted output matched the test data.
- Build 36 passed 90 automated tests. Four live articles from each of two configured servers decoded with the production yEnc decoder.
- Build 37 passed 91 automated tests. Tests covered missing or invalid NZB size metadata and switching the file list to a follow-up NZB.
- Build 38 passed 92 automated tests. A simulated NNTP test checked request ordering for `.rar`, `.r00` and `.r01` and the normal download path without Direct Unpack. The user later confirmed a live Direct Unpack and sorting run on this build.
- Build 39 passed 93 automated tests. An AppKit layout test checked short and wrapped status text with changing progress values.
- Build 44 passed all 95 automated tests. The local app, bundled helper signatures and release packages were checked. The test suite verifies the app’s User-Agent during simulated provider searches and NZB retrieval. No live Videothek request or visible onboarding session was tested.

The live Direct Unpack and sorting run was confirmed on Build 38. Keep runtime checks tied to the exact build observed. PAR2 verification and repair remain planned.
