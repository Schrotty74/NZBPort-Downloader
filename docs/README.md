<img src="app-icon.png" alt="NZBPort Downloader" width="112">

# NZBPort Downloader for macOS

[Deutsch](README.de.md) · [Download 1.0.0](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v1.0.0) · [Download 1.1.0 Beta 2](https://github.com/Schrotty74/NZBPort-Downloader/releases/tag/v1.1.0-beta.2) · [iPhone setup](MOBILE.md) · [Import API](API.md) · [User guide (PDF)](NZBPort-Downloader-User-Guide-EN.pdf)

NZBPort Downloader is a standalone Usenet and NZB downloader for Macs with Apple Silicon. Open an NZB file, an NZBlnk link or a direct HTTPS link to an NZB file to download over NNTP with TLS. Resume interrupted downloads, choose 7-Zip or UnRAR for archive handling, and add downloads from a phone on the same home network. On first launch, a setup guide helps configure servers, search providers and the app’s appearance.

The setup guide lets you add more than one Usenet server, select several search providers and enter their credentials, then choose the color scheme, color theme and window background. You can skip the guide and change these settings later.

## Screenshots

<a href="screenshots/en/direct-downloads.png"><img src="screenshots/en/direct-downloads-preview.webp" alt="Direct downloads" width="46%"></a>
<a href="screenshots/en/search-providers.png"><img src="screenshots/en/search-providers-preview.webp" alt="Search providers" width="46%"></a>
<a href="screenshots/en/download-history.png"><img src="screenshots/en/download-history-preview.webp" alt="Download history" width="46%"></a>
<a href="screenshots/en/categories.png"><img src="screenshots/en/categories-preview.webp" alt="Categories" width="46%"></a>

## Ten key features

1. Direct Usenet downloads over encrypted NNTP connections.
2. Multiple Usenet servers with up to 15 connections per active server and fallback when an article is missing. Keep a block account as a reserve server that is used only for missing articles.
3. Overlapping downloads and post-processing. The next queued job can use spare connections while the current job is still downloading, being unpacked or being sorted.
4. Resume with Direct Write. Parts are written at their offsets and checked when a download resumes. Missing or damaged parts are fetched again.
5. Add downloads from a phone. Use the web interface to paste an NZBlnk, upload an NZB file, or manage the queue. The optional iPhone shortcut accepts links and files from the share sheet.
6. Add NZB files, NZBlnk links or direct HTTPS NZB links from the main window. Import also works through drag and drop, the clipboard or an optional watched folder, depending on the input.
7. Search providers and optional direct Usenet search, with a configurable search order. Paste an NZBlnk or copied Usenet post details.
8. Automatic categorization for TV, movies and games, with custom rules and folders. Rename or remove built-in and custom categories, and choose a category when a title is ambiguous.
9. Download queue and history with priorities, pause and resume, current speed, and estimates for remaining size and time. You can limit the speed, also on a daily schedule, and download jobs again from the history.
10. Archive extraction with 7-Zip or optional UnRAR. Turn on Direct Unpack with UnRAR to extract recognized multipart RAR archives as their parts arrive. The app renames and sorts recognized movies and TV episodes. Direct Unpack can put more load on your Mac because downloading and unpacking run at the same time.

[More features and settings](FEATURES.md)

## Requirements and installation

- An Apple Silicon Mac with macOS 26 or later.
- Access to at least one Usenet server that supports NNTP over TLS.

Open the DMG and drag the app into Applications, or extract the ZIP and move the app there. The app is ad hoc signed and has no Apple notarization.

### Gatekeeper when opening NZBPort Downloader for the first time

Only approve a build downloaded from the official [NZBPort Downloader GitHub Releases](https://github.com/Schrotty74/NZBPort-Downloader/releases), and only if you trust it.

1. After moving the app to Applications, try to open `NZBPort Downloader.app` normally once so macOS registers the blocked launch.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** for NZBPort Downloader.
4. Confirm with **Open** and authenticate if macOS asks you to.

**Open Anyway** is available only for a limited time after the blocked launch attempt. If it is missing, try opening the app again and return to these settings. This creates an exception for NZBPort Downloader. Gatekeeper stays enabled system-wide.

See [Apple’s instructions for opening apps safely](https://support.apple.com/en-us/102445).

## Build from source

Check out the tag for the version you want to build. Use Xcode with the macOS 27 SDK or newer and select it as the active developer directory. Run this from the checkout:

```sh
zsh Scripts/build.sh
```

The script downloads and verifies the pinned 7-Zip, UnRAR and PAR2 helpers. It also downloads a checksum-verified Go toolchain into `Build/Go` to compile the NNTP direct search helper. The ad hoc signed app is written to `Build/NZBPort Downloader.app` and includes the helper. Run `swift test` from the checkout to run the Swift package tests.

[Security](SECURITY.md)

## License

[GNU General Public License v3.0](../LICENSE)

## Repo activity

![Repository activity on GitHub](https://repobeats.axiom.co/api/embed/81ef4060e545776fd02b26948f9b26c1052c0c8a.svg)
