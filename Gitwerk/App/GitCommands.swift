import SwiftUI

/// Das gerade aktive Repository – für Menübefehle auf dem Mac und dem iPad (Menüleiste und ⌘-Übersicht).
struct RepositoryModelFocusKey: FocusedValueKey {
    typealias Value = RepositoryModel
}

extension FocusedValues {
    var repositoryModel: RepositoryModel? {
        get { self[RepositoryModelFocusKey.self] }
        set { self[RepositoryModelFocusKey.self] = newValue }
    }
}

/// Menü „Git“ in der Menüleiste (Mac und iPad) mit Tastaturkürzeln.
struct GitCommands: Commands {
    let settings: AppSettings
    @FocusedValue(\.repositoryModel) private var model

    private var canSync: Bool {
        guard let model else { return false }
        return !model.isBusy && !model.remotes.isEmpty
    }

    var body: some Commands {
        CommandMenu("Git") {
            Button("Commit …") {
                model?.requestCommitComposer = true
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(model == nil)

            Divider()

            Button("Fetch") {
                guard let model else { return }
                Task { await model.fetch() }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(!canSync)

            Button("Pull") {
                guard let model else { return }
                let identity = settings.identity
                let rebase = settings.pullWithRebase
                Task { await model.pull(identity: identity, rebase: rebase) }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(!canSync)

            Button("Push") {
                guard let model else { return }
                Task { await model.push() }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!canSync)

            Divider()

            Button("Aktualisieren") {
                guard let model else { return }
                Task { await model.refresh() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model == nil)
        }
    }
}
