import AppKit
import Observation
import DownloaderCore
import UniformTypeIdentifiers
import SwiftUI

/// Portable JSON copy of the standalone downloader's preferences. Folder paths are
/// recorded for reference; sandbox bookmarks are intentionally never exported.
struct DownloaderSettingsBackup: Codable, Sendable {
    static let formatName = "NZBPort Downloader Settings"
    static let schemaVersion = 1
    static let maximumBytes = 1_048_576

    var format = Self.formatName
    var version = Self.schemaVersion
    var usenet: UsenetSettings
    var language: AppLanguage
    var appearance: AppAppearance
    var backgroundStyle: BackgroundStyle
    /// Missing in older backups, which then keep the current value.
    var backgroundTransparency: Double?
    var colorTheme: ColorTheme
    var launchAtLogin: Bool
    var completionNotifications: Bool
    var includePrereleases: Bool
    var showsTooltips: Bool?
    var watchedFolderPath: String?
    var mobileAccess: MobileDownloadsAccess.Configuration?

    init(settings: UsenetSettings, defaults: UserDefaults = .standard,
         launchAtLogin: Bool, watchedFolderPath: String?, mobileAccess: MobileDownloadsAccess.Configuration? = nil) {
        var exportableSettings = settings
        exportableSettings.queuePaused = false
        exportableSettings.resumeAfterQueuePause = nil
        usenet = exportableSettings
        language = AppLanguage(rawValue: defaults.string(forKey: Localization.preferenceKey) ?? "") ?? .system
        appearance = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        backgroundStyle = BackgroundStyle(rawValue: defaults.string(forKey: "backgroundStyle") ?? "") ?? .system
        backgroundTransparency = AppearanceSettings.transparency(in: defaults)
        colorTheme = ColorTheme(rawValue: defaults.string(forKey: "colorTheme") ?? "") ?? .standard
        self.launchAtLogin = launchAtLogin
        completionNotifications = defaults.bool(forKey: "downloaderCompletionNotificationsEnabled")
        includePrereleases = defaults.bool(forKey: "downloaderIncludePrereleases")
        showsTooltips = AppTooltips.isEnabled(in: defaults)
        self.watchedFolderPath = watchedFolderPath.flatMap { Self.validFolderPath($0) ? $0 : nil }
        self.mobileAccess = mobileAccess
    }

    private init(usenet: UsenetSettings, language: AppLanguage, appearance: AppAppearance,
                 backgroundStyle: BackgroundStyle, backgroundTransparency: Double, colorTheme: ColorTheme, launchAtLogin: Bool,
                 completionNotifications: Bool, includePrereleases: Bool, showsTooltips: Bool, watchedFolderPath: String?,
                 mobileAccess: MobileDownloadsAccess.Configuration? = nil) {
        self.usenet = usenet
        self.language = language
        self.appearance = appearance
        self.backgroundStyle = backgroundStyle
        self.backgroundTransparency = backgroundTransparency
        self.colorTheme = colorTheme
        self.launchAtLogin = launchAtLogin
        self.completionNotifications = completionNotifications
        self.includePrereleases = includePrereleases
        self.showsTooltips = showsTooltips
        self.watchedFolderPath = watchedFolderPath
        self.mobileAccess = mobileAccess
    }

    static func read(from url: URL) throws -> Self { try decode(data(from: url)) }

    static func data(from url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        // Encryption grows the file by about a third; decode() still limits the plain settings.
        guard values.isRegularFile == true, let size = values.fileSize, size <= maximumBytes * 2 else {
            throw invalidBackup
        }
        return try Data(contentsOf: url, options: [.mappedIfSafe])
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes, var backup = try? JSONDecoder().decode(Self.self, from: data),
              backup.format == formatName, backup.version == schemaVersion,
              backup.watchedFolderPath.map(validFolderPath) ?? true,
              backup.mobileAccess?.isValid != false,
              valid(settings: backup.usenet) else { throw invalidBackup }
        // These fields point at transient queue activity and may reference a job
        // that is absent on this Mac; do not restore them from portable settings.
        backup.usenet.queuePaused = false
        backup.usenet.resumeAfterQueuePause = nil
        return backup
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Applies app-owned preference values. The caller applies `usenet` through
    /// DirectDownloadsModel and `launchAtLogin` through SMAppService.
    func writePreferences(to defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: Localization.preferenceKey)
        defaults.set(appearance.rawValue, forKey: "appearance")
        defaults.set(backgroundStyle.rawValue, forKey: "backgroundStyle")
        if let backgroundTransparency { defaults.set(backgroundTransparency, forKey: AppearanceSettings.transparencyKey) }
        defaults.set(colorTheme.rawValue, forKey: "colorTheme")
        defaults.set(completionNotifications, forKey: "downloaderCompletionNotificationsEnabled")
        defaults.set(includePrereleases, forKey: "downloaderIncludePrereleases")
        if let showsTooltips { defaults.set(showsTooltips, forKey: AppTooltips.preferenceKey) }
        if let watchedFolderPath {
            defaults.set(watchedFolderPath, forKey: Self.pendingWatchedFolderPathPreference)
        } else {
            defaults.removeObject(forKey: Self.pendingWatchedFolderPathPreference)
        }
    }

    func preview(encrypted: Bool) -> String {
        let enabled = usenet.servers.filter(\.enabled).count
        let indexers = usenet.indexers.preferences.order.count
        let on = L("ein"), off = L("aus")
        var lines = [L("\(enabled) aktive Usenet-Server"), L("\(indexers) Suchdienste in der gespeicherten Reihenfolge"),
                     L("\(usenet.rssFeeds.count) RSS-Abos"),
                     L("Kategorien, Zielordner und Erkennungseinstellungen"), L("Darstellung und Sprache"),
                     L("Autostart: \(launchAtLogin ? on : off)"),
                     L("Abschlussmitteilungen: \(completionNotifications ? on : off)"),
                     L("Vorabversionen: \(includePrereleases ? on : off)")]
        if let watchedFolderPath { lines.append(L("Überwachter Ordner: \(watchedFolderPath) (muss nach Import erneut freigegeben werden)")) }
        if let mobileAccess {
            lines.append(L("Handy-Zugriff: \(mobileAccess.enabled ? on : off) (Port \(String(mobileAccess.port)))"))
        }
        lines.append(encrypted ? L("Die Datei ist mit einem Passwort verschlüsselt.") : L("Die JSON-Datei enthält Zugangsdaten im Klartext."))
        return lines.joined(separator: "\n")
    }

    @MainActor static func standard() -> Self {
        Self(usenet: UsenetSettings(), language: .system, appearance: .system, backgroundStyle: .system,
             backgroundTransparency: AppearanceSettings.defaultTransparency, colorTheme: .standard, launchAtLogin: false, completionNotifications: false,
             includePrereleases: false, showsTooltips: true, watchedFolderPath: nil,
             mobileAccess: .init(enabled: false, port: MobileDownloadsAccess.defaultPort, accessCode: ""))
    }

    private static func validFolderPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0")
    }

    private static let pendingWatchedFolderPathPreference = "pendingWatchedDownloadFolderPath"

    private static func valid(settings: UsenetSettings) -> Bool {
        guard settings.extensionFilter.isValid, settings.sorting.isValid, validLocalFileURL(settings.destination),
              settings.categoryFolders.values.allSatisfy(validLocalFileURL),
              Set(settings.servers.map(\.id)).count == settings.servers.count,
              Set(settings.rssFeeds.map(\.id)).count == settings.rssFeeds.count,
              settings.servers.allSatisfy({ (1...15).contains($0.connections) && (try? $0.connection()) != nil }) else {
            return false
        }

        let builtInIDs = Set(DirectCategory.builtIn.map(\.id))
        let standard = settings.standardCategories
        let custom = settings.customCategories
        let categoryIDs = Set(settings.categories.map(\.id))
        guard categoryIDs.count == settings.categories.count,
              standard.allSatisfy({ builtInIDs.contains($0.id) && DirectCategory.validName($0.name) }),
              custom.allSatisfy({ UUID(uuidString: $0.id) != nil && DirectCategory.validName($0.name) }) else { return false }
        guard settings.categoryFolders.keys.allSatisfy(categoryIDs.contains),
              settings.hiddenCategories.allSatisfy(categoryIDs.contains),
              Set(settings.categoryFavorites).count == settings.categoryFavorites.count,
              settings.categoryFavorites.allSatisfy(categoryIDs.contains),
              settings.categoryMappings.allSatisfy({
                  CategoryRecognition.Kind(rawValue: $0.key) != nil && categoryIDs.contains($0.value)
              }),
              Set(settings.categoryRules.map(\.id)).count == settings.categoryRules.count,
              settings.categoryRules.allSatisfy({ rule in
                  rule.pattern.count <= 512 && (rule.category.map(categoryIDs.contains) ?? true)
              }) else { return false }
        return true
    }

    private static func validLocalFileURL(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host?.isEmpty == true) && url.path.hasPrefix("/")
    }

    private static var invalidBackup: NSError {
        NSError(domain: "NZBPortDownloader.SettingsBackup", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Die Einstellungsdatei ist ungültig oder nicht unterstützt."])
    }
}

/// File-panel and confirmation handling kept separate from app/model ownership.
/// Import/reset callbacks run only after the user confirms the preview.
@MainActor @Observable
final class DownloaderSettingsBackupController {
    var errorMessage: String?

    func export(_ backup: DownloaderSettingsBackup, protected: Bool = false) {
        errorMessage = nil
        var password: String?
        if protected {
            guard let chosen = BackupPasswordPrompt.newPassword() else { return }
            password = chosen
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "NZBPort-Downloader-Einstellungen.json"
        panel.message = password == nil
            ? L("Die Sicherung enthält Zugangsdaten im Klartext. Bewahre die Datei sicher auf.")
            : L("Die Sicherung wird mit deinem Passwort verschlüsselt.")
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                var data = try backup.encoded()
                if let password { data = try BackupEncryption.encrypt(data, password: password) }
                try data.write(to: url, options: .atomic)
            } catch { self?.errorMessage = error.localizedDescription }
        }
    }

    func importSettings(onConfirm: @escaping (DownloaderSettingsBackup) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                self?.errorMessage = nil
                var data = try DownloaderSettingsBackup.data(from: url)
                let encrypted = BackupEncryption.isEncrypted(data)
                if encrypted {
                    guard let password = BackupPasswordPrompt.existingPassword() else { return }
                    data = try BackupEncryption.decrypt(data, password: password)
                }
                let backup = try DownloaderSettingsBackup.decode(data)
                let alert = NSAlert()
                alert.messageText = L("Einstellungen importieren?")
                alert.informativeText = backup.preview(encrypted: encrypted)
                alert.addButton(withTitle: L("Importieren"))
                alert.addButton(withTitle: L("Abbrechen"))
                if alert.runModal() == .alertFirstButtonReturn { onConfirm(backup) }
            } catch { self?.errorMessage = error.localizedDescription }
        }
    }

    static func confirmReset(full: Bool = false, onConfirm: () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = full ? .critical : .warning
        if full {
            alert.messageText = L("App vollständig zurücksetzen?")
            alert.informativeText = L("Alle App-Einstellungen, gespeicherten Zugangsdaten, die Warteschlange, der Verlauf und der Cache werden gelöscht. Fertige Downloads bleiben erhalten. Exportiere vorher bei Bedarf eine Einstellungssicherung. Die Sicherung enthält die Konfiguration. Warteschlange, Verlauf und Cache lassen sich daraus nicht wiederherstellen.")
        } else {
            alert.messageText = L("Nur Konfiguration zurücksetzen?")
            alert.informativeText = L("Gespeicherte Zugangsdaten und der Handy-Zugangscode werden gelöscht. Die App startet die Einrichtung mit Standardwerten. Warteschlange, Verlauf und Dateien bleiben erhalten.")
        }
        let reset = alert.addButton(withTitle: full ? L("Ja, vollständig zurücksetzen") : L("Zurücksetzen"))
        reset.hasDestructiveAction = true
        reset.keyEquivalent = ""
        alert.addButton(withTitle: L("Abbrechen")).keyEquivalent = "\r"
        if alert.runModal() == .alertFirstButtonReturn { onConfirm() }
    }
}

struct SettingsResetButtons: View {
    let canReset: Bool
    let onReset: () -> Void
    let onFullReset: () -> Void

    var body: some View {
        Group {
            relayDestructiveButton {
                DownloaderSettingsBackupController.confirmReset(onConfirm: onReset)
            } label: {
                Text(L("Nur Konfiguration zurücksetzen …"))
            }
            .appTooltip(L("Nur Konfiguration zurücksetzen …"))
            relayDestructiveButton {
                DownloaderSettingsBackupController.confirmReset(full: true, onConfirm: onFullReset)
            } label: {
                Text(L("App vollständig zurücksetzen …"))
            }
            .appTooltip(L("App vollständig zurücksetzen …"))
        }
        .disabled(!canReset)
    }
}

struct DownloaderSettingsBackupView: View {
    let settings: UsenetSettings
    let launchAtLogin: Bool
    let watchedFolderPath: String?
    let mobileAccess: MobileDownloadsAccess
    let canReset: Bool
    let onApply: (DownloaderSettingsBackup) -> Void
    let onReset: () -> Void
    let onFullReset: () -> Void
    @State private var controller = DownloaderSettingsBackupController()
    @State private var protectsBackup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(L("Mit Passwort sichern"), isOn: $protectsBackup)
                .appTooltip(L("Verschlüsselt die exportierte Datei mit einem Passwort."))
            Button(L("Einstellungen exportieren …")) {
                controller.export(DownloaderSettingsBackup(settings: settings, launchAtLogin: launchAtLogin,
                                                            watchedFolderPath: watchedFolderPath,
                                                            mobileAccess: mobileAccess.configuration),
                                  protected: protectsBackup)
            }
            .appTooltip(L("Einstellungen exportieren …"))
            Button(L("Einstellungen importieren …")) {
                controller.importSettings(onConfirm: onApply)
            }
            .appTooltip(L("Einstellungen importieren …"))
            SettingsResetButtons(canReset: canReset, onReset: onReset, onFullReset: onFullReset)
            if let error = controller.errorMessage {
                Text(error).foregroundStyle(.red)
            }
        }
        .buttonStyle(.bordered)
    }
}
