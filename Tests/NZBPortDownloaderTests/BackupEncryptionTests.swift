import AppKit
import Foundation
import Testing
@testable import NZBPortDownloader

@MainActor @Test func protectedBackupNeedsTheExactPasswordAndUnchangedData() throws {
    let plain = try DownloaderSettingsBackup.standard().encoded()
    let password = BackupEncryption.generatePassword()
    let sealed = try BackupEncryption.encrypt(plain, password: password)
    #expect(BackupEncryption.isEncrypted(sealed))
    #expect(!BackupEncryption.isEncrypted(plain))
    #expect(sealed.range(of: Data("usenet".utf8)) == nil)
    #expect(try BackupEncryption.decrypt(sealed, password: password) == plain)
    #expect(throws: (any Error).self) { try BackupEncryption.decrypt(sealed, password: password + "x") }
    var damaged = try #require(JSONSerialization.jsonObject(with: sealed) as? [String: Any])
    var bytes = try #require(Data(base64Encoded: damaged["sealed"] as? String ?? ""))
    bytes[bytes.count - 1] ^= 1
    damaged["sealed"] = bytes.base64EncodedString()
    let tampered = try JSONSerialization.data(withJSONObject: damaged)
    #expect(throws: (any Error).self) { try BackupEncryption.decrypt(tampered, password: password) }
}

@MainActor @Test func generatedPasswordIsStrongAndCopiedConcealed() {
    let first = BackupEncryption.generatePassword()
    #expect(first != BackupEncryption.generatePassword())
    #expect(first.count == 20)
    #expect(first.wholeMatch(of: /[a-zA-Z2-9]{6}-[a-zA-Z2-9]{6}-[a-zA-Z2-9]{6}/) != nil)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    BackupEncryption.copy(first, to: pasteboard)
    #expect(pasteboard.string(forType: .string) == first)
    #expect(pasteboard.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
}

@MainActor @Test func generateButtonFillsBothFieldsAndCopies() {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let fields = BackupPasswordPrompt.NewPasswordFields(pasteboard: pasteboard)
    fields.generateButton.performClick(nil)
    let (password, repeated) = fields.values
    #expect(password.count == 20)
    #expect(repeated == password)
    #expect(pasteboard.string(forType: .string) == password)
}
