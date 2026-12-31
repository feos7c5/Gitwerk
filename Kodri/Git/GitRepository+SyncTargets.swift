import Foundation
import libgit2

/// Sync-Ziele: pro Projekt festlegen, wohin synchronisiert wird (Server, Cloud-Dienst, Ordner …)
/// und welche Ziele bei jedem Push automatisch mitgesichert werden.
/// Gespeichert wird beides in der Konfiguration des jeweiligen Repositories.
extension GitRepository {
    static let syncTargetKey = "kodri.synctarget"

    private static func mirrorKey(_ remote: String) -> String {
        "remote.\(remote).kodrimirror"
    }

    /// Das gewählte Haupt-Ziel – nur, wenn es das Remote noch gibt.
    func configuredSyncTarget() -> String? {
        guard let name = configString(Self.syncTargetKey) else { return nil }
        return remotes().contains { $0.name == name } ? name : nil
    }

    func remoteURL(named name: String) -> String? {
        remotes().first { $0.name == name }?.url
    }

    func isMirror(_ remote: String) -> Bool {
        configString(Self.mirrorKey(remote)) == "true"
    }

    func mirrorRemoteNames() -> [String] {
        remotes().map(\.name).filter { isMirror($0) }
    }

    func setMirror(_ remote: String, enabled: Bool) throws {
        try setConfigString(Self.mirrorKey(remote), enabled ? "true" : nil)
    }

    /// Macht `name` zum Haupt-Ziel und verknüpft den aktuellen Branch mit dem Gegenstück dort (falls vorhanden).
    func setSyncTarget(_ name: String) throws {
        try setConfigString(Self.syncTargetKey, name)
        try alignUpstream(to: name)
    }

    /// Upstream des aktuellen Branches auf `<remote>/<branch>` setzen – oder entfernen,
    /// wenn es den Branch dort noch nicht gibt (dann bietet Kodri „Veröffentlichen“ an).
    func alignUpstream(to remote: String) throws {
        let head = headInfo()
        guard let branch = head.branchName, !head.isDetached, !head.isUnborn else { return }
        var local: OpaquePointer?
        guard git_branch_lookup(&local, pointer, branch, GIT_BRANCH_LOCAL) == 0, let local else { return }
        defer { git_reference_free(local) }
        var remoteRef: OpaquePointer?
        if git_reference_lookup(&remoteRef, pointer, "refs/remotes/\(remote)/\(branch)") == 0 {
            git_reference_free(remoteRef)
            try gitCheck(git_branch_set_upstream(local, "\(remote)/\(branch)"), String(localized: "Upstream setzen"))
        } else {
            _ = git_branch_set_upstream(local, nil)
        }
    }

    /// Bereitet einen Ordner als Sync-Ziel vor und liefert den Pfad des Git-Repositories darin:
    /// vorhandenes Repository übernehmen, sonst ein neues „<Projekt>.git“ anlegen (ohne Arbeitskopie).
    static func prepareFolderTarget(in folder: URL, projectName: String, branch: String = "main") throws -> URL {
        GitRuntime.ensureInitialized()
        let fm = FileManager.default
        func isBare(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent("HEAD").path)
                && fm.fileExists(atPath: url.appendingPathComponent("objects").path)
        }
        if isBare(folder) || fm.fileExists(atPath: folder.appendingPathComponent(".git").path) {
            return folder
        }
        let target = folder.appendingPathComponent("\(projectName).git", isDirectory: true)
        if isBare(target) { return target }
        if fm.fileExists(atPath: target.path) {
            throw GitError(String(localized: "Im Ordner gibt es schon „\(target.lastPathComponent)“, aber das ist kein Git-Repository."))
        }
        var repo: OpaquePointer?
        var options = git_repository_init_options()
        try gitCheck(git_repository_init_options_init(&options, UInt32(GIT_REPOSITORY_INIT_OPTIONS_VERSION)), "Init")
        options.flags = UInt32(GIT_REPOSITORY_INIT_MKPATH.rawValue) | UInt32(GIT_REPOSITORY_INIT_BARE.rawValue)
        // Ohne Angabe wäre es „master“ – ein Klon davon bliebe bei Projekten mit „main“ leer.
        try branch.withCString { name in
            options.initial_head = name
            try gitCheck(git_repository_init_ext(&repo, target.path, &options), String(localized: "Ziel-Repository anlegen"))
        }
        git_repository_free(repo)
        return target
    }
}
