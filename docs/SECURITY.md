# Security

NZBPort Downloader is in public beta. Report issues against the latest published beta.

## Reporting vulnerabilities

If GitHub offers private vulnerability reporting, use it. Otherwise, open an issue to request a private reporting channel. Keep technical vulnerability details, API keys, passwords, private server addresses, personal NZBlnk links, settings backups, and screenshots containing credentials out of public issues.

## Settings and network access

The app connects directly to configured Usenet servers over NNTP with TLS. It stores server credentials and configured search credentials in local app preferences without encryption. JSON settings exports can include those credentials in plain text. Treat them as private files.

Enabled search providers receive the identifier or title needed for the search. Configured providers that require authentication receive their own credentials. Easynews receives its account details over HTTPS.

Release packages contain the app and its bundled resources. User preferences and backups stay local. The beta is ad hoc signed and has no Apple notarization. See the [installation and Gatekeeper notes](README.md#requirements-and-installation).
