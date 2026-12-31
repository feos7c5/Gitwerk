import SwiftUI

struct BranchesView: View {
    @Environment(\.appSettings) private var settings
    let model: RepositoryModel

    @State private var showNewBranch = false
    @State private var newBranchName = ""
    @State private var checkoutNew = true
    @State private var renaming: BranchInfo?
    @State private var renameText = ""
    @State private var pendingDelete: BranchInfo?
    @State private var pendingMerge: BranchInfo?
    @State private var pendingRebase: BranchInfo?
    @State private var showNewTag = false
    @State private var tagName = ""
    @State private var tagMessage = ""
    @State private var pendingTagDelete: TagInfo?

    var body: some View {
        withDialogs(withAlerts(listContent))
    }

    private var listContent: some View {
        List {
            Section("Lokal") {
                if model.localBranches.isEmpty {
                    Label(emptyBranchText, systemImage: "arrow.triangle.branch")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.localBranches) { branch in
                    branchRow(branch)
                }
            }

            if !model.remoteBranches.isEmpty {
                Section("Remote") {
                    ForEach(model.remoteBranches) { branch in
                        branchRow(branch)
                    }
                }
            }

            Section {
                ForEach(model.tags) { tag in
                    tagRow(tag)
                }
            } header: {
                HStack {
                    Text("Tags")
                    Spacer()
                    Button("Neuer Tag") { tagName = ""; tagMessage = ""; showNewTag = true }
                        .textCase(nil)
                        .disabled(model.head.isUnborn)
                }
            } footer: {
                if !model.tags.isEmpty {
                    Text("Tags werden beim Push nicht automatisch übertragen.")
                }
            }
        }
    }

    private var emptyBranchText: String {
        if let name = model.head.branchName { return String(localized: "\(name) (noch ohne Commits)") }
        return String(localized: "Keine Branches")
    }

    private func deleteMessage(_ branch: BranchInfo) -> String {
        branch.upstream == nil
            ? String(localized: "Der Branch hat keinen Upstream – nicht gepushte Commits gehen verloren.")
            : String(localized: "Der Remote-Branch bleibt erhalten.")
    }

    private func tagRow(_ tag: TagInfo) -> some View {
        TagRowLabel(tag: tag)
            .swipeActions(allowsFullSwipe: false) {
                Button(role: .destructive) { pendingTagDelete = tag } label: { Label("Löschen", systemImage: "trash") }
                    .tint(.red)
            }
            .contextMenu {
                Button { UIPasteboard.general.string = tag.name } label: { Label("Name kopieren", systemImage: "doc.on.doc") }
                Button(role: .destructive) { pendingTagDelete = tag } label: { Label("Löschen", systemImage: "trash") }
            }
    }

    private func withAlerts(_ content: some View) -> some View {
        content
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newBranchName = ""
                    checkoutNew = true
                    showNewBranch = true
                } label: {
                    Label("Neuer Branch", systemImage: "plus")
                }
                .disabled(model.head.isUnborn)
            }
        }
        .alert("Neuer Branch", isPresented: $showNewBranch) {
            TextField("feature/neue-idee", text: $newBranchName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Abbrechen", role: .cancel) {}
            Button("Nur anlegen") {
                let name = newBranchName
                Task { await model.createBranch(name: name, from: nil, checkout: false) }
            }
            Button("Anlegen & auschecken") {
                let name = newBranchName
                Task { await model.createBranch(name: name, from: nil, checkout: true) }
            }
        } message: {
            Text("Ausgehend von \(model.head.displayName)")
        }
        .alert("Branch umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Abbrechen", role: .cancel) {}
            Button("Umbenennen") {
                if let branch = renaming {
                    let name = renameText
                    Task { await model.renameBranch(branch, to: name) }
                }
            }
        }
        .alert("Neuer Tag", isPresented: $showNewTag) {
            TextField("v1.0.0", text: $tagName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Nachricht (optional)", text: $tagMessage)
            Button("Abbrechen", role: .cancel) {}
            Button("Erstellen") {
                let name = tagName, message = tagMessage
                Task { await model.createTag(name: name, sha: nil, message: message, identity: settings.identity) }
            }
        } message: {
            Text("Tag auf \(model.head.displayName)")
        }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
        .alert("Branch löschen?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { branch in
            Button("Abbrechen", role: .cancel) {}
            Button("„\(branch.name)“ löschen", role: .destructive) { Task { await model.deleteBranch(branch) } }
        } message: { branch in
            Text(deleteMessage(branch))
        }
        .alert("Mergen?", isPresented: Binding(
            get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }
        ), presenting: pendingMerge) { branch in
            Button("Abbrechen", role: .cancel) {}
            Button("„\(branch.name)“ in „\(model.head.displayName)“ mergen") {
                Task { await model.merge(branch, identity: settings.identity) }
            }
        }
        .alert("Rebase?", isPresented: Binding(
            get: { pendingRebase != nil }, set: { if !$0 { pendingRebase = nil } }
        ), presenting: pendingRebase) { branch in
            Button("Abbrechen", role: .cancel) {}
            Button("„\(model.head.displayName)“ auf „\(branch.name)“ neu aufsetzen") {
                Task { await model.rebase(onto: branch, identity: settings.identity) }
            }
        } message: { _ in
            Text("Deine Commits werden neu angewendet. Bereits gepushte Commits erfordern danach einen Force-Push.")
        }
        .alert("Tag löschen?", isPresented: Binding(
            get: { pendingTagDelete != nil }, set: { if !$0 { pendingTagDelete = nil } }
        ), presenting: pendingTagDelete) { tag in
            Button("Abbrechen", role: .cancel) {}
            Button("„\(tag.name)“ löschen", role: .destructive) { Task { await model.deleteTag(tag) } }
        }
    }

    private func branchRow(_ branch: BranchInfo) -> some View {
        Button {
            if !branch.isHead { Task { await model.checkout(branch) } }
        } label: {
            BranchRowLabel(branch: branch)
        }
        .disabled(model.isBusy)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !branch.isRemote && !branch.isHead {
                Button(role: .destructive) { pendingDelete = branch } label: { Label("Löschen", systemImage: "trash") }
                    .tint(.red)
            }
            if !branch.isHead {
                Button { pendingMerge = branch } label: { Label("Mergen", systemImage: "arrow.triangle.merge") }
                    .tint(.indigo)
            }
        }
        .contextMenu { branchMenu(branch) }
    }

    @ViewBuilder
    private func branchMenu(_ branch: BranchInfo) -> some View {
        if !branch.isHead {
            Button { Task { await model.checkout(branch) } } label: {
                Label("Auschecken", systemImage: "arrow.uturn.right")
            }
            Button { pendingMerge = branch } label: {
                Label("In \(model.head.displayName) mergen", systemImage: "arrow.triangle.merge")
            }
            Button { pendingRebase = branch } label: {
                Label("\(model.head.displayName) auf \(branch.name) rebasen", systemImage: "arrow.triangle.branch")
            }
        }
        if !branch.isRemote {
            Button { renameText = branch.name; renaming = branch } label: {
                Label("Umbenennen", systemImage: "pencil")
            }
            upstreamButton(branch)
        }
        Button { UIPasteboard.general.string = branch.name } label: { Label("Name kopieren", systemImage: "doc.on.doc") }
        if !branch.isRemote && !branch.isHead {
            Divider()
            Button(role: .destructive) { pendingDelete = branch } label: { Label("Löschen", systemImage: "trash") }
        }
    }

    @ViewBuilder
    private func upstreamButton(_ branch: BranchInfo) -> some View {
        if branch.upstream != nil {
            Button { Task { await model.setUpstream(branch, upstream: nil) } } label: {
                Label("Upstream entfernen", systemImage: "link.badge.plus")
            }
        } else if let remote = model.remoteBranches.first(where: { $0.shortName == branch.name }) {
            Button { Task { await model.setUpstream(branch, upstream: remote.name) } } label: {
                Label("Upstream: \(remote.name)", systemImage: "link")
            }
        }
    }
}

private struct BranchRowLabel: View {
    let branch: BranchInfo

    private var symbol: String {
        branch.isRemote ? "cloud" : "arrow.triangle.branch"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(branch.name)
                        .fontWeight(branch.isHead ? .semibold : .regular)
                        .foregroundStyle(.primary)
                    AheadBehindView(ahead: branch.ahead, behind: branch.behind)
                }
                if let summary = branch.lastSummary {
                    Text(summary)
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                details
            }
            Spacer(minLength: 0)
            if branch.isHead {
                Image(systemName: "checkmark")
            }
        }
    }

    private var details: some View {
        HStack(spacing: 4) {
            if let upstream = branch.upstream {
                Image(systemName: "link")
                Text(upstream)
            }
            if let date = branch.lastDate {
                if branch.upstream != nil { Text("·") }
                Text(date.relativeDescription)
            }
        }
        .font(.rowMeta)
        .foregroundStyle(.tertiary)
    }
}

private struct TagRowLabel: View {
    let tag: TagInfo

    var body: some View {
        HStack {
            Image(systemName: "tag.fill")
                .foregroundStyle(.purple)
            Text(tag.name)
            Spacer()
            if let target = tag.targetID {
                SHAChip(sha: target)
            }
        }
    }
}
