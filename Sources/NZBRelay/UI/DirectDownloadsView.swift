import SwiftUI
import RelayCore

struct DirectDownloadsView: View {
    @Bindable var model: DirectDownloadsModel
    @State private var showsServer = false
    @State private var editing: UsenetServerProfile?
    @State private var removing: UsenetServerProfile?
    @State private var removingDownload: DirectDownloadJob?

    var body: some View {
        let pendingJobs = model.jobs.filter { $0.state != .finished }
        VStack(alignment: .leading, spacing: RelayTheme.sectionSpacing) {
            HStack {
                Text(L("Direktdownloads")).font(RelayTheme.pageTitleFont)
                Spacer()
                Button(L("NZB-Dateien öffnen …"), systemImage: "doc.badge.plus") { model.chooseFiles() }
                    .relayPrimaryAction()
                    .disabled(!model.canUseQueue)
            }

            DisclosureGroup(L("Usenet-Server"), isExpanded: $showsServer) {
                serverList.padding(.top, 8)
            }

            if model.settings.queuePaused || !pendingJobs.isEmpty {
                HStack {
                    Button(model.settings.queuePaused ? L("Warteschlange fortsetzen") : L("Warteschlange pausieren"),
                           systemImage: model.settings.queuePaused ? "play" : "pause") {
                        model.setQueuePaused(!model.settings.queuePaused)
                    }
                    Button(L("Alle fortsetzen"), systemImage: "play") { model.resumeAllDownloads() }
                        .disabled(!model.hasPausedDownloads || model.removingJob != nil)
                    Spacer()
                    if let remaining = model.estimatedRemainingBytes {
                        Text(ByteCountFormatter.string(fromByteCount: remaining, countStyle: .decimal) + " " + L("übrig"))
                    }
                    if let seconds = model.estimatedRemainingSeconds {
                        Text(L("≈ \(Int((seconds / 60).rounded(.up))) Min."))
                    }
                }
                .font(.caption)
            }

            if pendingJobs.isEmpty {
                Text(L("Öffne eine NZB-Datei, um sie der Warteschlange hinzuzufügen."))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(pendingJobs) { job in
                        if job.id != pendingJobs.first?.id { Divider() }
                        jobRow(job).padding(.vertical, 8)
                    }
                }
            }
        }
        .onAppear { if !model.hasServer { showsServer = true } }
        .sheet(item: $editing) { server in
            UsenetServerEditor(server: server, model: model)
        }
        .confirmationDialog(L("Usenet-Server entfernen?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { server in
            Button(L("Entfernen"), role: .destructive) { model.removeServer(server.id) }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: { server in
            Text(server.title)
        }
        .alert(L("Download entfernen?"), isPresented: Binding(
            get: { removingDownload != nil }, set: { if !$0 { removingDownload = nil } }
        ), presenting: removingDownload) { job in
            Button(L("Entfernen"), role: .destructive) { Task { await model.removeDownload(job.id) } }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: { _ in
            Text(L("Der Auftrag und seine temporären Dateien werden gelöscht."))
        }
    }

    private var serverList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.settings.servers.isEmpty {
                Text(L("Aktive Server laden parallel. Fehlende Teile werden bei den übrigen Servern gesucht."))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.settings.servers) { server in
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { model.settings.servers.first { $0.id == server.id }?.enabled ?? false },
                            set: { model.setEnabled($0, for: server.id) }
                        )) {
                            VStack(alignment: .leading) {
                                Text(server.title).lineLimit(1)
                                if server.title != server.host {
                                    Text(server.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        Spacer()
                        Text(L("\(server.connections) Verb.")).font(.caption).foregroundStyle(.secondary)
                        Button(L("Bearbeiten")) { editing = server }
                        Button(L("Nach oben"), systemImage: "arrow.up") { model.moveServer(server.id, by: -1) }
                            .labelStyle(.iconOnly)
                            .disabled(server.id == model.settings.servers.first?.id)
                        Button(L("Nach unten"), systemImage: "arrow.down") { model.moveServer(server.id, by: 1) }
                            .labelStyle(.iconOnly)
                            .disabled(server.id == model.settings.servers.last?.id)
                        Button(L("Entfernen"), systemImage: "minus.circle") { removing = server }
                            .labelStyle(.iconOnly)
                    }
                    .controlSize(.small)
                }
            }
            Button(L("Server hinzufügen …"), systemImage: "plus") { editing = UsenetServerProfile() }
            Divider()
            HStack {
                Text(model.settings.destination.path(percentEncoded: false))
                    .truncationMode(.middle).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button(L("Zielordner wählen …")) { model.chooseDestination() }
            }
        }
    }

    private func jobRow(_ job: DirectDownloadJob) -> some View {
        let category = job.category.flatMap(CategoryRecognition.Kind.init(rawValue:))
        let destination = category?.title ?? job.categoryName ?? L("Standardordner")
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.title).font(.headline).lineLimit(2)
                    HStack(spacing: 8) {
                        Menu {
                            if job.usesExactDestination == true {
                                Text(job.destination.path)
                                Divider()
                            }
                            ForEach(model.settings.visibleCategories) { option in
                                Button { model.changeDestination(of: job.id, to: option) } label: {
                                    if job.category == option.id, job.usesExactDestination != true {
                                        Label(option.title, systemImage: "checkmark")
                                    } else {
                                        Text(option.title)
                                    }
                                }
                            }
                            Divider()
                            Button(L("Zielordner wählen …")) { model.chooseDestination(for: job) }
                        } label: {
                            Label(destination, systemImage: "folder")
                                .fontWeight(.semibold)
                                .lineLimit(1)
                        }
                        .menuStyle(.borderlessButton)
                        .help(L("Ziel ändern") + " · " + job.destination.path)
                        .disabled(model.transfers[job.id] != nil || model.removingJob == job.id)
                        Text("·").accessibilityHidden(true)
                        Text(model.status(for: job)).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
                Spacer()
                if let transfer = model.transfers[job.id] {
                    Button(L("Pausieren")) { model.pause(job.id) }
                        .disabled(transfer.isPausing || model.removingJob == job.id)
                } else if job.state == .queued && job.startsAutomatically == true {
                    Button(L("Pausieren")) { model.pauseScheduledDownload(job.id) }
                        .disabled(model.removingJob == job.id)
                } else {
                    Button(job.state == .queued ? L("Starten") : L("Fortsetzen")) { model.requestStart(job.id) }
                        .disabled(model.removingJob != nil)
                }
                Button(role: .destructive) { removingDownload = job } label: {
                    Label(L("Download entfernen"), systemImage: "minus.circle")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Color.red)
                }
                .tint(.red)
                .help(L("Download entfernen"))
                .disabled(model.removingJob != nil)
            }
            if let transfer = model.transfers[job.id] {
                if transfer.totalSegments > 0 && transfer.processingPhase == nil {
                    ProgressView(value: Double(transfer.presentSegments), total: Double(transfer.totalSegments))
                } else {
                    ProgressView()
                }
            }
            if let error = job.error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Menu(L("Priorität")) {
                Picker(L("Priorität"), selection: Binding(
                    get: { model.jobs.first { $0.id == job.id }?.effectivePriority ?? .normal },
                    set: { model.setPriority($0, for: job.id) }
                )) {
                    ForEach(DirectDownloadJob.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Button(L("NZB speichern …")) { model.saveNZB(for: job) }
        }
    }
}


private struct UsenetServerEditor: View {
    @State var server: UsenetServerProfile
    let model: DirectDownloadsModel
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Usenet-Server")).font(.headline)
            TextField(L("Name (optional)"), text: $server.name)
            HStack {
                TextField(L("NNTP-Server"), text: $server.host)
                TextField(L("TLS-Port"), text: $server.port).frame(width: 76)
            }
            Stepper(L("Verbindungen: \(server.connections)"), value: $server.connections, in: 1...15)
            TextField(L("Benutzername"), text: $server.username)
            SecureField(L("Passwort"), text: $server.password)
            Text(L("Die Zugangsdaten werden lokal und unverschlüsselt gespeichert."))
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(L("Abbrechen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Speichern")) {
                    if model.saveServer(server) { dismiss() }
                    else { error = model.notice?.text }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(server.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 410)
    }
}
