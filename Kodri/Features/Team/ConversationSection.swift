import SwiftUI

/// Kommentare eines Issues oder Pull Requests mit Feld zum Antworten.
struct ConversationSection: View {
    let comments: [ForgeComment]
    @Binding var draft: String
    let isDisabled: Bool
    let onSend: () async -> Void

    var body: some View {
        Section("Unterhaltung (\(comments.count))") {
            ForEach(comments) { CommentRow(comment: $0) }
            HStack(alignment: .bottom) {
                TextField("Kommentar schreiben", text: $draft, axis: .vertical).lineLimit(1...6)
                Button("Senden", systemImage: "arrow.up.circle.fill") { Task { await onSend() } }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .disabled(isDisabled || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}
