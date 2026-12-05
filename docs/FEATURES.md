# NZBPort Downloader features

[Overview](../README.md) · [Deutsch](FEATURES.de.md)

## Import and search

- Open local NZB files or pass an NZBlnk link to the app. You can choose NZBPort Downloader as the default app for NZBlnk links in its settings.
- Use the watched folder to import complete NZB files automatically. You can opt to move the original NZB to the Trash after import.
- Search NZBIndex, NZBKing, BinSearch, Treasure Maps, NewzBay, NinjaCentral, DrunkenSlug, NZBFinder, Videothek.io and Easynews. Set their order and turn each provider on or off. The app searches enabled providers in order and skips those that require credentials you have yet to enter.
- Test each provider with a sample NZBlnk. Easynews has a built-in test search. You can also save an NZB file from a regular search.

## Categories and destinations

- Use the built-in categories or create your own. Choose destination folders, mark favorites and change their order, or hide categories you rarely use.
- Map recognized media types to categories and add rules for specific titles. When automatic categorization is enabled, a clear match uses the mapped destination. Otherwise, the app offers a category picker.
- Change the category or select an exact destination folder for a job while it is inactive.

## Queue and completed files

- Add new jobs in a paused state if you want to review the queue before downloading. Pause or resume individual jobs or the entire queue. Remove unfinished jobs with confirmation.
- Server connection limits are shared across overlapping downloads. Unpacking and sorting run in queue order.
- Completed jobs leave the active queue and remain in the history. You can see queue status in the menu bar and enable macOS notifications for completed and failed jobs.
- The app prefers a matching existing TV folder without a year suffix. A new folder can take its year from the release name. You can choose to keep NFO files with the finished files.
- If the only payload after downloading or unpacking is another NZB file, the app can queue it as a follow-up with the same category, destination and priority.

## macOS settings and backups

- Enable launch at login to start in the menu bar with the main window closed.
- The interface is available in English and German and can follow the system language. Choose a color theme and follow the system appearance or select light or dark mode.
- Export settings to a JSON backup, preview an import before restoring it, or reset preferences. The app stores server and search credentials locally. Backup files can contain those credentials in plain text, so keep the files private.
