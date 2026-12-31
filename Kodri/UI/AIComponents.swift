import SwiftUI

/// Knopf „✨ …“, der eine KI-Antwort erzeugt und in einem Blatt anzeigt.
struct AIActionButton: View {
    let title: String
    var compact = false
    let action: () async throws -> String

    @State private var isWorking = false
    @State private var result: AIResult?

    struct AIResult: Identifiable {
        let id = UUID()
        let text: String
        let isError: Bool
    }

    var body: some View {
        Button {
            run()
        } label: {
            if isWorking {
                ProgressView().controlSize(.small)
            } else if compact {
                Image(systemName: "sparkles")
            } else {
                Label(title, systemImage: "sparkles")
            }
        }
        .disabled(isWorking)
        .accessibilityLabel(title)
        .sheet(item: $result) { result in
            AIResultSheet(title: title, text: result.text, isError: result.isError)
        }
    }

    private func run() {
        guard AIAssistant.isAvailable else {
            result = AIResult(text: AIAssistant.unavailableReason ?? String(localized: "KI nicht verfügbar."), isError: true)
            return
        }
        isWorking = true
        Task {
            do {
                let text = try await action()
                result = AIResult(text: text, isError: false)
            } catch {
                result = AIResult(text: error.localizedDescription, isError: true)
            }
            isWorking = false
        }
    }
}

struct AIResultSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let text: String
    let isError: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(isError ? String(localized: "Nicht möglich") : String(localized: "Auf deinem Gerät erstellt – nichts hat dein iPhone verlassen."),
                          systemImage: isError ? "exclamationmark.triangle" : "lock.shield")
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                    Text(text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background((isError ? Theme.deleted : Color.purple).opacity(0.1), in: .rect(cornerRadius: 18))
                }
                .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", role: .close) { dismiss() }
                }
                if !isError {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { UIPasteboard.general.string = text } label: { Label("Kopieren", systemImage: "doc.on.doc") }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
