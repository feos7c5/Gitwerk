import SwiftUI

/// Auswahl von Labels, Personen oder einem Meilenstein.
struct ForgeOptionPicker: View {
    let title: String
    /// Namen der gerade gesetzten Einträge.
    let current: [String]
    var allowsMultiple = true
    let load: () async throws -> [ForgeOption]
    let save: ([ForgeOption]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options: [ForgeOption] = []
    @State private var selected: Set<ForgeOption> = []
    @State private var search = ""
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var error: String?

    private var visible: [ForgeOption] {
        search.isEmpty ? options : options.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.deleted) }
                }
                ForEach(visible) { option in
                    Button { toggle(option) } label: { row(option) }
                        .accessibilityAddTraits(selected.contains(option) ? .isSelected : [])
                }
            }
            .searchable(text: $search, prompt: "Suchen")
            .overlay {
                if isLoading {
                    ProgressView()
                } else if options.isEmpty, error == nil {
                    ContentUnavailableView("Nichts zur Auswahl", systemImage: "tray", description: Text("Lege Einträge im Browser an."))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView() } else { Button("Sichern") { Task { await store() } }.disabled(isLoading || options.isEmpty) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving)
        .task { await fetch() }
    }

    private func row(_ option: ForgeOption) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selected.contains(option) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected.contains(option) ? Color.primary : Color.secondary)
            if let color = option.color {
                Circle().fill(Color(light: color, dark: color)).frame(width: 12, height: 12)
            }
            Text(option.name)
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private func toggle(_ option: ForgeOption) {
        if selected.contains(option) {
            selected.remove(option)
        } else if allowsMultiple {
            selected.insert(option)
        } else {
            selected = [option]
        }
    }

    private func fetch() async {
        defer { isLoading = false }
        do {
            options = try await load().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let names = Set(current.map { $0.lowercased() })
            selected = Set(options.filter { names.contains($0.name.lowercased()) })
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func store() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await save(options.filter(selected.contains))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Zeile „Labels: bug, ui“, die zur Auswahl führt.
struct ForgeOptionRow: View {
    let title: String
    let systemImage: String
    let values: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Label(title, systemImage: systemImage)
                Spacer(minLength: 12)
                Text(values.isEmpty ? String(localized: "Keine") : values.joined(separator: ", "))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
    }
}
