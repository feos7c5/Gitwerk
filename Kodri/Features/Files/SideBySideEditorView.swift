import SwiftUI

/// Datei bearbeiten und dabei live sehen, was sich seit dem letzten Commit geändert hat.
/// Hochkant stehen die Änderungen direkt im Code, bei genug Breite (Querformat, iPad, Mac)
/// alte und neue Fassung nebeneinander – beide Spalten scrollen gemeinsam.
struct SideBySideEditorView: View {
    let model: RepositoryModel
    let relativePath: String

    @State private var file = TextFile()
    @State private var original = ""
    @State private var changes = LineChanges()
    @State private var isLoaded = false
    @State private var proxy = CodeEditorProxy()

    private var fileURL: URL { model.url.appendingPathComponent(relativePath) }
    private var fileName: String { (relativePath as NSString).lastPathComponent }
    private var hasChanges: Bool { !changes.addedLines.isEmpty || changes.removed > 0 }

    var body: some View {
        withLifecycle(content)
    }

    @ViewBuilder
    private var content: some View {
        if isLoaded {
            GeometryReader { geometry in
                CodeEditor(text: $file.text, fileName: fileName,
                           comparison: CodeComparison(original: original, isSplit: geometry.size.width >= 600),
                           proxy: proxy,
                           location: CodeLocation(root: model.url, path: relativePath))
            }
        } else {
            ProgressView()
        }
    }

    private func withLifecycle(_ content: some View) -> some View {
        content
            .navigationTitle(fileName)
            .navigationSubtitle(summary)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Vorherige Änderung", systemImage: "chevron.up") { proxy.previousChange() }
                        .disabled(!hasChanges)
                    Button("Nächste Änderung", systemImage: "chevron.down") { proxy.nextChange() }
                        .disabled(!hasChanges)
                }
                if file.isDirty {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Sichern", systemImage: "checkmark") { save() }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.accent)
                            .keyboardShortcut("s", modifiers: .command)
                    }
                }
            }
            .task { await load() }
            .task(id: file.text) {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, isLoaded else { return }
                await updateChanges()
            }
            .onDisappear(perform: save)
    }

    private var summary: String {
        hasChanges ? String(localized: "+\(changes.addedLines.count) −\(changes.removed) seit Commit") : String(localized: "Keine Änderungen")
    }

    private func updateChanges() async {
        let old = original
        let new = file.text
        let result = await Task.detached { LineChanges(old: old, new: new) }.value
        guard !Task.isCancelled else { return }
        changes = result
    }

    private func load() async {
        guard !isLoaded else { return }
        if let head = model.commits.first?.id {
            original = await model.fileContent(path: relativePath, at: head) ?? ""
        }
        file.read((try? Data(contentsOf: fileURL)) ?? Data())
        isLoaded = true
        await updateChanges()
    }

    private func save() {
        do {
            if try file.save(to: fileURL) { model.filesChanged() }
        } catch {
            model.show(error)
        }
    }
}
