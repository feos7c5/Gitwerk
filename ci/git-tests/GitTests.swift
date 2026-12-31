import XCTest
@testable import KodriCore

/// Every test works on real repositories in a temporary folder. "Server" is a bare repository next to them.
final class GitTests: XCTestCase {
    private var folder: URL!
    private let me = GitIdentity(name: "Alex", email: "alex@example.com")
    private let session = RemoteSession(credentialProvider: { _ in nil })

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kodri-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ text: String, _ name: String, in repository: GitRepository) throws {
        let url = repository.workingDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ name: String, in repository: GitRepository) -> String? {
        (try? Data(contentsOf: repository.workingDirectory.appendingPathComponent(name))).map { String(decoding: $0, as: UTF8.self) }
    }

    @discardableResult
    private func commit(_ message: String, _ files: [String: String], in repository: GitRepository) throws -> String {
        for (name, text) in files { try write(text, name, in: repository) }
        try repository.stageAll()
        return try repository.commit(message: message, identity: me)
    }

    private func makeRepository(_ name: String = "project") throws -> GitRepository {
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try GitRepository.create(at: url, initialBranch: "main")
        return try GitRepository(at: url)
    }

    /// A project with one commit, its server, and a second copy of a colleague.
    private func makeTeam() throws -> (mine: GitRepository, colleague: GitRepository) {
        let mine = try makeRepository()
        try commit("feat: start", ["a.txt": "one\ntwo\nthree\n", "b.txt": "b\n"], in: mine)
        let server = try GitRepository.prepareFolderTarget(in: folder, projectName: "server")
        try mine.addRemote(name: "origin", url: server.path)
        try mine.push(session: session)
        let copy = folder.appendingPathComponent("colleague", isDirectory: true)
        try GitRepository.clone(from: server.path, to: copy, session: session)
        return (mine, try GitRepository(at: copy))
    }

    private func pull(_ repository: GitRepository, rebase: Bool = false) throws -> GitRepository.PullResult {
        try repository.fetch(session: session)
        return try repository.pull(identity: me, rebase: rebase, session: session)
    }

    func testCommitAndHistory() throws {
        let repository = try makeRepository()
        try commit("feat: one", ["a.txt": "1"], in: repository)
        try commit("fix: two", ["a.txt": "2"], in: repository)
        XCTAssertEqual(try repository.log(limit: 10).map(\.summary), ["fix: two", "feat: one"])
        XCTAssertTrue(try repository.status().isEmpty)
        XCTAssertThrowsError(try repository.commit(message: "empty", identity: me))
    }

    func testAmendKeepsOneCommit() throws {
        let repository = try makeRepository()
        try commit("feat: tpyo", ["a.txt": "1"], in: repository)
        try repository.commit(message: "feat: typo", identity: me, amend: true)
        XCTAssertEqual(try repository.log(limit: 10).map(\.summary), ["feat: typo"])
    }

    func testStagingSingleLines() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "one\ntwo\nthree\n"], in: repository)
        try write("ONE\ntwo\nTHREE\n", "a.txt", in: repository)
        let diff = try XCTUnwrap(repository.workingDiff(path: "a.txt", staged: false))
        let first = Set(diff.hunks.flatMap(\.lines).filter { $0.isChange && $0.content.lowercased() == "one" }.map(\.id))
        XCTAssertEqual(first.count, 2)
        let patch = try XCTUnwrap(PatchBuilder.patch(for: diff, selectedLineIDs: first, direction: .stage))
        try repository.apply(patch: patch, toIndex: true)
        try repository.commit(message: "only the first line", identity: me)
        let sha = try repository.log(limit: 1)[0].id
        XCTAssertEqual(try repository.fileContent(path: "a.txt", at: sha).map { String(decoding: $0, as: UTF8.self) }, "ONE\ntwo\nthree\n")
        XCTAssertEqual(read("a.txt", in: repository), "ONE\ntwo\nTHREE\n")
    }

    func testStashRoundTrip() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1"], in: repository)
        try write("changed", "a.txt", in: repository)
        try write("new", "new.txt", in: repository)
        try repository.stashSave(message: "later", identity: me, includeUntracked: true)
        XCTAssertTrue(try repository.status().isEmpty)
        try repository.stashPop(index: 0)
        XCTAssertEqual(read("a.txt", in: repository), "changed")
        XCTAssertEqual(read("new.txt", in: repository), "new")
    }

    func testPushAndFastForwardPull() throws {
        let (mine, colleague) = try makeTeam()
        try commit("feat: from colleague", ["c.txt": "c"], in: colleague)
        try colleague.push(session: session)
        try mine.fetchAll(session: session)
        XCTAssertEqual(mine.headInfo().behind, 1)
        let result = try pull(mine)
        XCTAssertFalse(result.hasConflicts)
        XCTAssertEqual(read("c.txt", in: mine), "c")
        XCTAssertEqual(mine.headInfo().behind, 0)
    }

    func testPullMergesDifferentFiles() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["b.txt": "their b\n"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "our a\n"], in: mine)
        XCTAssertFalse(try pull(mine).hasConflicts)
        XCTAssertEqual(read("a.txt", in: mine), "our a\n")
        XCTAssertEqual(read("b.txt", in: mine), "their b\n")
        XCTAssertEqual(try mine.log(limit: 1)[0].parentIDs.count, 2)
    }

    func testPullWithRebaseKeepsHistoryStraight() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["b.txt": "their b\n"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "our a\n"], in: mine)
        XCTAssertFalse(try pull(mine, rebase: true).hasConflicts)
        XCTAssertEqual(try mine.log(limit: 3).map(\.summary), ["ours", "theirs", "feat: start"])
        XCTAssertTrue(try mine.log(limit: 3).allSatisfy { !$0.isMerge })
    }

    func testPushIsRejectedWhenServerIsAhead() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["b.txt": "x"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "y"], in: mine)
        XCTAssertThrowsError(try mine.push(session: RemoteSession(credentialProvider: { _ in nil })))
    }

    func testConflictCanBeAborted() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["a.txt": "their line\n"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "our line\n"], in: mine)
        XCTAssertTrue(try pull(mine).hasConflicts)
        XCTAssertTrue(try mine.hasConflicts())
        XCTAssertThrowsError(try mine.commit(message: "too early", identity: me))
        try mine.abortMerge()
        XCTAssertEqual(read("a.txt", in: mine), "our line\n")
        XCTAssertFalse(try mine.hasConflicts())
    }

    func testConflictCanBeResolved() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["a.txt": "their line\n"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "our line\n"], in: mine)
        _ = try pull(mine)
        let segments = ConflictParser.parse(try XCTUnwrap(read("a.txt", in: mine)))
        let conflict = try XCTUnwrap(segments.first { if case .conflict = $0 { true } else { false } })
        try write(ConflictParser.resolve(segments, choices: [conflict.id: .oursThenTheirs]), "a.txt", in: mine)
        try mine.stage(paths: ["a.txt"])
        try mine.commit(message: "merge", identity: me)
        XCTAssertEqual(read("a.txt", in: mine), "our line\ntheir line\n")
        XCTAssertEqual(try mine.log(limit: 1)[0].parentIDs.count, 2)
        XCTAssertEqual(mine.headInfo().state, .none)
    }

    func testCloneFindsBranchWhenServerPointsToMissingOne() throws {
        let mine = try makeRepository()
        try commit("start", ["a.txt": "1"], in: mine)
        let server = try GitRepository.prepareFolderTarget(in: folder, projectName: "old", branch: "master")
        try mine.addRemote(name: "origin", url: server.path)
        try mine.push(session: session)
        let copy = folder.appendingPathComponent("copy")
        try GitRepository.clone(from: server.path, to: copy, session: session)
        let clone = try GitRepository(at: copy)
        XCTAssertEqual(clone.headInfo().branchName, "main")
        XCTAssertEqual(read("a.txt", in: clone), "1")
    }

    func testPreviewChangesNothing() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["a.txt": "their line\n", "c.txt": "c"], in: colleague)
        try colleague.push(session: session)
        try commit("ours", ["a.txt": "our line\n"], in: mine)
        try mine.fetchAll(session: session)
        let before = mine.headInfo()
        let preview = try XCTUnwrap(mine.previewUpstream())
        XCTAssertEqual(preview.conflicts, ["a.txt"])
        XCTAssertEqual(preview.commits.map(\.summary), ["theirs"])
        XCTAssertEqual(Set(preview.files.map(\.newPath)), ["a.txt", "c.txt"])
        XCTAssertTrue(preview.needsWarning)
        XCTAssertEqual(mine.headInfo(), before)
        XCTAssertEqual(read("a.txt", in: mine), "our line\n")
    }

    func testPreviewFindsOpenChangesInTheWay() throws {
        let (mine, colleague) = try makeTeam()
        try commit("theirs", ["b.txt": "their b\n"], in: colleague)
        try colleague.push(session: session)
        try write("not committed", "b.txt", in: mine)
        try mine.fetchAll(session: session)
        let preview = try XCTUnwrap(mine.previewUpstream())
        XCTAssertEqual(preview.conflicts, [])
        XCTAssertEqual(preview.overlaps, ["b.txt"])
    }

    func testPreviewIsQuietWhenNothingCollides() throws {
        let (mine, colleague) = try makeTeam()
        XCTAssertTrue(try XCTUnwrap(mine.previewUpstream()).isEmpty)
        try commit("theirs", ["c.txt": "c"], in: colleague)
        try colleague.push(session: session)
        try write("open", "a.txt", in: mine)
        try mine.fetchAll(session: session)
        XCTAssertFalse(try XCTUnwrap(mine.previewUpstream()).needsWarning)
    }

    func testSnapshotBringsWorkBack() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1", "folder/b.txt": "b"], in: repository)
        try write("valuable", "a.txt", in: repository)
        try write("also valuable", "ünï/neu.txt", in: repository)
        let status = try repository.status().map(\.path)
        XCTAssertTrue(try repository.createSnapshot(reason: "test"))
        XCTAssertEqual(try repository.status().map(\.path), status, "A snapshot must not touch the index")

        try repository.discard(entries: try repository.status())
        XCTAssertEqual(read("a.txt", in: repository), "1")
        let snapshot = try XCTUnwrap(repository.snapshots().first)
        XCTAssertEqual(snapshot.reason, "test")
        let files = try repository.diff(forCommit: snapshot.sha)
        XCTAssertEqual(Set(files.map(\.newPath)), ["a.txt", "ünï/neu.txt"])
        try repository.restoreSnapshot(snapshot, paths: files.map(\.newPath))
        XCTAssertEqual(read("a.txt", in: repository), "valuable")
        XCTAssertEqual(read("ünï/neu.txt", in: repository), "also valuable")
        XCTAssertEqual(try repository.log(limit: 10).count, 1, "Snapshots stay out of the history")
    }

    func testSnapshotBeforeFirstCommit() throws {
        let repository = try makeRepository()
        try write("early", "a.txt", in: repository)
        XCTAssertTrue(try repository.createSnapshot(reason: "early"))
        try FileManager.default.removeItem(at: repository.workingDirectory.appendingPathComponent("a.txt"))
        try repository.restoreSnapshot(try XCTUnwrap(repository.snapshots().first), paths: ["a.txt"])
        XCTAssertEqual(read("a.txt", in: repository), "early")
    }

    func testSnapshotSkipsDuplicatesAndCleanProjects() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1"], in: repository)
        XCTAssertFalse(try repository.createSnapshot(reason: "clean"))
        try write("2", "a.txt", in: repository)
        XCTAssertTrue(try repository.createSnapshot(reason: "first"))
        XCTAssertFalse(try repository.createSnapshot(reason: "same"))
        XCTAssertEqual(repository.snapshots().count, 1)
        repository.deleteSnapshot(repository.snapshots()[0])
        XCTAssertTrue(repository.snapshots().isEmpty)
    }

    func testSnapshotsAreNotPushed() throws {
        let (mine, _) = try makeTeam()
        try write("secret work", "a.txt", in: mine)
        try mine.createSnapshot(reason: "private")
        try commit("next", ["b.txt": "2"], in: mine)
        try mine.push(session: session)
        let copy = folder.appendingPathComponent("copy")
        try GitRepository.clone(from: try XCTUnwrap(mine.remotes().first).url, to: copy, session: session)
        XCTAssertTrue(try GitRepository(at: copy).snapshots().isEmpty)
    }

    func testTravelKeepsOpenWork() throws {
        let repository = try makeRepository()
        let first = try commit("one", ["a.txt": "1"], in: repository)
        try commit("two", ["a.txt": "2"], in: repository)
        try write("open", "a.txt", in: repository)
        XCTAssertTrue(try repository.travel(to: first, identity: me))
        XCTAssertEqual(read("a.txt", in: repository), "1")
        XCTAssertEqual(repository.stashes().count, 1)
    }

    func testRevertAndCherryPick() throws {
        let repository = try makeRepository()
        try commit("one", ["a.txt": "1\n"], in: repository)
        let second = try commit("two", ["b.txt": "b\n"], in: repository)
        try repository.revert(second)
        try repository.commit(message: "revert", identity: me)
        XCTAssertNil(read("b.txt", in: repository))
        _ = try repository.cherryPick(second, identity: me)
        XCTAssertEqual(read("b.txt", in: repository), "b\n")
    }

    func testInteractiveRebaseSquash() throws {
        let repository = try makeRepository()
        let base = try commit("base", ["a.txt": "0"], in: repository)
        try commit("one", ["b.txt": "1"], in: repository)
        try commit("two", ["c.txt": "2"], in: repository)
        let commits = try repository.commits(after: base)
        XCTAssertEqual(commits.count, 2)
        _ = try repository.interactiveRebase(base: base, todo: makeSquashPlan(commits), identity: me)
        XCTAssertEqual(try repository.log(limit: 10).count, 2)
        XCTAssertEqual(read("b.txt", in: repository), "1")
        XCTAssertEqual(read("c.txt", in: repository), "2")
        try repository.undoInteractiveRebase()
        XCTAssertEqual(try repository.log(limit: 10).count, 3)
    }

    private func makeSquashPlan(_ commits: [CommitInfo]) -> [RebaseTodoItem] {
        let ordered = commits.sorted { $0.summary < $1.summary }
        return ordered.enumerated().map { index, commit in
            var item = RebaseTodoItem(commit: commit)
            if index > 0 { item.action = .squash }
            return item
        }
    }

    func testCleanupOnlySuggestsMergedBranches() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1"], in: repository)
        try repository.createBranch(name: "done", from: nil, checkout: true)
        try commit("done", ["b.txt": "2"], in: repository)
        try repository.checkout(localBranch: "main")
        _ = try repository.merge(referenceName: "refs/heads/done", displayName: "done", identity: me)
        try repository.createBranch(name: "open", from: nil, checkout: true)
        try commit("open", ["c.txt": "3"], in: repository)
        try repository.checkout(localBranch: "main")
        try write(String(repeating: "x", count: 1_200_000), "big.bin", in: repository)
        try repository.stageAll()
        try repository.commit(message: "big", identity: me)
        let report = try repository.cleanupReport()
        XCTAssertEqual(report.mergedBranches.map(\.name), ["done"])
        XCTAssertEqual(report.largeFiles.map(\.path), ["big.bin"])
    }

    func testRevertOfMerge() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1"], in: repository)
        try repository.createBranch(name: "feature", from: nil, checkout: true)
        try commit("feat: b", ["b.txt": "b"], in: repository)
        try repository.checkout(localBranch: "main")
        try commit("fix: a", ["a.txt": "2"], in: repository)
        XCTAssertEqual(try repository.merge(referenceName: "refs/heads/feature", displayName: "feature", identity: me), .merged)
        let merge = try XCTUnwrap(repository.log(limit: 1).first)
        XCTAssertTrue(merge.isMerge)
        try repository.revert(merge.id)
        XCTAssertNil(read("b.txt", in: repository))
        XCTAssertEqual(read("a.txt", in: repository), "2")
    }

    func testHistoryInPages() throws {
        let repository = try makeRepository()
        XCTAssertTrue(try repository.log(limit: 10).isEmpty)
        for number in 1...7 { try commit("commit \(number)", ["a.txt": "\(number)"], in: repository) }
        let pages = try stride(from: 0, to: 9, by: 3).flatMap { try repository.log(limit: 3, skip: $0) }
        XCTAssertEqual(pages.map(\.summary), (1...7).reversed().map { "commit \($0)" })
        XCTAssertEqual(try repository.fileHistory(path: "a.txt").count, 7)
    }

    func testSquashNeedsACommitOfThisBranch() throws {
        let repository = try makeRepository()
        try commit("start", ["a.txt": "1"], in: repository)
        try repository.createBranch(name: "feature", from: nil, checkout: true)
        let side = try commit("feat: b", ["b.txt": "b"], in: repository)
        try repository.checkout(localBranch: "main")
        try commit("fix: a", ["a.txt": "2"], in: repository)
        _ = try repository.merge(referenceName: "refs/heads/feature", displayName: "feature", identity: me)
        let head = try repository.log(limit: 1).first?.id
        XCTAssertThrowsError(try repository.prepareSquash(from: side))
        XCTAssertEqual(try repository.log(limit: 1).first?.id, head)
    }

    func testReleaseProposal() throws {
        let repository = try makeRepository()
        try commit("feat: start", ["a.txt": "1"], in: repository)
        try repository.createTag(name: "v1.2.3", sha: nil, message: "first", identity: me)
        try commit("fix(ui): button", ["a.txt": "2"], in: repository)
        try commit("chore: tidy", ["a.txt": "3"], in: repository)
        var commits = try repository.commits(sinceTag: "v1.2.3")
        XCTAssertEqual(commits.count, 2)
        XCTAssertEqual(SemanticVersion.next(after: "v1.2.3", commits: commits), "v1.2.4")
        XCTAssertEqual(ReleaseNotes.text(for: commits), "## Fixes\n- button")
        try commit("feat: map", ["a.txt": "4"], in: repository)
        commits = try repository.commits(sinceTag: "v1.2.3")
        XCTAssertEqual(SemanticVersion.next(after: "v1.2.3", commits: commits), "v1.3.0")
        try commit("feat!: new format", ["a.txt": "5"], in: repository)
        commits = try repository.commits(sinceTag: "v1.2.3")
        XCTAssertEqual(SemanticVersion.next(after: "v1.2.3", commits: commits), "v2.0.0")
        XCTAssertEqual(SemanticVersion.next(after: "0.4.1", commits: commits), "0.5.0")
        XCTAssertEqual(SemanticVersion.latest(in: ["latest", "v1.9.0", "v1.10.0", "v1.2"]), "v1.10.0")
    }

    func testActivityCountsDays() throws {
        let repository = try makeRepository()
        try commit("one", ["a.txt": "1\n"], in: repository)
        try commit("two", ["a.txt": "1\n2\n"], in: repository)
        let activity = repository.activity(identity: me)
        XCTAssertEqual(activity.all.last, 2)
        XCTAssertEqual(activity.mine.last, 2)
        XCTAssertEqual(activity.added.last, 2)
        XCTAssertEqual(repository.activity(identity: GitIdentity(name: "Mia", email: "mia@example.com")).mine.last, 0)
    }

    func testSecretsAreFound() throws {
        let repository = try makeRepository()
        let sha = try commit("oops", ["config.txt": "token = ghp_" + String(repeating: "aB3", count: 12) + "\n"], in: repository)
        XCTAssertFalse(SecretScanner.scan(try repository.diff(forCommit: sha)).isEmpty)
        let harmless = try commit("fine", ["readme.txt": "Hello\n"], in: repository)
        XCTAssertTrue(SecretScanner.scan(try repository.diff(forCommit: harmless)).isEmpty)
    }
}
