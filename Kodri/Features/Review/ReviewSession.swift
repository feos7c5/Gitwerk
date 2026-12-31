import Observation
import SwiftUI

/// Ein laufendes Review: Dateien, Unterhaltungen und die eigenen, noch nicht abgeschickten Kommentare.
/// Entwürfe und „Angesehen“ bleiben gespeichert – man kann offline weiterlesen und später abschicken.
@MainActor
@Observable
final class ReviewSession {
    let client: ForgeClient
    private(set) var pull: ForgePullRequest
    private(set) var files: [FileDiff] = []
    private(set) var threads: [ReviewThread] = []
    private(set) var me = ""
    private(set) var isLoading = false
    var error: String?
    /// Kurze Rückmeldung zu einer Aktion.
    var notice: Banner?
    var drafts: [ReviewDraft] { didSet { save() } }
    /// Pfad → Fingerabdruck des Diffs, als er abgehakt wurde. Ändert sich die Datei, ist sie wieder offen.
    private var viewed: [String: String] { didSet { save() } }

    private struct Stored: Codable {
        var drafts: [ReviewDraft]
        var viewed: [String: String]
    }

    @ObservationIgnored private let storageURL: URL

    init(client: ForgeClient, pull: ForgePullRequest) {
        self.client = client
        self.pull = pull
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reviews", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(client.repo.host)-\(client.repo.fullName)-\(pull.number)".replacingOccurrences(of: "/", with: "_")
        storageURL = folder.appendingPathComponent(name + ".json")
        let stored = (try? Data(contentsOf: storageURL)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        drafts = stored?.drafts ?? []
        viewed = stored?.viewed ?? [:]
    }

    private func save() {
        if drafts.isEmpty && viewed.isEmpty {
            try? FileManager.default.removeItem(at: storageURL)
        } else {
            try? JSONEncoder().encode(Stored(drafts: drafts, viewed: viewed)).write(to: storageURL, options: .atomic)
        }
    }

    func load() async {
        isLoading = files.isEmpty
        defer { isLoading = false }
        do {
            async let detail = client.pullRequest(pull.number)
            async let diff = client.pullRequestDiff(pull.number)
            async let conversations = client.reviewThreads(pull.number)
            pull = try await detail
            files = try await diff
            threads = (try? await conversations) ?? threads
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        if me.isEmpty, client.isAuthenticated { me = (try? await client.currentUser()) ?? "" }
    }

    // MARK: Angesehen

    func isViewed(_ file: FileDiff) -> Bool { viewed[file.newPath] == Self.fingerprint(file) }

    func setViewed(_ file: FileDiff, _ value: Bool) {
        viewed[file.newPath] = value ? Self.fingerprint(file) : nil
    }

    var viewedCount: Int { files.filter(isViewed).count }

    private static func fingerprint(_ file: FileDiff) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for hunk in file.hunks {
            for line in hunk.lines where line.isChange {
                for byte in line.content.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
                hash = (hash ^ (line.kind == .addition ? 1 : 2)) &* 1_099_511_628_211
            }
        }
        return String(hash, radix: 36)
    }

    // MARK: Kommentare

    func shownThreads(in file: FileDiff, at line: DiffLine) -> [ReviewThread] {
        threads.filter { $0.line != nil && Self.matches(file, line, path: $0.path, number: $0.line, isOld: $0.isOld) }
    }

    func shownDrafts(in file: FileDiff, at line: DiffLine) -> [ReviewDraft] {
        drafts.filter { Self.matches(file, line, path: $0.anchor.path, number: $0.anchor.line, isOld: $0.anchor.isOld) }
    }

    /// Unterhaltungen, deren Zeile im Diff nicht (mehr) vorkommt.
    func detachedThreads(in file: FileDiff) -> [ReviewThread] {
        let all = threads.filter { $0.path == file.newPath || $0.path == file.oldPath }
        guard !all.isEmpty else { return [] }
        let shown = Set(file.hunks.flatMap(\.lines).flatMap { shownThreads(in: file, at: $0) }.map(\.id))
        return all.filter { !shown.contains($0.id) }
    }

    private static func matches(_ file: FileDiff, _ line: DiffLine, path: String, number: Int?, isOld: Bool) -> Bool {
        guard path == file.newPath || path == file.oldPath else { return false }
        switch line.kind {
        case .addition: return !isOld && line.newLineNumber == number
        case .deletion: return isOld && line.oldLineNumber == number
        case .context: return isOld ? line.oldLineNumber == number : line.newLineNumber == number
        case .noNewline: return false
        }
    }

    static func anchor(for line: DiffLine, in file: FileDiff) -> ReviewAnchor? {
        let oldPath = file.oldPath.isEmpty ? file.newPath : file.oldPath
        switch line.kind {
        case .addition:
            return line.newLineNumber.map { ReviewAnchor(path: file.newPath, oldPath: oldPath, line: $0, isOld: false) }
        case .deletion:
            return line.oldLineNumber.map { ReviewAnchor(path: file.newPath, oldPath: oldPath, line: $0, isOld: true) }
        case .context:
            return line.newLineNumber.map { ReviewAnchor(path: file.newPath, oldPath: oldPath, line: $0, isOld: false, otherLine: line.oldLineNumber) }
        case .noNewline:
            return nil
        }
    }

    func reply(to thread: ReviewThread, body: String) async throws {
        try await client.reply(to: thread, pull: pull, body: body)
        threads = (try? await client.reviewThreads(pull.number)) ?? threads
    }

    /// Gitea und Forgejo bieten das Abschließen nicht an.
    func canResolve(_ thread: ReviewThread) -> Bool {
        client.isAuthenticated && ([.gitlab, .bitbucket].contains(client.repo.kind) || (client.repo.kind == .github && thread.nodeID != nil))
    }

    func setResolved(_ resolved: Bool, _ thread: ReviewThread) async {
        do {
            try await client.setResolved(resolved, thread: thread, pull: pull)
            if let index = threads.firstIndex(where: { $0.id == thread.id }) { threads[index].isResolved = resolved }
        } catch {
            notice = Banner(message: error.localizedDescription, isError: true)
        }
    }

    /// Vorschlag aus dem letzten passenden Kommentar, wenn er sich noch anwenden lässt.
    func suggestion(in thread: ReviewThread) -> Suggestion? {
        guard client.isAuthenticated, pull.state == .open, !pull.isFromFork, thread.line != nil, !thread.isOld, !thread.isResolved else { return nil }
        return thread.comments.reversed().lazy.compactMap { Suggestion.parse($0.body) }.first
    }

    func apply(_ suggestion: Suggestion, _ thread: ReviewThread, line: DiffLine?) async {
        do {
            try await client.apply(suggestion, thread: thread, expected: line?.content, pull: pull)
            if canResolve(thread) { try? await client.setResolved(true, thread: thread, pull: pull) }
            notice = Banner(message: String(localized: "Vorschlag übernommen"), isError: false)
            await load()
        } catch {
            notice = Banner(message: error.localizedDescription, isError: true)
        }
    }

    func submit(verdict: ReviewVerdict, body: String) async throws {
        try await client.submitReview(pull, verdict: verdict, body: body, drafts: drafts)
        drafts = []
        threads = (try? await client.reviewThreads(pull.number)) ?? threads
    }

    /// Eigene Pull Requests darf man kommentieren, aber nicht genehmigen.
    var isOwn: Bool { !me.isEmpty && me.lowercased() == pull.author.lowercased() }
}
