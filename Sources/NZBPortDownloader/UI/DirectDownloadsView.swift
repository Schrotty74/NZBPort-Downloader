import SwiftUI
import DownloaderCore

struct DirectDownloadsView: View {
    @Bindable var model: DirectDownloadsModel
    let userGuideURL: URL
    let openFileList: (DirectDownloadJob) -> Void
    @Environment(\.colorTheme) private var colorTheme
    @State private var linkDraft = ""
    @State private var showsServer = false
    @State private var serverReorder = RowReorder<UUID>()
    @State private var jobReorder = RowReorder<UUID>()
    @State private var fitsOneLineRows = false
    @State private var editing: UsenetServerProfile?
    @State private var removing: UsenetServerProfile?
    @State private var removingDownload: DirectDownloadJob?
    @State private var renamingDownload: DirectDownloadJob?
    @State private var downloadName = ""
    @State private var passwordJob: DirectDownloadJob?
    @State private var archivePassword = ""

    var body: some View {
        let pendingJobs = model.pendingJobs
        VStack(alignment: .leading, spacing: RelayTheme.sectionSpacing) {
            HStack {
                Text(L("Direktdownloads")).font(RelayTheme.pageTitleFont)
                Spacer()
                Link(destination: userGuideURL) {
                    Label(L("Handbuch öffnen"), systemImage: "book")
                }
                .appTooltip(L("Handbuch öffnen"))
            }

            addDownload

            DisclosureGroup(isExpanded: $showsServer) {
                serverList.padding(.top, 8)
                SpeedLimitFields(model: model).padding(.top, 8)
            } label: {
                Text(L("Usenet-Server")).appTooltip(L("Blendet die eingerichteten Usenet-Server ein oder aus."))
            }

            defaultDownloadFolder

            if model.settings.queuePaused || !pendingJobs.isEmpty {
                DownloadQueueControls(isPaused: model.settings.queuePaused,
                                      canResumeAll: model.hasPausedDownloads && model.removingJob == nil,
                                      estimate: queueEstimate,
                                      togglePause: { model.setQueuePaused(!model.settings.queuePaused) },
                                      resumeAll: { model.resumeAllDownloads() })
            }

            if pendingJobs.isEmpty {
                Text(L("Die Warteschlange ist leer."))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(pendingJobs) { job in
                        VStack(spacing: 0) {
                            Divider().opacity(job.id == pendingJobs.first?.id ? 0 : 1)
                            HStack(alignment: .top, spacing: 8) {
                                if pendingJobs.count > 1 {
                                    ReorderHandle(id: job.id, state: $jobReorder, spacing: 0,
                                                  order: { model.pendingJobs.map(\.id) }) { model.moveJob(job.id, by: $0) }
                                }
                                jobRow(job)
                            }
                            .padding(.vertical, 8)
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityActions { if pendingJobs.count > 1 { moveButtons(job) } }
                        .reorderableRow(job.id, $jobReorder)
                    }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 660 } action: { fitsOneLineRows = $0 }
        .onAppear { if !model.hasServer { showsServer = true } }
        .sheet(item: $editing) { server in
            UsenetServerEditor(server: server, model: model)
                .relayDialogBackground(colorTheme)
        }
        .confirmationDialog(L("Usenet-Server entfernen?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { server in
            Button(L("Entfernen"), role: .destructive) { model.removeServer(server.id) }
                .appTooltip(L("Entfernen"))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        } message: { server in
            Text(server.title)
        }
        .alert(L("Auftrag umbenennen"), isPresented: Binding(
            get: { renamingDownload != nil }, set: { if !$0 { renamingDownload = nil } }
        ), presenting: renamingDownload) { job in
            TextField(L("Auftragsname"), text: $downloadName)
            Button(L("Speichern")) { model.renameDownload(job.id, to: downloadName) }
                .disabled(DirectDownloadJob.validatedTitle(downloadName) == nil || downloadName == job.title)
                .appTooltip(L("Speichern"))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        }
        .alert(L("Archivpasswort"), isPresented: Binding(
            get: { passwordJob != nil }, set: { if !$0 { passwordJob = nil } }
        ), presenting: passwordJob) { job in
            TextField(L("Passwort"), text: $archivePassword)
            Button(job.state == .failed ? L("Speichern und fortsetzen") : L("Speichern")) {
                model.setArchivePassword(archivePassword, for: job.id)
            }
            .disabled(job.state == .failed && archivePassword.isEmpty)
            .appTooltip(L("Speichern"))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        } message: { _ in
            Text(L("Das Passwort wird zum Entpacken dieses Auftrags verwendet und unverschlüsselt gespeichert."))
        }
        .alert(L("Download entfernen?"), isPresented: Binding(
            get: { removingDownload != nil }, set: { if !$0 { removingDownload = nil } }
        ), presenting: removingDownload) { job in
            Button(L("Entfernen"), role: .destructive) { Task { await model.removeDownload(job.id) } }
                .appTooltip(L("Der Auftrag und seine temporären Dateien werden gelöscht."))
            Button(L("Abbrechen"), role: .cancel) {}
                .appTooltip(L("Abbrechen"))
        } message: { _ in
            Text(L("Der Auftrag und seine temporären Dateien werden gelöscht."))
        }
    }

    private var addDownload: some View {
        GroupBox(L("Download hinzufügen")) {
            VStack(alignment: .leading, spacing: 8) {
                Button(L("NZB-Dateien öffnen …"), systemImage: "doc.badge.plus") { model.chooseFiles() }
                    .relayPrimaryAction()
                    .disabled(!model.canUseQueue)
                    .appTooltip(L("NZB-Dateien öffnen …"))
                HStack(spacing: 8) {
                    TextField(L("NZBlnk oder direkter NZB-Link"), text: $linkDraft)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onSubmit(submitLink)
                    if model.importingDirectNZB {
                        ProgressView().controlSize(.small)
                    }
                    Button(L("Übernehmen"), action: submitLink)
                        .disabled(model.importingDirectNZB || linkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .appTooltip(L("Übernehmen"))
                }
                .disabled(!model.canUseQueue)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func askForPassword(_ job: DirectDownloadJob) {
        archivePassword = job.archivePassword ?? ""
        passwordJob = job
    }

    private func submitLink() {
        Task {
            let submitted = linkDraft
            if await model.submitLinkDraft(submitted), linkDraft == submitted { linkDraft = "" }
        }
    }

    private var queueEstimate: String {
        var values: [String] = []
        if let remaining = model.estimatedRemainingBytes {
            values.append(ByteCountFormatter.string(fromByteCount: remaining, countStyle: .decimal) + " " + L("übrig"))
        }
        if let seconds = model.estimatedRemainingSeconds {
            values.append(L("≈ \(Int((seconds / 60).rounded(.up))) Min."))
        }
        return values.joined(separator: " · ")
    }

    private func serverDetails(_ server: UsenetServerProfile) -> String? {
        let usage = model.serverUsage[server.id].map {
            L("\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .decimal)) geladen")
        }
        let parts = [server.isReserve ? L("Reserve") : nil, usage].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func moveButtons(_ server: UsenetServerProfile, order: [UUID]) -> some View {
        MoveButtons(id: server.id, name: server.title, order: order) { model.moveServer(server.id, by: $0) }
    }

    private func moveButtons(_ job: DirectDownloadJob) -> some View {
        MoveButtons(id: job.id, order: model.pendingJobs.map(\.id)) { model.moveJob(job.id, by: $0) }
    }

    private var serverList: some View {
        let spacing: CGFloat = 8
        let order = model.settings.servers.map(\.id)
        return VStack(alignment: .leading, spacing: spacing) {
            if !model.settings.servers.isEmpty {
                Text(model.settings.servers.contains(where: \.isReserve)
                     ? L("Aktive Server laden parallel. Reserve-Server springen nur ein, wenn dort Teile fehlen.")
                     : L("Aktive Server laden parallel. Fehlende Teile werden bei den übrigen Servern gesucht."))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(model.settings.servers) { server in
                    HStack(spacing: 8) {
                        if order.count > 1 {
                            ReorderHandle(id: server.id, state: $serverReorder, spacing: spacing,
                                          order: { model.settings.servers.map(\.id) }) { model.moveServer(server.id, by: $0) }
                        }
                        RowToggle(title: server.title, isOn: Binding(
                            get: { model.settings.servers.first { $0.id == server.id }?.enabled ?? false },
                            set: { model.setEnabled($0, for: server.id) }
                        )) {
                            VStack(alignment: .leading) {
                                Text(server.title).lineLimit(1)
                                if server.title != server.host {
                                    Text(server.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                if let details = serverDetails(server) {
                                    Text(details).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                }
                            }
                        }
                        .appTooltip(L("Server aktivieren oder deaktivieren"))
                        Spacer()
                        Text(L("\(server.connections) Verb.")).font(.caption).foregroundStyle(.secondary)
                        Button(L("Bearbeiten")) { editing = server }
                            .appTooltip(L("Bearbeiten"))
                        relayDestructiveButton { removing = server } label: {
                            Label(L("Entfernen"), systemImage: "minus.circle")
                                .labelStyle(.iconOnly)
                        }
                        .appTooltip(L("Entfernen"))
                    }
                    .controlSize(.small)
                    .contextMenu { moveButtons(server, order: order) }
                    .accessibilityElement(children: .contain)
                    .accessibilityActions { moveButtons(server, order: order) }
                    .reorderableRow(server.id, $serverReorder)
                }
            }
            Button(L("Server hinzufügen …"), systemImage: "plus") { editing = UsenetServerProfile() }
                .appTooltip(L("Server hinzufügen …"))
        }
    }

    private var defaultDownloadFolder: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Standard-Downloadordner"))
                if let path = model.settings.customDestination?.path(percentEncoded: false) {
                    Text(path).truncationMode(.middle).lineLimit(1).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(L("Zielordner wählen …")) { model.chooseDestination() }
                .appTooltip(L("Zielordner wählen …"))
        }
    }

    /// Play and pause share a width, so the buttons of all rows line up.
    private func stateIcon(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 14)
    }

    private func destinationMenu(_ job: DirectDownloadJob) -> some View {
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
                .appTooltip(option.title)
            }
            Divider()
            Button(L("Zielordner wählen …")) { model.chooseDestination(for: job) }
                .appTooltip(L("Zielordner wählen …"))
        } label: {
            Label(model.settings.displayCategory(for: job) ?? L("Standardordner"), systemImage: "folder")
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 150, alignment: .trailing)
        .appTooltip(L("Ziel ändern") + " · " + job.destination.path)
        .disabled(!model.canChangeDestination(of: job))
    }

    private func jobTitle(_ job: DirectDownloadJob) -> some View {
        Text(job.title).font(.headline).lineLimit(2).truncationMode(.middle)
            .appTooltip(job.title)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func jobStatus(_ job: DirectDownloadJob) -> some View {
        // A full line has room for the longest status; beside the controls it needs two.
        DownloadJobStatus(text: model.status(for: job), isTransferring: model.transfers[job.id] != nil && !fitsOneLineRows)
            .font(.caption)
    }

    private func jobControls(_ job: DirectDownloadJob) -> some View {
        let transfer = model.transfers[job.id]
        return HStack(spacing: fitsOneLineRows ? 8 : 4) {
            destinationMenu(job)
            Menu {
                Picker(L("Verarbeitung"), selection: Binding(
                    get: { model.jobs.first { $0.id == job.id }?.effectiveProcessingMode ?? .standard },
                    set: { model.setProcessingMode($0, for: job.id) }
                )) {
                    ForEach(DirectDownloadJob.ProcessingMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            } label: {
                Label(L("Verarbeitung"), systemImage: "gearshape")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .appTooltip(L("Verarbeitung") + " · " + job.effectiveProcessingMode.title)
            .disabled(!model.canChangeDestination(of: job))
            Button(L("Dateiliste öffnen"), systemImage: "list.bullet.rectangle") { openFileList(job) }
                .labelStyle(.iconOnly)
                .appTooltip(L("Dateiliste öffnen"))
            if let transfer {
                Button { model.pause(job.id) } label: { stateIcon(L("Pausieren"), "pause") }
                    .disabled(transfer.isPausing || model.removingJob == job.id)
                    .appTooltip(L("Pausieren"))
            } else if let options = model.followNZBOptions[job.id] {
                Menu(L("NZB auswählen")) {
                    Button(L("Alle NZBs übernehmen")) {
                        Task { await model.chooseFollowNZBs(for: job.id) }
                    }
                    .appTooltip(L("Alle NZBs übernehmen"))
                    Divider()
                    ForEach(options) { option in
                        Button(option.name) {
                            Task { await model.chooseFollowNZBs(for: job.id, optionID: option.id) }
                        }
                        .appTooltip(option.name)
                    }
                }
                .disabled(model.removingJob != nil)
                .appTooltip(L("NZB auswählen"))
            } else if job.state == .queued && job.startsAutomatically == true {
                Button { model.pauseScheduledDownload(job.id) } label: { stateIcon(L("Pausieren"), "pause") }
                    .disabled(model.removingJob == job.id)
                    .appTooltip(L("Pausieren"))
            } else {
                Button { model.requestStart(job.id) } label: {
                    stateIcon(job.state == .queued ? L("Starten") : L("Fortsetzen"), "play")
                }
                    .disabled(model.removingJob != nil)
                    .appTooltip(job.state == .queued ? L("Starten") : L("Fortsetzen"))
            }
            relayDestructiveButton { removingDownload = job } label: {
                Label(L("Download entfernen"), systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .appTooltip(L("Download entfernen"))
            .disabled(!model.canRemoveDownload(job))
        }
        .fixedSize()
    }

    private func jobRow(_ job: DirectDownloadJob) -> some View {
        let transfer = model.transfers[job.id]
        return VStack(alignment: .leading, spacing: 5) {
            if fitsOneLineRows {
                HStack(spacing: 8) {
                    jobTitle(job)
                    if transfer == nil { jobStatus(job).fixedSize() }
                    jobControls(job)
                }
                .frame(minHeight: 28)
            } else {
                jobTitle(job)
                HStack(spacing: 8) {
                    jobStatus(job)
                    jobControls(job).controlSize(.small)
                }
            }
            if let transfer {
                if fitsOneLineRows { jobStatus(job) }
                DownloadTransferProgressView(transfer: transfer)
            }
            if let error = job.error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if job.needsArchivePassword == true, transfer == nil {
                Button(L("Archivpasswort …"), systemImage: "key") { askForPassword(job) }
                    .disabled(!model.canChangeDestination(of: job))
                    .appTooltip(L("Passwort zum Entpacken eingeben"))
            }
        }
        .contextMenu {
            if model.pendingJobs.count > 1 {
                moveButtons(job)
                Divider()
            }
            Button(L("Umbenennen …"), systemImage: "pencil") {
                downloadName = job.title
                renamingDownload = job
            }
            .disabled(!model.canChangeDestination(of: job))
            .appTooltip(L("Umbenennen …"))
            Button(L("Archivpasswort …"), systemImage: "key") { askForPassword(job) }
                .disabled(!model.canChangeDestination(of: job))
                .appTooltip(L("Passwort zum Entpacken eingeben"))
            Button(L("Dateiliste öffnen"), systemImage: "list.bullet.rectangle") { openFileList(job) }
                .appTooltip(L("Dateiliste öffnen"))
            Menu(L("Priorität")) {
                Picker(L("Priorität"), selection: Binding(
                    get: { model.jobs.first { $0.id == job.id }?.effectivePriority ?? .normal },
                    set: { model.setPriority($0, for: job.id) }
                )) {
                    ForEach(DirectDownloadJob.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            .appTooltip(L("Priorität"))
            Button(L("NZB speichern …")) { model.saveNZB(for: job) }
                .appTooltip(L("NZB speichern …"))
        }
    }
}


struct DownloadTransferProgressView: View {
    let transfer: DirectDownloadsModel.Transfer

    var body: some View {
        Group {
            if transfer.totalSegments > 0 && transfer.processingPhase == nil {
                ProgressView(value: Double(transfer.presentSegments), total: Double(transfer.totalSegments))
            } else {
                ProgressView()
            }
        }
        .progressViewStyle(.linear)
    }
}

private extension DirectDownloadJob.ProcessingMode {
    var title: String {
        switch self {
        case .standard: L("Standard (prüfen und entpacken)")
        case .downloadOnly: L("Nur herunterladen")
        case .downloadAndRepair: L("Herunterladen und reparieren")
        }
    }
}

struct DownloadQueueControls: View {
    let isPaused: Bool
    let canResumeAll: Bool
    let estimate: String
    let togglePause: () -> Void
    let resumeAll: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(isPaused ? L("Warteschlange fortsetzen") : L("Warteschlange pausieren"),
                       systemImage: isPaused ? "play" : "pause", action: togglePause)
                    .appTooltip(isPaused ? L("Warteschlange fortsetzen") : L("Warteschlange pausieren"))
                Button(L("Alle fortsetzen"), systemImage: "play", action: resumeAll)
                    .disabled(!canResumeAll)
                    .appTooltip(L("Alle fortsetzen"))
            }
            .fixedSize()
            Text(estimate)
                .monospacedDigit()
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .appTooltip(estimate)
        }
        .font(.caption)
    }
}

struct DownloadJobStatus: View {
    let text: String
    let isTransferring: Bool

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(2, reservesSpace: isTransferring)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appTooltip(text)
    }
}

private struct SpeedLimitFields: View {
    let model: DirectDownloadsModel
    @State private var lineSpeed = ""

    /// Empty means not set; accepts a comma or a dot.
    private var entered: Double? {
        let text = lineSpeed.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return 0 }
        return Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }

    private var canSave: Bool { entered != nil && entered != model.settings.lineSpeed }

    private func save() {
        if canSave, let entered { model.setSetting(\.lineSpeed, to: entered) }
    }

    private func showSaved() {
        let saved = model.settings.lineSpeed
        lineSpeed = saved > 0 ? saved.formatted(.number.grouping(.never)) : ""
    }

    private func setting<Value>(_ path: WritableKeyPath<UsenetSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: path] }, set: { model.setSetting(path, to: $0) })
    }

    private func time(_ path: WritableKeyPath<UsenetSettings, Int>) -> Binding<Date> {
        Binding(get: { SpeedSchedule.date(minutes: model.settings[keyPath: path]) },
                set: { model.setSetting(path, to: SpeedSchedule.minutes(of: $0)) })
    }

    private func percentPicker(_ title: String, _ path: WritableKeyPath<UsenetSettings, Int>) -> some View {
        Picker(title, selection: setting(path)) {
            ForEach(UsenetSettings.speedSteps, id: \.self) { Text("\($0) %").tag($0) }
        }
        .fixedSize()
        .appTooltip(L("Bei 100 % wird nicht begrenzt. Weniger ist erst nach Eintragen der Leitungsgeschwindigkeit möglich."))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(L("Leitungsgeschwindigkeit"))
                TextField(L("Leitungsgeschwindigkeit"), text: $lineSpeed)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                    .onSubmit(save)
                    .onAppear(perform: showSaved)
                    .onChange(of: model.settings.lineSpeed) { showSaved() }
                    .appTooltip(L("Maximale Geschwindigkeit deiner Leitung in MB/s. 0 bedeutet nicht eingetragen."))
                Text("MB/s")
                Button(L("Speichern"), action: save)
                    .disabled(!canSave)
                    .appTooltip(L("Speichern"))
            }
            Group {
                percentPicker(model.settings.speedSchedule.enabled ? L("Sonst begrenzen auf") : L("Begrenzen auf"),
                              \.speedLimitPercent)
                Toggle(L("Zeitplan verwenden"), isOn: setting(\.speedSchedule.enabled))
                    .toggleStyle(.checkbox)
                    .appTooltip(L("Verwendet täglich in einem Zeitraum eine andere Begrenzung."))
                if model.settings.speedSchedule.enabled {
                    HStack(spacing: 8) {
                        DatePicker(L("Von"), selection: time(\.speedSchedule.start), displayedComponents: .hourAndMinute)
                        DatePicker(L("bis"), selection: time(\.speedSchedule.end), displayedComponents: .hourAndMinute)
                        percentPicker(L("auf"), \.speedSchedule.percent)
                    }
                    .fixedSize()
                }
            }
            .disabled(model.settings.lineSpeed <= 0)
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
            UsenetServerFields(server: $server)
            if let usage = model.serverUsage[server.id] {
                HStack {
                    Text(L("\(ByteCountFormatter.string(fromByteCount: usage, countStyle: .decimal)) geladen"))
                        .foregroundStyle(.secondary)
                    Button(L("Zähler zurücksetzen")) { model.resetServerUsage(server.id) }
                        .appTooltip(L("Zählt die geladene Menge dieses Servers wieder ab null."))
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(L("Abbrechen")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appTooltip(L("Abbrechen"))
                Button(L("Speichern")) {
                    if model.saveServer(server) { dismiss() }
                    else { error = model.notice?.text }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(server.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .appTooltip(L("Speichern"))
            }
        }
        .padding(20)
        .frame(width: 410)
    }
}

struct UsenetServerFields: View {
    @Binding var server: UsenetServerProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(L("Name (optional)"), text: $server.name)
            HStack {
                TextField(L("NNTP-Server"), text: $server.host)
                TextField(L("TLS-Port"), text: $server.port).frame(width: 76)
            }
            Stepper(L("Verbindungen: \(server.connections)"), value: $server.connections, in: 1...15)
                .appTooltip(L("Anzahl gleichzeitiger Serververbindungen"))
            Toggle(L("Nur als Reserve verwenden"), isOn: $server.isReserve)
                .toggleStyle(.checkbox)
                .appTooltip(L("Lädt nur Teile, die auf den anderen Servern fehlen. Geeignet für Volumen-Pakete."))
            TextField(L("Benutzername"), text: $server.username)
            SecureField(L("Passwort"), text: $server.password)
            Text(L("Die Zugangsdaten werden lokal und unverschlüsselt gespeichert."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .textFieldStyle(.roundedBorder)
    }
}
