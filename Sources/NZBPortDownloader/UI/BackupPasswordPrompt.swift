import AppKit

/// Modal password dialogs for protected backups. Both return nil when cancelled.
/// Plain AppKit controls, because SwiftUI buttons did not react inside the modal alert.
@MainActor
enum BackupPasswordPrompt {
    static func newPassword() -> String? {
        let fields = NewPasswordFields()
        while true {
            guard run(title: L("Sicherung mit Passwort schützen"),
                      message: L("Ohne dieses Passwort lässt sich die Sicherung nicht wiederherstellen."),
                      confirm: L("Weiter"), view: fields.view, focus: fields.visibleFields.0) else { return nil }
            let (password, repeated) = fields.values
            if password.count >= BackupEncryption.minimumPasswordLength, password == repeated { return password }
            let alert = NSAlert()
            alert.messageText = password == repeated
                ? L("Das Passwort braucht mindestens 12 Zeichen.")
                : L("Die Passwörter stimmen nicht überein.")
            alert.runModal()
        }
    }

    static func existingPassword() -> String? {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = L("Passwort")
        guard run(title: L("Geschützte Sicherung"), message: L("Gib das Passwort dieser Sicherung ein."),
                  confirm: L("Öffnen"), view: field, focus: field) else { return nil }
        return field.stringValue
    }

    private static func run(title: String, message: String, confirm: String, view: NSView, focus: NSView) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = view
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: L("Abbrechen"))
        alert.window.initialFirstResponder = focus
        return alert.runModal() == .alertFirstButtonReturn
    }

    @MainActor
    final class NewPasswordFields: NSObject {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 132))
        let generateButton = NSButton(title: L("Passwort erzeugen und kopieren"), target: nil, action: nil)
        private let secure = (NSSecureTextField(), NSSecureTextField())
        private let plain = (NSTextField(), NSTextField())
        private let note = NSTextField(wrappingLabelWithString: "")
        private let pasteboard: NSPasteboard

        init(pasteboard: NSPasteboard = .general) {
            self.pasteboard = pasteboard
            super.init()
            let frames = [NSRect(x: 0, y: 108, width: 300, height: 24), NSRect(x: 0, y: 76, width: 300, height: 24)]
            for (index, pair) in [(secure.0, plain.0), (secure.1, plain.1)].enumerated() {
                let title = index == 0 ? L("Passwort") : L("Passwort wiederholen")
                for field in [pair.0 as NSTextField, pair.1] {
                    field.frame = frames[index]
                    field.placeholderString = title
                    field.setAccessibilityLabel(title)
                    view.addSubview(field)
                }
                pair.1.isHidden = true
                pair.1.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            }
            generateButton.target = self
            generateButton.action = #selector(generate)
            generateButton.frame = NSRect(x: 0, y: 40, width: 300, height: 28)
            note.frame = NSRect(x: 0, y: 0, width: 300, height: 34)
            note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            note.textColor = .secondaryLabelColor
            view.addSubview(generateButton)
            view.addSubview(note)
        }

        var visibleFields: (NSTextField, NSTextField) { plain.0.isHidden ? (secure.0, secure.1) : plain }
        var values: (String, String) { (visibleFields.0.stringValue, visibleFields.1.stringValue) }

        /// Shown in clear text so it can be checked against the password manager entry.
        @objc private func generate() {
            let password = BackupEncryption.generatePassword()
            for field in [plain.0, plain.1] { field.stringValue = password; field.isHidden = false }
            for field in [secure.0, secure.1] { field.isHidden = true }
            BackupEncryption.copy(password, to: pasteboard)
            note.stringValue = L("In die Zwischenablage kopiert. Speichere es jetzt, etwa in der Passwörter-App.")
        }
    }
}
