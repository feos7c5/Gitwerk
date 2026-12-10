import SwiftUI

/// Leiste oben im Projekt: aktueller Branch, ein „schlauer“ Sync-Knopf und Commit.
/// Der Sync-Knopf zeigt immer genau den nächsten sinnvollen Schritt:
/// Pull, wenn es Neues gibt · Push, wenn eigene Commits warten · sonst Fetch.
struct RepositoryStatusBar: View {
    let model: RepositoryModel
    let onCommit: () -> Void
    let onTargets: () -> Void

    @Environment(\.appSettings) private var settings
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showNewBranch = false
    @State private var newBranchName = ""

    private var isCompact: Bool { sizeClass == .compact }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                branchMenu
                if !model.remotes.isEmpty {
                    targetMenu
                }
                syncButton
                    .coachMarkTarget("sync")
                Spacer(minLength: 0)
                if model.status.count > 0 {
                    commitButton
                }
            }
        }
        .padding(.horizontal, isCompact ? 12 : 16)
        .padding(.vertical, 8)
        .alert("Neuer Branch", isPresented: $showNewBranch) {
            TextField("Name, z. B. neue-funktion", text: $newBranchName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") { createBranch() }
        } message: {
            Text("Zweigt vom aktuellen Stand ab und wechselt gleich dorthin.")
        }
    }

    // MARK: Branch

    private var localBranches: [BranchInfo] {
        model.branches.filter { !$0.isRemote }
    }

    private var branchCaption: String {
        model.head.state.label ?? "Aktueller Branch"
    }

    private var branchMenu: some View {
        Menu {
            Section("Branch wechseln") {
                ForEach(localBranches) { branch in
                    Button {
                        Task { await model.checkout(branch) }
                    } label: {
                        Label(branch.name, systemImage: branch.isHead ? "checkmark" : "arrow.triangle.branch")
                    }
                    .disabled(branch.isHead)
                }
            }
            Divider()
            Button {
                newBranchName = ""
                showNewBranch = true
            } label: {
                Label("Neuer Branch …", systemImage: "plus")
            }
        } label: {
            StatusTileLabel(symbol: "arrow.triangle.branch",
                            caption: branchCaption,
                            title: model.head.displayName,
                            showsChevron: true,
                            isCompact: isCompact)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
        .disabled(model.isBusy)
        .accessibilityLabel("Aktueller Branch: \(model.head.displayName)")
    }

    private func createBranch() {
        let name = newBranchName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        guard !name.isEmpty else { return }
        Task { await model.createBranch(name: name, from: nil, checkout: true) }
    }

    // MARK: Sync

    private enum SyncAction {
        case addRemote, publish, pull(Int), push(Int), fetch
    }

    // MARK: Ziel

    private var targetInfo: SyncTargetInfo? {
        guard let name = model.syncTarget, let remote = model.remotes.first(where: { $0.name == name }) else { return nil }
        return SyncTargetInfo(remoteURL: remote.url)
    }

    /// Wohin synchronisiert wird – pro Projekt umschaltbar.
    private var targetMenu: some View {
        Menu {
            Section("Synchronisieren mit") {
                ForEach(model.remotes) { remote in
                    targetButton(remote)
                }
            }
            Divider()
            Button(action: onTargets) {
                Label("Sync-Ziele verwalten …", systemImage: "slider.horizontal.3")
            }
        } label: {
            StatusTileLabel(symbol: targetInfo?.symbol ?? "questionmark",
                            caption: model.mirrorTargets.isEmpty ? "Ziel" : "Ziel · + Backup",
                            title: targetInfo?.title ?? "Ziel wählen",
                            showsChevron: true,
                            isCompact: isCompact,
                            iconOnly: isCompact)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
        .disabled(model.isBusy)
        .accessibilityLabel("Sync-Ziel: \(targetInfo?.title ?? "keins")")
    }

    private func targetButton(_ remote: RemoteInfo) -> some View {
        let info = SyncTargetInfo(remoteURL: remote.url)
        let isCurrent = model.syncTarget == remote.name
        return Button {
            Task { await model.setSyncTarget(remote.name) }
        } label: {
            Label("\(info.title) (\(remote.name))", systemImage: isCurrent ? "checkmark" : info.symbol)
        }
        .disabled(isCurrent)
    }

    private var syncAction: SyncAction {
        let head = model.head
        if model.remotes.isEmpty { return .addRemote }
        if head.upstream == nil, head.branchName != nil, !head.isUnborn { return .publish }
        if head.behind > 0 { return .pull(head.behind) }
        if head.ahead > 0 { return .push(head.ahead) }
        return .fetch
    }

    private var syncButton: some View {
        let action = syncAction
        return Button {
            perform(action)
        } label: {
            TimelineView(.periodic(from: .now, by: 60)) { _ in
                StatusTileLabel(symbol: symbol(for: action),
                                caption: caption(for: action),
                                title: title(for: action),
                                showsChevron: false,
                                isCompact: isCompact,
                                isBusy: model.isBusy)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isHighlighted(action) ? Color.white : Color.primary)
        .glassEffect(glass(for: action), in: .rect(cornerRadius: 14))
        .disabled(model.isBusy)
        .contextMenu { syncMenu }
    }

    @ViewBuilder
    private var syncMenu: some View {
        if !model.remotes.isEmpty {
            Button { Task { await model.fetch() } } label: {
                Label("Fetch", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { Task { await model.pull(identity: settings.identity, rebase: settings.pullWithRebase) } } label: {
                Label("Pull", systemImage: "arrow.down")
            }
            Button { Task { await model.push() } } label: {
                Label("Push", systemImage: "arrow.up")
            }
        }
    }

    private func perform(_ action: SyncAction) {
        switch action {
        case .addRemote:
            onTargets()
        case .publish, .push:
            Task { await model.push() }
        case .pull:
            Task { await model.pull(identity: settings.identity, rebase: settings.pullWithRebase) }
        case .fetch:
            Task { await model.fetch() }
        }
    }

    private func isHighlighted(_ action: SyncAction) -> Bool {
        switch action {
        case .pull, .push, .publish: true
        case .fetch, .addRemote: false
        }
    }

    private func glass(for action: SyncAction) -> Glass {
        isHighlighted(action)
            ? .regular.tint(Color.accentColor).interactive()
            : .regular.interactive()
    }

    private func symbol(for action: SyncAction) -> String {
        switch action {
        case .addRemote: "server.rack"
        case .publish: "icloud.and.arrow.up"
        case .pull: "arrow.down"
        case .push: "arrow.up"
        case .fetch: "arrow.triangle.2.circlepath"
        }
    }

    private func title(for action: SyncAction) -> String {
        switch action {
        case .addRemote: isCompact ? "Ziel festlegen" : "Sync-Ziel festlegen"
        case .publish: "Veröffentlichen"
        case .pull(let count): "Pull · \(count)"
        case .push(let count): "Push · \(count)"
        case .fetch: "Fetch"
        }
    }

    private func caption(for action: SyncAction) -> String {
        switch action {
        case .addRemote: "Wohin soll gesichert werden?"
        case .publish: "Branch zum ersten Mal hochladen"
        case .pull(let count): count == 1 ? "1 neuer Commit" : "\(count) neue Commits"
        case .push(let count): count == 1 ? "1 Commit hochladen" : "\(count) Commits hochladen"
        case .fetch: lastFetchText
        }
    }

    private var lastFetchText: String {
        let path = model.url.appendingPathComponent(".git/FETCH_HEAD").path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        guard let date = attributes?[.modificationDate] as? Date else { return "Nach Neuem suchen" }
        if Date().timeIntervalSince(date) < 60 { return "Gerade eben geprüft" }
        return "Zuletzt " + Self.relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .full
        return formatter
    }()

    // MARK: Commit

    private var commitButton: some View {
        Button(action: onCommit) {
            StatusTileLabel(symbol: "checkmark.circle",
                            caption: model.status.count == 1 ? "1 Änderung" : "\(model.status.count) Änderungen",
                            title: "Commit",
                            showsChevron: false,
                            isCompact: isCompact)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
        .disabled(model.isBusy)
    }
}

/// Inhalt einer Kachel: Symbol, kleine Beschriftung oben, Titel darunter.
private struct StatusTileLabel: View {
    let symbol: String
    let caption: String
    let title: String
    let showsChevron: Bool
    let isCompact: Bool
    var iconOnly = false
    var isBusy = false

    var body: some View {
        HStack(spacing: 10) {
            icon
            if !iconOnly {
                texts
            }
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompact ? 8 : 7)
        .frame(minHeight: 40)
        .contentShape(.rect(cornerRadius: 14))
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !isCompact {
                Text(caption)
                    .font(.caption2)
                    .opacity(0.7)
                    .lineLimit(1)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if isBusy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 18)
        } else {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 18)
        }
    }
}
