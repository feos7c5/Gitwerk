import SwiftUI

struct CommitDetailView: View {
    let model: RepositoryModel
    let commit: CommitInfo

    @State private var files: [FileDiff] = []
    @State private var isLoading = true

    var body: some View {
        withToolbar(detailList)
    }

    private var detailList: some View {
        List {
            Section {
                infoSection
            }
            Section {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ForEach(files) { file in
                        fileRow(file)
                    }
                }
            } header: {
                if !isLoading {
                    Text(filesHeader)
                }
            }
        }
    }

    private var filesHeader: String {
        let adds = files.reduce(0) { $0 + $1.additions }
        let dels = files.reduce(0) { $0 + $1.deletions }
        return String(localized: "\(files.count) Dateien · +\(adds) −\(dels)")
    }

    private var authorText: String { "\(commit.authorName) <\(commit.authorEmail)>" }
    private var shareText: String { "\(commit.id)\n\n\(commit.message)" }

    private var parentTitle: String { commit.parentIDs.count > 1 ? "Parents" : "Parent" }

    private var infoSection: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                Text(commit.summary)
                    .font(.detailTitle)
                if !commit.body.isEmpty {
                    Text(commit.body)
                        .font(.note)
                        .foregroundStyle(.secondary)
                }
            }
            LabeledContent("Autor", value: authorText)
            LabeledContent("Datum", value: commit.date.formatted(date: .abbreviated, time: .shortened))
            if commit.committerName != commit.authorName {
                LabeledContent("Committer", value: commit.committerName)
            }
            LabeledContent("SHA") {
                Button {
                    UIPasteboard.general.string = commit.id
                    model.show(message: String(localized: "SHA kopiert."))
                } label: {
                    SHAChip(sha: commit.id)
                }
                .buttonStyle(.plain)
            }
            if !commit.parentIDs.isEmpty {
                LabeledContent(parentTitle) {
                    HStack {
                        ForEach(commit.parentIDs, id: \.self) { parent in
                            SHAChip(sha: parent)
                        }
                    }
                }
            }
        }
        .textSelection(.enabled)
    }

    private func fileRow(_ file: FileDiff) -> some View {
        let name = (file.newPath as NSString).lastPathComponent
        return NavigationLink(value: RepositoryRoute.fileDiff(file, title: name)) {
            HStack(spacing: 10) {
                StatusBadge(kind: file.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(file.displayPath)
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer()
                Group {
                    if file.isBinary {
                        Text("binär").foregroundStyle(.secondary)
                    } else {
                        Text("+\(file.additions)").foregroundStyle(Theme.added)
                        Text("−\(file.deletions)").foregroundStyle(Theme.deleted)
                    }
                }
                .font(.rowDetail.monospacedDigit())
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle(commit.shortID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AIActionButton(title: String(localized: "Einfach erklärt"), compact: true) {
                        try await AIAssistant.explain(diffs: files, title: commit.summary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: shareText)
                }
            }
            .task {
                files = await model.diff(forCommit: commit.id)
                isLoading = false
            }
    }
}
