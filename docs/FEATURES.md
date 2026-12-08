# NZBPort Downloader features

[Overview](README.md) · [Deutsch](FEATURES.de.md)

## Import and search

- Open local NZB files or pass an NZBlnk link to the app. You can choose NZBPort Downloader as the default app for NZBlnk links in its settings.
- Use the watched folder to import complete NZB files automatically. You can opt to move the original NZB to the Trash after import.
- Search NZBIndex, NZBKing, BinSearch, Treasure Maps, NewzBay, NinjaCentral, DrunkenSlug, NZBFinder, Videothek.io and Easynews. Set their order and turn each provider on or off. The app searches enabled providers in order and skips those that require credentials you have yet to enter.
- Test each provider with a sample NZBlnk. Easynews has a built-in test search. You can also save an NZB file from a regular search.

## Categories and destinations

- Use the built-in categories or create your own. Rename or remove either kind of category, choose destination folders, mark favorites and change their order, or hide categories you rarely use. A category shows a folder path only after you choose a custom folder; the standard download folder is labeled without exposing its path.
- Map recognized media types to categories and add rules for specific titles. When automatic categorization is enabled, a clear match uses the mapped destination. Otherwise, the app offers a category picker.
- Change the category or select an exact destination folder for a job while it is inactive.

## Queue and completed files

- Direct Write stores each segment at its offset in the working file. The persistent cache verifies downloaded segments when a job resumes and fetches missing or damaged parts again.
- Choose 7-Zip or UnRAR under **Settings → Archive extraction**. 7-Zip remains the default and handles formats such as ZIP and 7z. With UnRAR selected, turn on Direct Unpack to start extracting recognized multipart RAR archives as their verified parts arrive. Direct Unpack can increase system load because downloading and extraction happen at the same time. The NZB file list shows archive members, declared sizes and segment counts, whether a multipart RAR set was recognized, and when Direct Unpack is running.
- Choose a processing mode for each queued job: standard verification and extraction, download only, or download with PAR2 repair. Repair uses available PAR2 recovery files when needed. Extension allowlists or blocklists and unwanted-file patterns can control which extracted files are kept. These filters do not run in download-only mode. Custom movie and TV sorting templates can use the documented placeholders and apply to selected categories.

- Add new jobs in a paused state if you want to review the queue before downloading. Pause or resume individual jobs or the entire queue. Remove unfinished jobs with confirmation.
- Server connection limits are shared across overlapping downloads. Unpacking and sorting run in queue order.
- Completed jobs leave the active queue and remain in the history. You can see queue status in the menu bar and enable macOS notifications for completed and failed jobs.
- The history opens in a resizable window. Clear it from the menu after confirmation; this removes history entries and leaves downloaded files in place. The main window restores its size and position after you resize it.
- The app prefers a matching existing TV folder without a year suffix. A new folder can take its year from the release name. You can choose to keep NFO files with the finished files.
- If the only payload after downloading or unpacking is another NZB file, the app can queue it as a follow-up with the same category, destination and priority.

## Mobile access

[Mobile access setup guide](MOBILE.md)

- Open **Settings → Mobile Access** in the Mac app and enable access. The window shows the local address and access code. On a phone connected to the same network, open the address in your mobile browser and enter the code. The web interface works on iPhone and Android without a shortcut.
- Use the web interface to paste an NZBlnk, upload an NZB file, choose a category and processing mode for an inactive job, or check progress. You can pause, resume, change the category or processing mode, and remove an inactive job. A preference controls whether the app asks you to choose when a job produces multiple follow-up NZBs. Keep the Mac awake and the downloader running in the menu bar.
- The iPhone shortcut accepts a shared NZB file or NZBlnk. If Safari only offers to share the webpage, copy the link and run the shortcut from the Shortcuts app. Enter your Mac address and access code once when you add the shortcut. The shortcut is also listed as a separate download with each published [GitHub release](https://github.com/Schrotty74/NZBPort-Downloader/releases).

## First launch and macOS settings

- On first launch, configure multiple Usenet servers and choose several search providers. Enter credentials for providers you select, then set the color scheme, color theme and window background. The setup runs in the main window, can be opened again from Settings, and can be skipped. Resetting settings starts a fresh setup; it leaves the queue, history and downloaded files in place.
- The macOS app icon adapts to system appearances. The main window and menu bar use the same download mark.
- The interface is available in English and German and can follow the system language. Choose a color theme and follow the system appearance or select light or dark mode.
- Export settings to a JSON backup, preview an import before restoring it, or reset preferences. Backups include categories, sorting templates, file filters, the mobile access configuration and other app settings. The app stores server and search credentials locally. Backup files can contain those credentials in plain text, so keep the files private.
