import SwiftUI

/// Details eines Issues mit Kommentaren.
struct IssueDetailView: View {
    let model: RepositoryModel
    @State var issue: ForgeIssue
    @State private var comments: [ForgeComment] = []
    @State private var newComment = ""
    @State private var isWorking = false
    @State private var error: String?

    var body: some View {
        withToolbar(listContent)
    }

    private var isOpen: Bool { issue.state == .open }

    private var listContent: some View {
        List {
            headerSection

            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote) }
            }

            conversationSection
            stateSection
        }
    }

    private var stateBadge: some View {
        Label(isOpen ? "Offen" : "Erledigt",
              systemImage: isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(isOpen ? Color.green : Color.purple, in: .capsule)
    }

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    stateBadge
                    ForEach(issue.labels, id: \.self) { label in
                        Text(label).font(.caption)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: .capsule)
                    }
                }
                Text(issue.title).font(.title3.weight(.semibold))
                Text("#\(issue.number) · \(issue.author)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !issue.body.isEmpty {
                    Divider()
                    MarkdownText(issue.body).font(.subheadline)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var canSendComment: Bool {
        !newComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking
    }

    private var conversationSection: some View {
        Section("Unterhaltung (\(comments.count))") {
            ForEach(comments) { CommentRow(comment: $0) }
            HStack(alignment: .bottom) {
                TextField("Kommentar schreiben …", text: $newComment, axis: .vertical)
                    .lineLimit(1...6)
                Button {
                    Task { await sendComment() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(!canSendComment)
            }
        }
    }

    private var stateSection: some View {
        let role: ButtonRole? = isOpen ? .destructive : nil
        return Section {
            Button(role: role) {
                Task { await toggleState() }
            } label: {
                Label(isOpen ? "Als erledigt schließen" : "Wieder öffnen",
                      systemImage: isOpen ? "checkmark.circle" : "arrow.uturn.backward.circle")
            }
        }
    }

    private func withToolbar(_ content: some View) -> some View {
        content
            .navigationTitle("#\(issue.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let url = issue.webURL {
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .disabled(isWorking)
    }

    private func load() async {
        guard let client = model.team.client else { return }
        do {
            comments = try await client.issueComments(issue.number)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func sendComment() async {
        guard let client = model.team.client else { return }
        let text = newComment.trimmingCharacters(in: .whitespacesAndNewlines)
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.comment(onIssue: issue.number, body: text)
            newComment = ""
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggleState() async {
        guard let client = model.team.client else { return }
        let open = issue.state != .open
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.setIssue(issue.number, open: open)
            issue = ForgeIssue(number: issue.number, title: issue.title, body: issue.body, author: issue.author,
                               state: open ? .open : .closed, labels: issue.labels, createdAt: issue.createdAt,
                               webURL: issue.webURL, commentCount: issue.commentCount)
            model.show(message: open ? "Issue wieder geöffnet." : "Issue geschlossen.")
            await model.team.loadIssues()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
