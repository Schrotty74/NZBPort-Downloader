import AppKit
import SwiftUI

struct MobileDownloadsSettingsView: View {
    let access: MobileDownloadsAccess
    let downloads: DirectDownloadsModel
    @State private var showsCode = false
    @State private var copied: String?
    @State private var portDraft = ""
    @State private var portError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(L("Handy-Zugriff im Heimnetz erlauben"), isOn: Binding(
                get: { access.enabled },
                set: setAccess
            ))
            .appTooltip(L("Handy-Zugriff im Heimnetz erlauben"))
            if let error = access.error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else if access.enabled && !access.ready {
                ProgressView(L("Handy-Zugriff wird gestartet …"))
            }
            if !access.enabled {
                HStack {
                    TextField(L("Port im Heimnetz"), text: $portDraft)
                        .frame(maxWidth: 180)
                    Spacer()
                }
                if portError { Text(L("Gib einen Port von 1024 bis 65535 ein.")).foregroundStyle(.secondary) }
            }
            if access.ready {
                GroupBox(L("Weboberfläche")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if access.addresses.isEmpty {
                            Text(L("Verbinde den Mac mit deinem Heimnetz und öffne diese Einstellungen erneut."))
                        }
                        ForEach(access.addresses, id: \.self) { address in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(address.interfaceName).font(.caption).foregroundStyle(.secondary)
                                    Text(address.url).monospaced().textSelection(.enabled)
                                }
                                Spacer()
                                Button(L("Adresse kopieren")) { copy(address.url, feedback: L("Adresse kopiert.")) }
                                    .appTooltip(L("Adresse kopieren") + ", " + address.interfaceName)
                                    .accessibilityLabel(L("Adresse kopieren") + ", " + address.interfaceName)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox(L("Kurzbefehl fürs iPhone")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Öffne die Adresse oben in Safari auf dem iPhone und tippe auf „Kurzbefehl laden“. Öffne die geladene Datei in Kurzbefehle und füge sie hinzu."))
                        Text(L("Gib beim Hinzufügen des Kurzbefehls die Mac-Adresse und den Zugangscode einmal ein. Danach kannst du NZB-Dateien oder NZBlnk-Links über „Teilen“ an den Downloader senden."))
                        if let releases = URL(string: "https://github.com/Schrotty74/NZBPort-Downloader/releases") {
                            Link(L("GitHub-Releases öffnen"), destination: releases)
                                .appTooltip(L("GitHub-Releases öffnen"))
                        }
                        HStack {
                            Button(showsCode ? L("Zugangscode ausblenden") : L("Zugangscode anzeigen")) {
                                showsCode.toggle()
                            }
                            .appTooltip(showsCode ? L("Zugangscode ausblenden") : L("Zugangscode anzeigen"))
                            Button(L("Zugangscode kopieren")) { copy(access.code, feedback: L("Zugangscode kopiert.")) }
                                .appTooltip(L("Zugangscode kopieren"))
                        }
                        if showsCode { Text(access.code).monospaced().textSelection(.enabled) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let copied { Text(copied).foregroundStyle(.secondary) }
            } else if !access.enabled {
                Text(L("Aktiviere den Handy-Zugriff, um Downloads vom iPhone hinzuzufügen und zu steuern."))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            portDraft = String(access.port)
            access.refreshAddresses()
        }
        .onChange(of: access.enabled) {
            if !access.enabled { showsCode = false; copied = nil }
        }
    }

    private func setAccess(_ enabled: Bool) {
        let port = UInt16(portDraft.trimmingCharacters(in: .whitespaces))
        if enabled, port.map({ $0 >= 1024 }) != true {
            portError = true
            return
        }
        portError = false
        access.setEnabled(enabled, port: port, downloads: downloads)
    }

    private func copy(_ value: String, feedback: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = feedback
    }
}
