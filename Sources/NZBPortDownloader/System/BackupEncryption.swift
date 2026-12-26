import AppKit
import CommonCrypto
import CryptoKit

/// Optional password protection for settings backups: PBKDF2-SHA256 derives an AES-256-GCM key.
/// The password is never stored; without it a protected backup cannot be read.
enum BackupEncryption {
    static let format = "NZBPort Downloader Encrypted Settings"
    static let minimumPasswordLength = 12
    static let rounds = 600_000

    private struct Envelope: Codable {
        var format: String
        var version: Int
        var rounds: Int
        var salt: Data
        var sealed: Data
    }

    static func isEncrypted(_ data: Data) -> Bool {
        (try? JSONDecoder().decode(Envelope.self, from: data))?.format == format
    }

    static func encrypt(_ plain: Data, password: String) throws -> Data {
        var random = SystemRandomNumberGenerator()
        let salt = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
        let sealed = try AES.GCM.seal(plain, using: key(password, salt: salt, rounds: rounds))
        guard let combined = sealed.combined else { throw failure }
        return try JSONEncoder().encode(Envelope(format: format, version: 1, rounds: rounds, salt: salt, sealed: combined))
    }

    static func decrypt(_ data: Data, password: String) throws -> Data {
        // The round count comes from the file, so it is bounded to keep a crafted file from hanging the app.
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.format == format,
              envelope.version == 1, (rounds...5_000_000).contains(envelope.rounds), envelope.salt.count == 16,
              let box = try? AES.GCM.SealedBox(combined: envelope.sealed),
              let plain = try? AES.GCM.open(box, using: key(password, salt: envelope.salt, rounds: envelope.rounds))
        else { throw failure }
        return plain
    }

    private static func key(_ password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let normalized = password.precomposedStringWithCanonicalMapping
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), normalized, normalized.utf8.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &derived, derived.count)
        }
        guard status == kCCSuccess else { throw failure }
        return SymmetricKey(data: derived)
    }

    /// Three groups like the Passwords app, without look-alike characters; about 100 bits.
    static func generatePassword() -> String {
        let characters = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var random = SystemRandomNumberGenerator()
        while true {
            let password = (0..<3).map { _ in
                String((0..<6).map { _ in characters.randomElement(using: &random)! })
            }.joined(separator: "-")
            if password.contains(where: \.isUppercase), password.contains(where: \.isLowercase),
               password.contains(where: \.isNumber) { return password }
        }
    }

    /// Marked as concealed so clipboard managers that honor the convention do not keep it.
    @MainActor static func copy(_ password: String, to pasteboard: NSPasteboard = .general) {
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealed], owner: nil)
        pasteboard.setString(password, forType: .string)
        pasteboard.setString("", forType: concealed)
    }

    private static var failure: NSError {
        NSError(domain: "NZBPortDownloader.SettingsBackup", code: 2, userInfo: [
            NSLocalizedDescriptionKey: L("Das Passwort ist falsch oder die Datei wurde verändert.")
        ])
    }
}
