import SwiftUI

/// Details eines Issues mit Kommentaren.
struct IssueDetailView: View {
    let model: RepositoryModel
    @State var issue: ForgeIssue
    @State private var comments: [ForgeComment] = []
    @State private var newComment = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var editing: Field?

    private enum Field: String, Identifiable {
        case labels, assignees, milestone
        var id: String { rawValue }
    }

    var body: some View {
        withToolbar(listContent)
    }

    private var isOpen: Bool { issue.state == .open }

    private var listContent: some View {
        List {
            headerSection

            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.deleted).font(.note) }
            }

            if model.team.client?.isAuthenticated ?? false { fieldsSection }
            conversationSection
            stateSection
        }
    }

    private var stateBadge: some View {
        Label(isOpen ? String(localized: "Offen") : String(localized: "Erledigt"),
              systemImage: isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
            .font(.badge)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(isOpen ? Theme.added : Color.purple, in: .capsule)
    }

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    stateBadge
                    ForEach(issue.labels, id: \.self) { label in
                        Text(label).font(.badge)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.accent.opacity(0.15), in: .capsule)
                    }
                }
                Text(issue.title).font(.detailTitle)
                Text("#\(issue.number) · \(issue.author)")
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                if !issue.body.isEmpty {
                    Divider()
                    MarkdownText(issue.body).font(.note)
                }
            }
        }
    }

    private var fieldsSection: some View {
        Section {
            ForgeOptionRow(title: "Labels", systemImage: "tag", values: issue.labels) { editing = .labels }
            ForgeOptionRow(title: String(localized: "Zuständig"), systemImage: "person", values: issue.assignees) { editing = .assignees }
            ForgeOptionRow(title: String(localized: "Meilenstein"), systemImage: "flag", values: issue.milestone.map { [$0] } ?? []) { editing = .milestone }
        }
    }

    @ViewBuilder
    private func picker(_ field: Field) -> some View {
        if let client = model.team.client {
            let number = issue.number
            switch field {
            case .labels:
                ForgeOptionPicker(title: "Labels", current: issue.labels) { try await client.labels() } save: {
                    update(try await client.setLabels($0, issue: number))
                }
            case .assignees:
                ForgeOptionPicker(title: String(localized: "Zuständig"), current: issue.assignees) { try await client.members() } save: {
                    update(try await client.setAssignees($0, issue: number))
                }
            case .milestone:
                ForgeOptionPicker(title: String(localized: "Meilenstein"), current: issue.milestone.map { [$0] } ?? [], allowsMultiple: false) {
                    try await client.milestones()
                } save: {
                    update(try await client.setMilestone($0.first, issue: number))
                }
            }
        }
    }

    private func update(_ changed: ForgeIssue) {
        issue = changed
        Task { await model.team.loadIssues() }
    }

    private var canSendComment: Bool {
        !newComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking
    }

    private var conversationSection: some View {
        Section("Unterhaltung (\(comments.count))") {
            ForEach(comments) { CommentRow(comment: $0) }
            HStack(alignment: .bottom) {
                TextField("Kommentar schreiben", text: $newComment, axis: .vertical)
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
                Label(isOpen ? String(localized: "Als erledigt schließen") : String(localized: "Wieder öffnen"),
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
            .sheet(item: $editing) { picker($0) }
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
            issue.state = open ? .open : .closed
            model.show(message: open ? String(localized: "Issue wieder geöffnet.") : String(localized: "Issue geschlossen."))
            await model.team.loadIssues()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
