# Use NZBPort Downloader from your iPhone

[Deutsch](MOBILE.de.md) · [Project overview](README.md) · [Import API](API.md)

1. Open **Settings → Mobile Access** in the Mac app and enable access. The window shows the local address and access code. If both Ethernet and Wi-Fi are active, it labels each address.
2. On your iPhone, join the same home network. Open the full address shown on the Mac in Safari, including `http://` and the port, then enter the access code.

## Add downloads in Safari

Paste an NZBlnk or a direct HTTPS link to an NZB file into the web interface, or select a `.nzb` file to upload. Select a category and processing mode for the job. The standard mode verifies and unpacks; the other modes download only or download and repair with available PAR2 files. In the queue, you can see the assigned category, change the category or processing mode, and remove an inactive job. You can also view progress and pause or resume the queue. **Download speed** limits the speed once the line speed is set on the Mac. When several follow-up NZBs are found, a setting controls whether the web interface asks which ones to add.

## Send downloads from the share sheet (optional)

Open the [iCloud shortcut link](https://www.icloud.com/shortcuts/b9a0f8de0e0c4390b7e15ce0349e2af4) on your iPhone and tap **Add Shortcut**. You can also get **NZBPort-Downloader.shortcut** from the web interface or [GitHub Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases). Enter the same Mac address without a trailing slash and the access code when you add the shortcut. Then use **Share → NZBPort Downloader** and choose the link option (NZBlnk, also used for HTTPS links to NZB files) or the file option. If Safari only offers to share the webpage, copy the NZBlnk and run the shortcut from Shortcuts.

Keep the Mac awake and NZBPort Downloader running. Its window can stay closed.
