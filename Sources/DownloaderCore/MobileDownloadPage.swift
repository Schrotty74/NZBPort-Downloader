import Foundation

public enum MobileDownloadPage {
    public static let data: Data? = Localization.packageResourceURL("MobileDownloads", extension: "html")
        .flatMap { try? Data(contentsOf: $0) }

    public static let shortcut: Data? = Localization.packageResourceURL("MobileImport", extension: "shortcut")
        .flatMap { try? Data(contentsOf: $0) }

    public static let icon: Data? = Localization.packageResourceURL("MobileSiteIcon", extension: "png")
        .flatMap { try? Data(contentsOf: $0) }

    public static let favicon: Data? = Localization.packageResourceURL("MobileSiteIcon", extension: "ico")
        .flatMap { try? Data(contentsOf: $0) }
}
