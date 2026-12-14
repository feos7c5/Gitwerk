import SwiftUI

struct HistoryView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel

    @State private var query = ""
    @State private var branchFrom: CommitInfo?
    @State private var tagAt: CommitInfo?
    @State private var resetTarget: CommitInfo?
    @State private var revertTarget: CommitInfo?
    @State private var squashTarget: CommitInfo?
    @State private var rebasePlan: RebasePlan?
    @State private var confirmUndo = false
    @AppStorage("historyGraph") private var showGraph = false

    struct RebasePlan: Identifiable {
        let id = UUID()
        let base: String
        let items: [RebaseTodoItem]
    }
    @State private var newName = ""
    @State private var tagMessage = ""

    private var filtered: [CommitInfo] {
        guard !query.isEmpty else { return model.commits }
        return model.commits.filter {
            $0.summary.localizedCaseInsensitiveContains(query)
                || $0.authorName.localizedCaseInsensitiveContains(query)
                || $0.id.hasPrefix(query.lowercased())
        }
    }

    /// IDs, auf die Branches oder Tags zeigen – werden als Chips angezeigt.
    private var labels: [String: [String]] {
        var result: [String: [String]] = [:]
        for branch in model.branches {
            if let target = branch.targetID { result[target, default: []].append(branch.name) }
        }
        for tag in model.tags {
            if let target = tag.targetID { result[target, default: []].append("🏷 " + tag.name) }
        }
        return result
    }

    var body: some View {
        Group {
            if showGraph {
                CommitGraphView(model: model)
            } else {
                listBody
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button {
                    withAnimation { showGraph.toggle() }
                } label: {
                    Label(showGraph ? "Liste" : "Graph", systemImage: graphToggleSymbol)
                }
                NavigationLink(value: RepositoryRoute.reflog) {
                    Label("Rückgängig-Verlauf", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                }
            }
        }
    }

    private var graphToggleSymbol: String {
        showGraph ? "list.bullet" : "point.3.connected.trianglepath.dotted"
    }

    private var listBody: some View {
        withRebaseDialogs(withCommitDialogs(withListDecorations(commitList)))
    }

    private var commitList: some View {
        let commitLabels = labels
        return List {
            ForEach(filtered) { commit in
                commitRow(commit, labels: commitLabels[commit.id] ?? [])
            }
            if model.hasMoreCommits && query.isEmpty && !model.commits.isEmpty {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
    }

    private func commitRow(_ commit: CommitInfo, labels: [String]) -> some View {
        let isHead = commit.id.hasPrefix(model.head.shortSHA ?? "-")
        return NavigationLink(value: RepositoryRoute.commit(commit)) {
            CommitRow(commit: commit, labels: labels, isHead: isHead)
        }
        .contextMenu { menu(for: commit) }
        .onAppear {
            if commit.id == model.commits.last?.id && query.isEmpty {
                Task { await model.loadMoreCommits() }
            }
        }
    }

    private func withListDecorations(_ content: some View) -> some View {
        content
            .searchable(text: $query, prompt: "Nachricht, Autor oder SHA")
            .overlay {
                if model.commits.isEmpty && model.isLoaded {
                    ContentUnavailableView("Noch keine Commits", systemImage: "clock",
                                           description: Text("Erstelle unter „Änderungen“ deinen ersten Commit."))
                }
            }
            .toolbar {
                if model.hasRebaseBackup {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { confirmUndo = true } label: {
                            Label("Rebase rückgängig", systemImage: "arrow.uturn.backward.circle")
                        }
                    }
                }
            }
    }

    private var branchFromText: String { "Neuer Branch ab \(branchFrom?.shortID ?? "")" }
    private var resetTitle: String { "Zurücksetzen auf \(resetTarget?.shortID ?? "")" }

    private func resetRole(_ mode: ResetMode) -> ButtonRole? {
        mode == .hard ? .destructive : nil
    }

    private func withCommitDialogs(_ content: some View) -> some View {
        content
            .alert("Branch erstellen", isPresented: Binding(get: { branchFrom != nil }, set: { if !$0 { branchFrom = nil } })) {
                TextField("Branch-Name", text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abbrechen", role: .cancel) {}
                Button("Erstellen & auschecken") {
                    if let commit = branchFrom {
                        let name = newName
                        Task { await model.createBranch(name: name, from: commit.id, checkout: true) }
                    }
                }
            } message: {
                Text(branchFromText)
            }
            .alert("Tag erstellen", isPresented: Binding(get: { tagAt != nil }, set: { if !$0 { tagAt = nil } })) {
                TextField("Tag-Name, z. B. v1.0.0", text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Nachricht (optional, annotiert)", text: $tagMessage)
                Button("Abbrechen", role: .cancel) {}
                Button("Erstellen") {
                    if let commit = tagAt {
                        let name = newName, message = tagMessage
                        Task { await model.createTag(name: name, sha: commit.id, message: message, identity: settings.identity) }
                    }
                }
            }
            .alert(resetTitle, isPresented: Binding(
                get: { resetTarget != nil }, set: { if !$0 { resetTarget = nil } }
            ), presenting: resetTarget) { commit in
                Button("Abbrechen", role: .cancel) {}
                ForEach(ResetMode.allCases) { mode in
                    Button(mode.label, role: resetRole(mode)) {
                        Task { await model.reset(to: commit, mode: mode) }
                    }
                }
            } message: { _ in
                Text("Der aktuelle Branch wird auf diesen Commit gesetzt.")
            }
    }

    private func withRebaseDialogs(_ content: some View) -> some View {
        content
            .sheet(item: $rebasePlan) { plan in
                InteractiveRebaseView(model: model, base: plan.base, items: plan.items)
            }
            .alert("Interaktiven Rebase rückgängig machen?", isPresented: $confirmUndo) {
                Button("Abbrechen", role: .cancel) {}
                Button("Alten Stand wiederherstellen", role: .destructive) { Task { await model.undoInteractiveRebase() } }
            } message: {
                Text("Der Branch wird auf den Stand vor dem letzten interaktiven Rebase zurückgesetzt. Spätere Änderungen gehen verloren.")
            }
            .alert("Commits zusammenfassen?", isPresented: Binding(
                get: { squashTarget != nil }, set: { if !$0 { squashTarget = nil } }
            ), presenting: squashTarget) { commit in
                Button("Abbrechen", role: .cancel) {}
                Button("Ab \(commit.shortID) bis HEAD zusammenfassen") { Task { await model.squash(from: commit) } }
            } message: { _ in
                Text("Die Commits werden zu einem neuen Commit zusammengefasst. Bereits gepushte Commits erfordern danach einen Force-Push.")
            }
            .alert("Commit rückgängig machen?", isPresented: Binding(
                get: { revertTarget != nil }, set: { if !$0 { revertTarget = nil } }
            ), presenting: revertTarget) { commit in
                Button("Abbrechen", role: .cancel) {}
                Button("Revert vorbereiten") { Task { await model.revert(commit) } }
            } message: { commit in
                Text("Erzeugt Gegenänderungen zu „\(commit.summary)“, die du anschließend committest.")
            }
    }

    private func startInteractiveRebase(from commit: CommitInfo) async {
        guard let plan = await model.interactiveRebasePlan(from: commit), !plan.commits.isEmpty else { return }
        rebasePlan = RebasePlan(base: plan.base, items: plan.commits.map(RebaseTodoItem.init(commit:)))
    }

    @ViewBuilder
    private func menu(for commit: CommitInfo) -> some View {
        Button { UIPasteboard.general.string = commit.id } label: { Label("SHA kopieren", systemImage: "doc.on.doc") }
        Button { UIPasteboard.general.string = commit.message } label: { Label("Nachricht kopieren", systemImage: "text.quote") }
        Divider()
        Button { newName = ""; branchFrom = commit } label: { Label("Branch hier erstellen …", systemImage: "arrow.triangle.branch") }
        Button { newName = ""; tagMessage = ""; tagAt = commit } label: { Label("Tag erstellen …", systemImage: "tag") }
        Button { Task { await model.checkoutDetached(commit) } } label: {
            Label("Auschecken (losgelöst)", systemImage: "arrow.uturn.right")
        }
        Divider()
        Button { Task { await model.cherryPick(commit, identity: settings.identity) } } label: {
            Label("Cherry-Pick auf \(model.head.displayName)", systemImage: "arrow.right.doc.on.clipboard")
        }
        Button { squashTarget = commit } label: {
            Label("Bis HEAD zusammenfassen (Squash) …", systemImage: "rectangle.compress.vertical")
        }
        Button { Task { await startInteractiveRebase(from: commit) } } label: {
            Label("Ab hier interaktiv bearbeiten …", systemImage: "list.bullet.indent")
        }
        Button { revertTarget = commit } label: { Label("Revert …", systemImage: "arrow.uturn.backward") }
        Button(role: .destructive) { resetTarget = commit } label: {
            Label("Branch hierher zurücksetzen …", systemImage: "arrow.counterclockwise")
        }
    }
}

struct CommitRow: View {
    let commit: CommitInfo
    let labels: [String]
    let isHead: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(isHead ? Color.accentColor : Color.secondary.opacity(0.4))
                    .frame(width: 12, height: 12)
                if commit.isMerge {
                    Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 18, height: 18)
                }
            }
            .frame(width: 20)
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 4) {
                if !labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(labels, id: \.self) { label in
                                Text(verbatim: label)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .glassEffect(.regular.tint(Color.accentColor.opacity(0.2)), in: .capsule)
                            }
                        }
                    }
                }
                Text(commit.summary)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(commit.authorName)
                    Text("·")
                    Text(commit.date.relativeDescription)
                    Spacer()
                    Text(commit.shortID)
                        .monospaced()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
