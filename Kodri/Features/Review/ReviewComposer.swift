import SwiftUI

/// Kommentar zu einer Zeile schreiben, ändern oder auf eine Unterhaltung antworten.
struct ReviewComposer: View {
    let session: ReviewSession
    let composition: PullRequestReviewView.Composition
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSending = false
    @State private var error: String?
    @FocusState private var isFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isReply: Bool { if case .reply = composition.mode { true } else { false } }

    /// Ersatzvorschläge gehen nur für Zeilen, die es im neuen Stand gibt. Gitea kennt sie nicht.
    private var canSuggest: Bool {
        guard let line = composition.line, !isReply, session.client.repo.kind != .gitea else { return false }
        return line.kind == .addition || line.kind == .context
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let line = composition.line {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(line.content.withoutCarriageReturn).font(.code).padding(10)
                    }
                    .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 10))
                }
                TextEditor(text: $text)
                    .focused($isFocused)
                    .scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(isReply ? String(localized: "Antwort") : String(localized: "Kommentar"))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.deleted)
                }
                if canSuggest {
                    Button("Änderung vorschlagen", systemImage: "plus.forwardslash.minus", action: insertSuggestion)
                        .font(.note)
                        .buttonStyle(.bordered)
                        .disabled(text.contains("```suggestion"))
                }
            }
            .padding()
            .navigationTitle((composition.fileName as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button(isReply ? String(localized: "Senden") : String(localized: "Merken")) { Task { await finish() } }.disabled(trimmed.isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if case .edit(let draft) = composition.mode { text = draft.body }
            isFocused = true
        }
    }

    private func insertSuggestion() {
        guard let line = composition.line else { return }
        let block = "```suggestion\n\(line.content.withoutCarriageReturn)\n```"
        text = trimmed.isEmpty ? block : trimmed + "\n\n" + block
    }

    private func finish() async {
        switch composition.mode {
        case .new(let anchor):
            session.drafts.append(ReviewDraft(anchor: anchor, body: trimmed))
        case .edit(let draft):
            if let index = session.drafts.firstIndex(where: { $0.id == draft.id }) { session.drafts[index].body = trimmed }
        case .reply(let thread):
            isSending = true
            defer { isSending = false }
            do { try await session.reply(to: thread, body: trimmed) } catch {
                self.error = error.localizedDescription
                return
            }
        }
        dismiss()
    }
}

/// Abschluss des Reviews: Urteil, Zusammenfassung und alle gesammelten Kommentare.
struct SubmitReviewView: View {
    let session: ReviewSession
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var verdict: ReviewVerdict = .comment
    @State private var summary = ""
    @State private var isSending = false
    @State private var error: String?

    private var trimmed: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSend: Bool {
        switch verdict {
        case .approve: true
        case .comment: !trimmed.isEmpty || !session.drafts.isEmpty
        // GitHub verlangt hier immer eine Begründung.
        case .requestChanges: !trimmed.isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Urteil", selection: $verdict) {
                        ForEach(session.isOwn ? [.comment] : ReviewVerdict.allCases) { item in
                            Label(item.label, systemImage: item.systemImage).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } footer: {
                    if session.isOwn { Text("Deinen eigenen Pull Request kannst du nur kommentieren.") }
                }
                Section {
                    TextField(verdict == .requestChanges ? String(localized: "Was soll geändert werden?") : String(localized: "Zusammenfassung (optional)"),
                              text: $summary, axis: .vertical)
                        .lineLimit(3...10)
                }
                if !session.drafts.isEmpty {
                    Section("Kommentare (\(session.drafts.count))") {
                        ForEach(session.drafts) { draft in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\((draft.anchor.path as NSString).lastPathComponent), Zeile \(draft.anchor.line)")
                                    .font(.rowDetail).foregroundStyle(.secondary)
                                Text(draft.body).font(.note).lineLimit(3)
                            }
                        }
                        .onDelete { session.drafts.remove(atOffsets: $0) }
                    }
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.deleted) }
                }
            }
            .navigationTitle("Review abschicken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending { ProgressView() } else { Button("Abschicken") { Task { await send() } }.disabled(!canSend) }
                }
            }
        }
        .interactiveDismissDisabled(isSending)
    }

    private func send() async {
        isSending = true
        defer { isSending = false }
        do {
            try await session.submit(verdict: verdict, body: trimmed)
            dismiss()
            onDone()
        } catch {
            // Entwürfe bleiben gespeichert, man kann es später noch einmal versuchen.
            self.error = error.localizedDescription + String(localized: " Deine Kommentare bleiben gespeichert.")
        }
    }
}
