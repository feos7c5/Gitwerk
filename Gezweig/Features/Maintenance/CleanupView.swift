import SwiftUI

/// Findet, was weg kann. Gelöscht wird nur, was ausgewählt und bestätigt ist.
struct CleanupView: View {
    let model: RepositoryModel
    @State private var report: CleanupReport?
    @State private var branches: Set<String> = []
    @State private var stashes: Set<Int> = []
    @State private var isLoading = true
    @State private var confirm = false

    private var isClean: Bool {
        guard let report else { return true }
        return report.mergedBranches.isEmpty && report.stashes.isEmpty && report.largeFiles.isEmpty
    }

    var body: some View {
        List {
            if let report {
                if !report.mergedBranches.isEmpty {
                    Section {
                        ForEach(report.mergedBranches) { branch in
                            row(branch.name, detail: nil, isOn: branches.contains(branch.name)) {
                                branches.formSymmetricDifference([branch.name])
                            }
                        }
                    } header: {
                        Text("Übernommene Branches")
                    } footer: {
                        Text("Alle Commits stecken schon im Hauptbranch. Auf dem Server bleiben die Branches erhalten.")
                    }
                }
                if !report.stashes.isEmpty {
                    Section("Stashes") {
                        ForEach(report.stashes) { item in
                            row(item.stash.message, detail: item.date?.relativeDescription, isOn: stashes.contains(item.stash.index)) {
                                stashes.formSymmetricDifference([item.stash.index])
                            }
                        }
                    }
                }
                if !report.largeFiles.isEmpty {
                    Section {
                        ForEach(report.largeFiles) { file in
                            LabeledContent {
                                Text(Int64(file.size).formatted(.byteCount(style: .file)))
                            } label: {
                                Text(file.path ?? String(file.sha.prefix(8))).lineLimit(1).truncationMode(.head)
                            }
                        }
                    } header: {
                        Text("Größte Dateien im Verlauf")
                    } footer: {
                        Text("Nur zur Info. Solche Dateien sind mit Git LFS besser aufgehoben.")
                    }
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if isClean {
                ContentUnavailableView("Alles aufgeräumt", systemImage: "sparkles")
            }
        }
        .navigationTitle("Aufräumen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Löschen", systemImage: "trash") { confirm = true }
                    .disabled((branches.isEmpty && stashes.isEmpty) || model.isBusy)
            }
        }
        .alert("Auswahl löschen?", isPresented: $confirm) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) { Task { await clean() } }
        } message: {
            Text(summary)
        }
        .task { await load() }
    }

    private var summary: String {
        var parts: [String] = []
        if !branches.isEmpty { parts.append(branches.count == 1 ? "1 Branch" : "\(branches.count) Branches") }
        if !stashes.isEmpty { parts.append(stashes.count == 1 ? "1 Stash" : "\(stashes.count) Stashes") }
        return parts.joined(separator: " und ") + (stashes.isEmpty ? "." : ". Gelöschte Stashes sind endgültig weg.")
    }

    private func row(_ title: String, detail: String?, isOn: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2)
                    if let detail { Text(detail).font(.rowDetail).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func load() async {
        report = await model.cleanupReport()
        branches = Set(report?.mergedBranches.map(\.name) ?? [])
        stashes = []
        isLoading = false
    }

    private func clean() async {
        guard let report else { return }
        // Von hinten nach vorn: Beim Löschen rutschen die folgenden Stashes nach.
        for item in report.stashes.sorted(by: { $0.stash.index > $1.stash.index }) where stashes.contains(item.stash.index) {
            await model.dropStash(item.stash)
        }
        let selected = report.mergedBranches.filter { branches.contains($0.name) }
        if !selected.isEmpty { await model.deleteBranches(selected) }
        await load()
    }
}
