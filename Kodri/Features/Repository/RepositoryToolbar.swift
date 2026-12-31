import SwiftUI

/// Titel in der Navigationsleiste: Projektname, darunter der Branch. Antippen wechselt den Branch.
struct RepositoryTitleMenu: View {
    let model: RepositoryModel
    let onNewBranch: () -> Void

    var body: some View {
        Menu {
            Section("Branch wechseln") {
                ForEach(model.localBranches) { branch in
                    Button {
                        Task { await model.checkout(branch) }
                    } label: {
                        Label(branch.name, systemImage: branch.isHead ? "checkmark" : "arrow.triangle.branch")
                    }
                    .disabled(branch.isHead)
                }
            }
            Button("Neuer Branch", systemImage: "plus", action: onNewBranch)
                .disabled(model.head.isUnborn)
        } label: {
            VStack(spacing: 1) {
                Text(model.name)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Text(branchLine)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .imageScale(.small)
                }
                .font(.rowDetail)
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityLabel("\(model.name), Branch \(branchLine)")
        .accessibilityHint("Branch wechseln")
    }

    private var branchLine: String {
        guard let state = model.head.state.label else { return model.head.displayName }
        return "\(model.head.displayName) · \(state)"
    }
}

/// Ein Knopf für den nächsten sinnvollen Schritt:
/// Pull, wenn es Neues gibt · Push, wenn eigene Commits warten · sonst Fetch.
struct RepositorySyncButton: View {
    let model: RepositoryModel
    let onTargets: () -> Void
    @Environment(\.appSettings) private var settings

    private enum Action {
        case addTarget, publish, pull(Int), push(Int), fetch
    }

    private var action: Action {
        let head = model.head
        if model.remotes.isEmpty { return .addTarget }
        if head.upstream == nil, head.branchName != nil, !head.isUnborn { return .publish }
        if head.behind > 0 { return .pull(head.behind) }
        if head.ahead > 0 { return .push(head.ahead) }
        return .fetch
    }

    var body: some View {
        let action = self.action
        Button(title(for: action), systemImage: symbol(for: action)) {
            perform(action)
        }
        .badge(count(for: action))
        .disabled(model.isBusy)
        .help(title(for: action))
    }

    private func perform(_ action: Action) {
        switch action {
        case .addTarget:
            onTargets()
        case .publish, .push:
            Task { await model.push() }
        case .pull:
            Task { await model.pull(identity: settings.identity, rebase: settings.pullWithRebase) }
        case .fetch:
            Task { await model.fetch() }
        }
    }

    private func count(for action: Action) -> Int {
        switch action {
        case .pull(let count), .push(let count): return count
        case .addTarget, .publish, .fetch: return 0
        }
    }

    private func symbol(for action: Action) -> String {
        switch action {
        case .addTarget: return "icloud.slash"
        case .publish: return "icloud.and.arrow.up"
        case .pull: return "arrow.down"
        case .push: return "arrow.up"
        case .fetch: return "arrow.triangle.2.circlepath"
        }
    }

    private func title(for action: Action) -> String {
        switch action {
        case .addTarget: return String(localized: "Sync-Ziel festlegen")
        case .publish: return String(localized: "Branch veröffentlichen")
        case .pull(let count): return count == 1 ? String(localized: "1 Commit holen") : String(localized: "\(count) Commits holen")
        case .push(let count): return count == 1 ? String(localized: "1 Commit hochladen") : String(localized: "\(count) Commits hochladen")
        case .fetch: return String(localized: "Nach Neuem suchen")
        }
    }
}
