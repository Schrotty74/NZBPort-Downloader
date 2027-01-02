# NZBPort Downloader features

[Overview](README.md) · [Deutsch](FEATURES.de.md)

## Import and search

- Open local NZB files or enter an NZBlnk or direct HTTPS NZB link in the main window. Direct links must return a valid NZB file. If you copy a link without a key from the website of a configured Newznab indexer, the app fetches the NZB with your saved API key. You can choose NZBPort Downloader as the default app for NZBlnk links in its settings.
- The watched folder imports complete NZB files already present when monitoring starts and picks up files added later. Successful imports with the original still present are remembered across restarts. You can opt to move the original NZB to the Trash after import.
- Search NZBIndex, BinSearch, Treasure Maps, NewzBay, NinjaCentral, DrunkenSlug, NZBFinder, Videothek.io and Easynews. Drag them into the order you want and turn each provider on or off. The app searches enabled providers in order and skips those that require credentials you have yet to enter. The settings distinguish indexers from the Easynews Usenet search service.
- Paste a Usenet post with a header and at least one group. An archive password, release name and upload date are optional. Put **Direct Usenet search** in your preferred position in the search order to build an NZB from the configured Usenet servers. Without a date, it checks up to 500,000 recent article numbers per group. With a date, it first runs a fast pass capped at 2 million article numbers across your servers, then falls back to an unbounded deep search that starts with the exact 24-hour UTC day and the smallest group first, stopping as soon as a complete match is found. You can optionally enable **All servers in parallel** to search all active Usenet servers at once and take the first complete match. Direct search shows live progress (newsgroup, scanned and total articles, percentage and progress bar) and supports cancellation. It requests overview data in blocks of up to 20,000 articles using up to 20 connections per search helper with a 5-second overview timeout and 500-article boundary steps.
- Test supported providers with a sample NZBlnk. Easynews has a built-in test search. You can also save an NZB file from a regular search.

- Under **Gear menu → RSS Feeds** (below the search services) you can subscribe to your indexers’ RSS feeds. Feeds are grouped by provider; pick the provider at the top. Cart feeds start downloads automatically, up to 5 per check. Other feeds need at least one required word (`*` takes everything). Their new matches are added, paused, only if the subscription has **Add new matches to the download list** turned on. Each feed has its own excluded words and category. The app checks every 10 minutes and skips entries present at the first check. **Show Matches** lists all matching entries in the feed so you can add individual ones, paused. Pick the period: today, 3 days, 7 days or all. Entries that have since dropped out of the feed are kept for 7 days. For NZBFinder, only “My Cart” is allowed. The RSS address contains your API key and is stored unencrypted in preferences and backups.

## Categories and destinations

- Use the built-in categories or create your own. Rename or remove either kind of category, choose destination folders, mark favorites and drag them into order, or hide categories you rarely use. A category shows a folder path only after you choose a custom folder; the standard download folder is labeled without exposing its path.
- Map recognized media types to categories and add rules for specific titles. Drag the rules to change their order. When automatic categorization is enabled, a clear match uses the mapped destination. Otherwise, the app offers a category picker.
- Change the category or select an exact destination folder for a job while it is inactive.

## Queue and completed files

- Direct Write stores each segment at its offset in the working file. The persistent cache verifies downloaded segments when a job resumes and fetches missing or damaged parts again.
- Choose 7-Zip or UnRAR under **Settings → Archive extraction**. 7-Zip remains the default and handles formats such as ZIP and 7z. With UnRAR selected, Direct Unpack can start extracting recognized multipart RAR archives as their verified parts arrive. Enable “Verify PAR2 during download” under Archive extraction to check received blocks early. UnRAR receives complete, verified RAR volumes. If early verification fails, extraction waits for the full check or repair. The option is off by default. Set the number of parallel Direct Unpack operations next to the switch. The default is 3. The Direct Unpack information in settings explains this dependency. Direct Unpack can increase system load because downloading and extraction happen at the same time. The NZB file list shows archive members, declared sizes and segment counts, whether a multipart RAR set was recognized, when Direct Unpack is running, and the download progress and active connections per file.
- Choose a processing mode for each queued job: standard verification and extraction, download only, or download with PAR2 repair. In standard mode, verification uses the first available PAR2 file and fetches more recovery data as needed. The optional availability check before downloading is off by default. Extension allowlists or blocklists and unwanted-file patterns can control which extracted files are kept. These filters do not run in download-only mode. Custom movie and TV sorting templates can use the documented placeholders and apply to selected categories.
- Automatic deobfuscation restores filenames for obfuscated uploads in standard and repair modes. The app detects PAR2 files by their header, renames matching files from PAR2 metadata, and falls back to file signatures (such as MKV, MP4, AVI, RAR, 7z, ZIP and NZB) when names still lack a recognized extension. Download-only mode leaves filenames unchanged.

- Add new jobs in a paused state if you want to review the queue before downloading. Pause or resume individual jobs or the entire queue. Remove unfinished jobs with confirmation.
- Set a job’s priority to **Low**, **Normal**, **High** or **Force**, and rename it if needed.
- The app warns you about duplicate downloads and variants of a release, and you decide whether to add the job anyway. With **Allow corrected releases** on, the first correction recognized as PROPER, REAL or REPACK is added without a variant warning.
- Mark a Usenet server **Use only as a reserve**, for example a block account. The app asks it only for articles that are missing or damaged on every other active server. If another server is merely unreachable, the reserve stays unused. Direct search leaves reserve servers out. If only reserve servers are active, they download normally.
- The server list shows how much was downloaded through each server. Reset the counter when editing the server; direct searches are not counted. Drag servers by their handle to change the order.
- Under **Usenet Servers**, enter your line speed in MB/s and limit downloads to between 10 and 100%. A schedule can use a different limit during a daily time window, also across midnight. You can change the limit from the menu bar and the web interface on your phone too.
- Before a job starts, the app checks the free space on the download and destination volumes. If there isn't enough, it pauses the job with a message and moves on to the next one. **Resume** downloads it anyway. The check needs the sizes declared in the NZB.
- For password-protected archives, the app tries the job's password, the one in the NZB and then your list under **Settings → Archive extraction**. If none fits, enter it on the job. Unpacking then continues without a new download. The passwords are stored unencrypted.
- The Mac stays awake while downloads run; the display may still turn off. Turn this off with **Keep the Mac awake while downloading**.
- Server connection limits are shared across overlapping downloads. Direct Unpack can run for multiple jobs within the configured limit. Other post-processing follows queue order.
- Completed jobs leave the active queue and remain in the history. The menu bar shows queue status and the Dock icon shows progress. You can enable macOS notifications for completed and failed jobs.
- The history keeps the last 100 jobs and can be searched. For each entry you can show the folder in Finder or download the job again. The app keeps a copy of the NZB on your Mac for this and deletes it along with the entry. Entries from older versions have no copy.
- The history shows the size of each job, as declared in the NZB, and the total of finished jobs. If a size is unknown, the total is marked as incomplete.
- With UnRAR and Direct Unpack, a single RAR archive that is already extracted goes to the destination without waiting for the active job.
- The history opens in a resizable window. Clear it from the menu after confirmation; this removes history entries and leaves downloaded files in place. The main window restores its size and position after you resize it.
- For series packs, the app moves recognized episode files out of matching per-episode folders before sorting. The app prefers a matching existing TV folder without a year suffix. A new folder can take its year from the release name. You can choose to keep NFO files with the finished files.
- If the only payload after downloading or unpacking is another NZB file, the app can queue it as a follow-up with the same category, destination and priority.

## Mobile access

[Mobile access setup guide](MOBILE.md)

- Open **Settings → Mobile Access** in the Mac app and enable access. The window shows the local address and access code. In Safari on your iPhone, open that address while connected to the same network and enter the code.
- Use the web interface to paste an NZBlnk, upload an NZB file, choose a category and processing mode for an inactive job, or check progress. You can pause, resume, change the category or processing mode, and remove an inactive job. You can also limit the download speed there once the line speed is set on the Mac. A preference controls whether the app asks you to choose when a job produces multiple follow-up NZBs. Keep the Mac awake and the downloader running in the menu bar.
- The iPhone shortcut accepts a shared NZB file or NZBlnk. If Safari only offers to share the webpage, copy the link and run the shortcut from the Shortcuts app. Enter your Mac address and access code once when you add the shortcut. The shortcut is also listed as a separate download with each published [GitHub release](https://github.com/Schrotty74/NZBPort-Downloader/releases).

## First launch and macOS settings

- On first launch, configure multiple Usenet servers and choose several search providers. Enter credentials for providers you select, then set the color scheme, color theme and window background. The setup runs in the main window, can be opened again from Settings, and can be skipped. Resetting settings starts a fresh setup; it leaves the queue, history and downloaded files in place.
- The macOS app icon adapts to system appearances. The main window and menu bar use the same download mark.
- With launch at login, the app appears in the menu bar when you sign in. The main window stays closed.
- The interface is available in English and German and can follow the system language. Choose a color theme and follow the system appearance or select light or dark mode. The color theme tints the whole window, not just buttons and icons. The Transparent background remains visible when the window loses focus; System follows the window’s active state. With the Transparent background, a slider sets how much of the desktop shows through.
- **About NZBPort Downloader** shows the version and checks GitHub for updates, including prereleases if you like. You download new versions yourself.
- **Show tooltips** turns the hints on controls on or off.
- Export settings to a JSON backup, preview an import before restoring it, or reset preferences. Backups include categories, sorting templates, file filters, the mobile access configuration and other app settings. The app stores server and search credentials locally. Backup files can contain those credentials in plain text, so keep the files private. **Protect with password** encrypts the file (AES-256-GCM with a PBKDF2 key). The app can generate a password and copy it to the clipboard. It is not stored, so a protected backup is lost without it.
- Reset only the configuration or reset the app to return to first launch. A full reset clears the queue, history and cache. Finished downloads stay on disk.

The app also appears in the Dock. Use **Help → Open User Guide** or the guide link in the main window to open the PDF in the selected language.
