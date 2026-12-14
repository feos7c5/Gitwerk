import SwiftUI

struct ChangesView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel
    @Binding var showCommit: Bool

    @State private var pendingDiscard: [StatusEntry] = []
    @State private var openDiff: (diff: FileDiff, title: String, mode: DiffMode)?
    @State private var showStash = false
    @State private var stashMessage = ""
    @State private var stashUntracked = true

    var body: some View {
        withSheets(withToolbar(listContent))
            .coachMarks(.changes)
    }

    private var listContent: some View {
        List {
            stateSection
            conflictsSection
            stagedSection
            unstagedSection
            stashesSection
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
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text("„\(paused.summary)“ passt nicht automatisch auf die neue Reihenfolge.")
                            .font(.subheadline)
                        VStack(alignment: .leading, spacing: 6) {
                            GuideStep(number: 1, text: interactiveRebaseFirstStep)
                            GuideStep(number: 2, text: "Wähle für jede Stelle, welche Version gelten soll.")
                            GuideStep(number: 3, text: "Tippe auf „Weiter“ – der Rest läuft automatisch.")
                        }
                        GlassEffectContainer(spacing: 8) {
                            HStack(spacing: 8) {
                                Button("Weiter", systemImage: "play.fill") {
                                    Task { await model.continueInteractiveRebase(identity: settings.identity) }
                                }
                                .buttonStyle(.glassProminent)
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
                                .buttonStyle(.glass)
                            }
                            .controlSize(.regular)
                        }
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Abbrechen stellt den Stand von vor dem Rebase wieder her – es geht nichts verloren.")
                }
    }

    private var rebaseSection: some View {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(rebaseTitle, systemImage: "arrow.triangle.branch")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        if let summary = model.rebaseProgress?.currentSummary {
                            Text(summary).font(.caption).foregroundStyle(.secondary)
                        }
                        GlassEffectContainer(spacing: 8) {
                            HStack(spacing: 8) {
                                Button("Fortsetzen", systemImage: "play.fill") {
                                    Task { await model.rebaseContinue(identity: settings.identity) }
                                }
                                .buttonStyle(.glassProminent)
                                .disabled(!model.conflicted.isEmpty || model.isBusy)
                                Button("Überspringen", systemImage: "forward.fill") {
                                    Task { await model.rebaseSkip(identity: settings.identity) }
                                }
                                .buttonStyle(.glass)
                                Button("Abbrechen", role: .destructive) { Task { await model.abortMerge() } }
                                    .buttonStyle(.glass)
                            }
                            .controlSize(.small)
                        }
                    }
                } footer: {
                    Text("Konflikte lösen, Dateien stagen und dann „Fortsetzen“ wählen.")
                }
    }

    private func mergeStateSection(_ state: String) -> some View {
                Section {
                    HStack {
                        Label(state, systemImage: "arrow.triangle.merge")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Abbrechen", role: .destructive) { Task { await model.abortMerge() } }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                    }
                } footer: {
                    Text("Konflikte in den Dateien beheben, Dateien stagen und anschließend committen.")
                }
    }

    private var interactiveRebaseFirstStep: String {
        model.conflicted.isEmpty ? "Alle Konflikte sind gelöst." : "Tippe unten unter „Konflikte“ auf eine Datei."
    }

    @ViewBuilder
    private var conflictsSection: some View {
            if !model.conflicted.isEmpty {
                Section {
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
                                        Text(entry.directory).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .contextMenu {
                            Button { Task { await model.stage([entry]) } } label: {
                                Label("Als gelöst markieren", systemImage: "checkmark")
                            }
                            Button(role: .destructive) { Task { await model.resolveByDeleting(path: entry.path) } } label: {
                                Label("Datei löschen und als gelöst markieren", systemImage: "trash")
                            }
                        }
                            .swipeActions(edge: .leading) {
                                Button { Task { await model.stage([entry]) } } label: {
                                    Label("Gelöst", systemImage: "checkmark")
                                }
                                .tint(.green)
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
                                .tint(.orange)
                            }
                    }
                } header: {
                    sectionHeader("Gestaged", count: model.staged.count, action: "Alle unstagen") {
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
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingDiscard = [entry] } label: {
                                    Label("Verwerfen", systemImage: "arrow.uturn.backward")
                                }
                            }
                    }
                } header: {
                    sectionHeader("Nicht gestaged", count: unstaged.count, action: "Alle stagen") {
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
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { Task { await model.dropStash(stash) } } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button { Task { await model.popStash(stash) } } label: {
                                Label("Anwenden & entfernen", systemImage: "tray.and.arrow.up")
                            }
                            Button(role: .destructive) { Task { await model.dropStash(stash) } } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
        .overlay {
            if model.status.isEmpty && model.isLoaded {
                ContentUnavailableView {
                    Label("Keine Änderungen", systemImage: "checkmark.seal")
                } description: {
                    Text("Das Arbeitsverzeichnis entspricht dem letzten Commit.")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if showsCommitBar {
                HStack(spacing: 12) {
                    Button {
                        showCommit = true
                    } label: {
                        Label(commitButtonTitle, systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isBusy)
                    .coachMarkTarget("commit")
                }
                .padding(.bottom, 4)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { Task { await model.stageAll() } } label: {
                        Label("Alle stagen", systemImage: "plus.circle")
                    }
                    Button { Task { await model.unstageAll() } } label: {
                        Label("Alle unstagen", systemImage: "minus.circle")
                    }
                    Divider()
                    Button { stashMessage = ""; showStash = true } label: {
                        Label("Änderungen stashen …", systemImage: "tray.and.arrow.down")
                    }
                    Button(role: .destructive) { pendingDiscard = model.unstaged + model.untracked } label: {
                        Label("Alle Änderungen verwerfen …", systemImage: "arrow.uturn.backward")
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
        .alert("Änderungen stashen", isPresented: $showStash) {
            TextField("Beschreibung (optional)", text: $stashMessage)
            Button("Abbrechen", role: .cancel) {}
            Button("Stashen") {
                let message = stashMessage
                Task { await model.stash(message: message, includeUntracked: stashUntracked, identity: settings.identity) }
            }
        } message: {
            Text("Neue Dateien werden mit gestasht.")
        }
        .sheet(isPresented: Binding(get: { openDiff != nil }, set: { if !$0 { openDiff = nil } })) {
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
        if pendingDiscard.count == 1, let first = pendingDiscard.first { return "„\(first.fileName)“ verwerfen" }
        return "\(pendingDiscard.count) Dateien verwerfen"
    }

    private var commitButtonTitle: String {
        model.staged.isEmpty ? "Commit …" : "Commit (\(model.staged.count))"
    }

    private var showsCommitBar: Bool {
        (!model.status.isEmpty || model.head.state != .none) && model.head.state != .rebase && model.interactiveRebase == nil
    }

    private var rebaseTitle: String {
        if let progress = model.rebaseProgress, progress.total > 0 {
            return "Rebase läuft – Commit \(progress.current) von \(progress.total)"
        }
        return "Rebase läuft"
    }

    private func sectionHeader(_ title: String, count: Int, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Text("\(title) (\(count))")
            HelpButton(topic: .stage)
            Spacer()
            Button(action, action: perform)
                .font(.caption.weight(.semibold))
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
                    model.show(message: "Keine Unterschiede.")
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
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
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
