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
        return "\(files.count) Dateien · +\(adds) −\(dels)"
    }

    private var authorText: String { "\(commit.authorName) <\(commit.authorEmail)>" }
    private var shareText: String { "\(commit.id)\n\n\(commit.message)" }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(commit.summary)
                .font(.title3.weight(.semibold))
            if !commit.body.isEmpty {
                Text(commit.body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Divider()
            infoRow("Autor", authorText)
            infoRow("Datum", commit.date.formatted(date: .abbreviated, time: .shortened))
            if commit.committerName != commit.authorName {
                infoRow("Committer", commit.committerName)
            }
            HStack {
                Text("SHA").foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = commit.id
                    model.show(message: "SHA kopiert.")
                } label: {
                    SHAChip(sha: commit.id)
                }
                .buttonStyle(.plain)
            }
            if !commit.parentIDs.isEmpty {
                HStack {
                    Text(commit.parentIDs.count > 1 ? "Parents" : "Parent").foregroundStyle(.secondary)
                    Spacer()
                    ForEach(commit.parentIDs, id: \.self) { parent in
                        SHAChip(sha: parent)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 6)
    }

    private func fileRow(_ file: FileDiff) -> some View {
        let name = (file.newPath as NSString).lastPathComponent
        return NavigationLink(value: RepositoryRoute.fileDiff(file, title: name)) {
            HStack(spacing: 10) {
                StatusBadge(kind: file.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(file.displayPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer()
                if file.isBinary {
                    Text("binär").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("+\(file.additions)").foregroundStyle(Theme.added)
                    Text("−\(file.deletions)").foregroundStyle(Theme.deleted)
                }
            }
            .font(.subheadline.monospacedDigit())
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle(commit.shortID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AIActionButton(title: "Einfach erklärt", compact: true) {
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

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
