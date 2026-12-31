import SwiftUI

struct ChangesView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel
    @Binding var showCommit: Bool

    @State private var pendingDiscard: [StatusEntry] = []
    @State private var openDiff: (diff: FileDiff, title: String, mode: DiffMode)?
    @State private var showStash = false
    @State private var stashMessage = ""
    @State private var pendingStashDrop: StashInfo?

    var body: some View {
        withSheets(withToolbar(listContent))
    }

    private var listContent: some View {
        List {
            stateSection
            commitSection
            conflictsSection
            stagedSection
            unstagedSection
            stashesSection
        }
    }

    @ViewBuilder
    private var commitSection: some View {
        if showsCommitButton {
            Section {
                Button(commitButtonTitle, systemImage: "checkmark.circle") { showCommit = true }
                    .disabled(model.isBusy)
            }
        }
    }

    @ViewBuilder
    private var stateSection: some View {
            if let paused = model.interactiveRebase {
                interactiveRebaseSection(paused)
            } else if model.head.state == .rebase {
                rebaseSection
            } else if let state = model.head.state.label {
                mergeStateSection(state)
            }
    }

    private func interactiveRebaseSection(_ paused: InteractiveRebaseProgress) -> some View {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Pause bei Schritt \(paused.step) von \(paused.total)", systemImage: "pause.circle.fill")
                            .foregroundStyle(Theme.modified)
                        Text("Konflikt bei „\(paused.summary)“")
                            .font(.note)
                    }
                    Button("Weiter", systemImage: "play.fill") {
                        Task { await model.continueInteractiveRebase(identity: settings.identity) }
                    }
                    .disabled(!model.conflicted.isEmpty || model.isBusy)
                    Menu {
                        Button("Diesen Commit weglassen", systemImage: "forward.fill") {
                            Task { await model.skipInteractiveRebaseStep(identity: settings.identity) }
                        }
                        Button("Alles abbrechen", systemImage: "xmark.circle", role: .destructive) {
                            Task { await model.abortInteractiveRebase() }
                        }
                    } label: {
                        Label("Andere Optionen", systemImage: "ellipsis.circle")
                    }
                }
    }

    private var rebaseSection: some View {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(rebaseTitle, systemImage: "arrow.triangle.branch")
                            .foregroundStyle(Theme.modified)
                        if let summary = model.rebaseProgress?.currentSummary {
                            Text(summary).font(.rowDetail).foregroundStyle(.secondary)
                        }
                    }
                    Button("Fortsetzen", systemImage: "play.fill") {
                        Task { await model.rebaseContinue(identity: settings.identity) }
                    }
                    .disabled(!model.conflicted.isEmpty || model.isBusy)
                    Button("Überspringen", systemImage: "forward.fill") {
                        Task { await model.rebaseSkip(identity: settings.identity) }
                    }
                    .disabled(model.isBusy)
                    Button("Abbrechen", systemImage: "xmark.circle", role: .destructive) { Task { await model.abortMerge() } }
                        .disabled(model.isBusy)
                } footer: {
                    Text("Konflikte lösen, dann „Fortsetzen“.")
                }
    }

    private func mergeStateSection(_ state: String) -> some View {
                Section {
                    Label(state, systemImage: "arrow.triangle.merge")
                        .foregroundStyle(Theme.modified)
                    Button("Abbrechen", systemImage: "xmark.circle", role: .destructive) { Task { await model.abortMerge() } }
                        .disabled(model.isBusy)
                } footer: {
                    Text("Konflikte lösen, dann committen.")
                }
    }

    @ViewBuilder
    private var conflictsSection: some View {
            if !model.conflicted.isEmpty {
                Section {
                    NavigationLink(value: RepositoryRoute.conflict(model.conflicted.first?.path ?? "")) {
                        Label(model.conflicted.count == 1 ? String(localized: "Konflikt lösen") : String(localized: "\(model.conflicted.count) Konflikte lösen"),
                              systemImage: "arrow.triangle.merge")
                    }
                    ForEach(model.conflicted) { entry in
                        conflictRow(entry)
                    }
                } header: {
                    HStack {
                        Text("Konflikte")
                        HelpButton(topic: .conflict)
                    }
                }
            }
    }

    private func conflictRow(_ entry: StatusEntry) -> some View {
                        NavigationLink(value: RepositoryRoute.conflict(entry.path)) {
                            HStack(spacing: 12) {
                                StatusBadge(kind: .conflicted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.fileName)
                                    if !entry.directory.isEmpty {
                                        Text(entry.directory).font(.rowDetail).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .contextMenu {
                            Button { Task { await model.stage([entry]) } } label: {
                                Label("Als gelöst markieren", systemImage: "checkmark")
                            }
                            Button(role: .destructive) { Task { await model.resolveByDeleting(path: entry.path) } } label: {
                                Label("Datei löschen", systemImage: "trash")
                            }
                        }
                            .swipeActions(edge: .leading) {
                                Button { Task { await model.stage([entry]) } } label: {
                                    Label("Gelöst", systemImage: "checkmark")
                                }
                                .tint(Theme.added)
                            }
    }

    @ViewBuilder
    private var stagedSection: some View {
            if !model.staged.isEmpty {
                Section {
                    ForEach(model.staged) { entry in
                        entryRow(entry, staged: true)
                            .swipeActions(edge: .leading) {
                                Button { Task { await model.unstage([entry]) } } label: {
                                    Label("Unstagen", systemImage: "minus.circle")
                                }
                                .tint(Theme.modified)
                            }
                    }
                } header: {
                    sectionHeader(String(localized: "Gestaged"), count: model.staged.count, action: String(localized: "Alle unstagen")) {
                        Task { await model.unstageAll() }
                    }
                }
            }
    }

    private var unstagedEntries: [StatusEntry] { model.unstaged + model.untracked }

    @ViewBuilder
    private var unstagedSection: some View {
            let unstaged = unstagedEntries
            if !unstaged.isEmpty {
                Section {
                    ForEach(unstaged) { entry in
                        entryRow(entry, staged: false)
                            .swipeActions(edge: .leading) {
                                Button { Task { await model.stage([entry]) } } label: {
                                    Label("Stagen", systemImage: "plus.circle")
                                }
                                .tint(Theme.added)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button { pendingDiscard = [entry] } label: {
                                    Label("Verwerfen", systemImage: "arrow.uturn.backward")
                                }
                                .tint(.red)
                            }
                    }
                } header: {
                    sectionHeader(String(localized: "Nicht gestaged"), count: unstaged.count, action: String(localized: "Alle stagen")) {
                        Task { await model.stageAll() }
                    }
                }
            }
    }

    @ViewBuilder
    private var stashesSection: some View {
            if !model.stashes.isEmpty {
                Section("Stashes") {
                    ForEach(model.stashes) { stash in
                        stashRow(stash)
                    }
                }
            }
    }

    private func stashRow(_ stash: StashInfo) -> some View {
                        HStack {
                            Image(systemName: "tray.full")
                                .foregroundStyle(.secondary)
                            Text(stash.message)
                                .lineLimit(2)
                            Spacer()
                        }
                        .swipeActions(edge: .leading) {
                            Button { Task { await model.popStash(stash) } } label: {
                                Label("Anwenden", systemImage: "tray.and.arrow.up")
                            }
                            .tint(Theme.accent)
                        }
                        .swipeActions(edge: .trailing) {
                            Button { pendingStashDrop = stash } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        .contextMenu {
                            Button { Task { await model.popStash(stash) } } label: {
                                Label("Anwenden & entfernen", systemImage: "tray.and.arrow.up")
                            }
                            Button(role: .destructive) { pendingStashDrop = stash } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
        .overlay {
            if model.status.isEmpty && model.isLoaded {
                ContentUnavailableView("Keine Änderungen", systemImage: "checkmark.seal",
                                       description: Text("Das Arbeitsverzeichnis entspricht dem letzten Commit."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { Task { await model.stageAll() } } label: {
                        Label("Alle stagen", systemImage: "plus.circle")
                    }
                    Button { Task { await model.unstageAll() } } label: {
                        Label("Alle unstagen", systemImage: "minus.circle")
                    }
                    Divider()
                    Button { stashMessage = ""; showStash = true } label: {
                        Label("Änderungen stashen", systemImage: "tray.and.arrow.down")
                    }
                    Button(role: .destructive) { pendingDiscard = model.unstaged + model.untracked } label: {
                        Label("Alle verwerfen", systemImage: "arrow.uturn.backward")
                    }
                } label: {
                    Label("Aktionen", systemImage: "checklist")
                }
                .disabled(model.status.isEmpty)
            }
        }
    }

    private func withSheets(_ content: some View) -> some View {
        content
        .alert("Änderungen verwerfen?", isPresented: Binding(
            get: { !pendingDiscard.isEmpty }, set: { if !$0 { pendingDiscard = [] } }
        )) {
            Button("Abbrechen", role: .cancel) {}
            Button(discardTitle, role: .destructive) {
                let entries = pendingDiscard
                Task { await model.discard(entries) }
            }
        } message: {
            Text("Nicht gestagte Änderungen gehen verloren, neue Dateien werden gelöscht.")
        }
        .alert("Stash löschen?", isPresented: Binding(isPresent: $pendingStashDrop), presenting: pendingStashDrop) { stash in
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) { Task { await model.dropStash(stash) } }
        } message: { stash in
            Text(stash.message)
        }
        .alert("Änderungen stashen", isPresented: $showStash) {
            TextField("Beschreibung (optional)", text: $stashMessage)
            Button("Abbrechen", role: .cancel) {}
            Button("Stashen") {
                let message = stashMessage
                Task { await model.stash(message: message, includeUntracked: true, identity: settings.identity) }
            }
        } message: {
            Text("Neue Dateien werden mit gestasht.")
        }
        .sheet(isPresented: Binding(isPresent: $openDiff)) {
            if let openDiff {
                NavigationStack {
                    DiffView(diff: openDiff.diff, title: openDiff.title, model: model, mode: openDiff.mode)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Schließen", role: .close) { self.openDiff = nil }
                            }
                        }
                }
            }
        }
    }

    private var discardTitle: String {
        if pendingDiscard.count == 1, let first = pendingDiscard.first { return String(localized: "„\(first.fileName)“ verwerfen") }
        return String(localized: "\(pendingDiscard.count) Dateien verwerfen")
    }

    private var commitButtonTitle: String {
        model.staged.isEmpty ? "Commit" : "Commit (\(model.staged.count))"
    }

    private var showsCommitButton: Bool {
        (!model.status.isEmpty || model.head.state != .none) && model.head.state != .rebase && model.interactiveRebase == nil
    }

    private var rebaseTitle: String {
        if let progress = model.rebaseProgress, progress.total > 0 {
            return String(localized: "Rebase läuft – Commit \(progress.current) von \(progress.total)")
        }
        return String(localized: "Rebase läuft")
    }

    private func sectionHeader(_ title: String, count: Int, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Text("\(title) (\(count))")
            HelpButton(topic: .stage)
            Spacer()
            Button(action, action: perform)
                .textCase(nil)
                .disabled(model.isBusy)
        }
    }

    private func subtitle(for entry: StatusEntry) -> String {
        if let oldPath = entry.oldPath { return "\(oldPath) →" }
        return entry.directory
    }

    private func badgeKind(_ entry: StatusEntry, staged: Bool) -> ChangeKind {
        if entry.isConflicted { return .conflicted }
        let kind: ChangeKind? = staged ? entry.indexStatus : entry.workTreeStatus
        return kind ?? .modified
    }

    private func entryRow(_ entry: StatusEntry, staged: Bool) -> some View {
        Button {
            Task {
                if let diff = await model.diff(for: entry, staged: staged) {
                    let mode: DiffMode
                    if entry.isConflicted { mode = .readOnly } else { mode = staged ? .staged : .unstaged }
                    openDiff = (diff: diff, title: entry.fileName, mode: mode)
                } else {
                    model.show(message: String(localized: "Keine Unterschiede."))
                }
            }
        } label: {
            HStack(spacing: 12) {
                StatusBadge(kind: badgeKind(entry, staged: staged))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.fileName)
                        .foregroundStyle(.primary)
                    if !entry.directory.isEmpty || entry.oldPath != nil {
                        Text(subtitle(for: entry))
                            .font(.rowDetail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.rowDetail.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contextMenu {
            if staged {
                Button { Task { await model.unstage([entry]) } } label: { Label("Unstagen", systemImage: "minus.circle") }
            } else {
                Button { Task { await model.stage([entry]) } } label: { Label("Stagen", systemImage: "plus.circle") }
                Button(role: .destructive) { pendingDiscard = [entry] } label: {
                    Label("Verwerfen", systemImage: "arrow.uturn.backward")
                }
            }
            Button { UIPasteboard.general.string = entry.path } label: { Label("Pfad kopieren", systemImage: "doc.on.doc") }
        }
    }
}
