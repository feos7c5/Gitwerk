import XCTest
@testable import KodriCore

final class LogicTests: XCTestCase {
    func testSuggestionReplacesLines() throws {
        let suggestion = try XCTUnwrap(Suggestion.parse("Better:\n```suggestion\nTWO\nTWO AND A HALF\n```\nok?"))
        XCTAssertEqual(try suggestion.apply(to: "one\ntwo\nthree\n", first: 2, last: 2, expected: "two"), "one\nTWO\nTWO AND A HALF\nthree\n")
        XCTAssertEqual(try suggestion.apply(to: "one\r\ntwo\r\nthree\r\n", first: 2, last: 2, expected: "two"), "one\r\nTWO\r\nTWO AND A HALF\r\nthree\r\n")
        XCTAssertThrowsError(try suggestion.apply(to: "one\nchanged\n", first: 2, last: 2, expected: "two"))
        XCTAssertThrowsError(try suggestion.apply(to: "one", first: 7, last: 7, expected: nil))
    }

    func testSuggestionRangesAndDeletion() throws {
        let gitlab = try XCTUnwrap(Suggestion.parse("```suggestion:-1+1\nnew\n```"))
        XCTAssertEqual(try gitlab.apply(to: "a\nb\nc\nd", first: 2, last: 2, expected: "b"), "new\nd")
        let delete = try XCTUnwrap(Suggestion.parse("```suggestion\n```"))
        XCTAssertEqual(try delete.apply(to: "a\nb\nc", first: 2, last: 2, expected: "b"), "a\nc")
        XCTAssertNil(Suggestion.parse("```swift\nlet a = 1\n```"))
        XCTAssertNil(Suggestion.parse("```suggestion\nnever closed"))
    }

    func testWorkflowTriggers() {
        XCTAssertNotNil(WorkflowFile(fileName: "a.yml", yaml: "on: workflow_dispatch\njobs:\n"))
        XCTAssertNotNil(WorkflowFile(fileName: "a.yml", yaml: "on: [push, workflow_dispatch]\n"))
        XCTAssertNotNil(WorkflowFile(fileName: "a.yml", yaml: "on:\n  - push\n  - workflow_dispatch\njobs:\n"))
        XCTAssertNotNil(WorkflowFile(fileName: "a.yml", yaml: "on:\n- push\n- workflow_dispatch\njobs:\n"))
        XCTAssertNil(WorkflowFile(fileName: "a.yml", yaml: "on: push\njobs:\n  a:\n    steps:\n      - run: echo workflow_dispatch\n"))
        XCTAssertNil(WorkflowFile(fileName: "a.yml", yaml: "on:\n  push:\n    branches: [main]\n"))
    }

    func testOwnWorkflow() throws {
        let yaml = "# comment\nname: Build\n\non:\n  push:\n    branches: [main]\n  pull_request:\n  workflow_dispatch:\n\npermissions:\n  contents: write\n"
        let workflow = try XCTUnwrap(WorkflowFile(fileName: "build.yml", yaml: yaml))
        XCTAssertEqual(workflow.name, "Build")
        XCTAssertEqual(workflow.inputs, [])
    }

    func testWorkflowInputs() throws {
        let yaml = """
        name: "Release: app"
        on:
          workflow_dispatch:
            inputs:
              version:
                description: 'Version number'
                required: true
              channel:
                type: choice
                default: beta
                options:
                  - beta
                  - stable
              notify:
                type: boolean
                default: true # tell everyone
        jobs:
          build:
            runs-on: x
        """
        let workflow = try XCTUnwrap(WorkflowFile(fileName: "release.yml", yaml: yaml))
        XCTAssertEqual(workflow.name, "Release: app")
        XCTAssertEqual(workflow.inputs.map(\.name), ["version", "channel", "notify"])
        XCTAssertEqual(workflow.inputs[0].description, "Version number")
        XCTAssertTrue(workflow.inputs[0].isRequired)
        XCTAssertEqual(workflow.inputs[1].options, ["beta", "stable"])
        XCTAssertEqual(workflow.inputs[1].defaultValue, "beta")
        XCTAssertEqual(workflow.inputs[2].defaultValue, "true")
    }

    private func pull(_ number: Int, by author: String, reviewers: [String] = [], comments: Int = 0) -> ForgePullRequest {
        ForgePullRequest(number: number, title: "PR \(number)", body: "", author: author, state: .open, isDraft: false, sourceBranch: "a",
                         targetBranch: "main", headSHA: nil, createdAt: nil, updatedAt: nil, webURL: nil, commentCount: comments,
                         isFromFork: false, reviewers: reviewers)
    }

    private func issue(_ number: Int, by author: String, created: Date, comments: Int = 0) -> ForgeIssue {
        ForgeIssue(number: number, title: "Issue \(number)", body: "", author: author, state: .open, labels: [], createdAt: created,
                   webURL: nil, commentCount: comments)
    }

    private func build(_ checks: [(String, CheckStatus)], branch: String = "main") -> ForgeCIStatus {
        ForgeCIStatus(sha: branch, checks: checks.map { ForgeCheck(id: $0.0, name: $0.0, status: $0.1, url: nil, startedAt: nil, finishedAt: nil) }, branch: branch)
    }

    private func entry(_ pulls: [ForgePullRequest] = [], _ issues: [ForgeIssue] = [], builds: ForgeCIStatus? = nil,
                       verdicts: [Int: [String]]? = nil, date: Date = Date(timeIntervalSince1970: 1000)) -> ProjectFeedEntry {
        ProjectFeedEntry(date: date, me: "Alex", pulls: pulls, issues: issues, builds: builds, error: nil, verdicts: verdicts)
    }

    private func kinds(_ old: ProjectFeedEntry, _ new: ProjectFeedEntry) -> [NotificationKind] {
        FeedEvent.changes(from: old, to: new).map(\.kind)
    }

    func testBuildEvents() {
        let running = entry(builds: build([("1", .running)]))
        let failed = entry(builds: build([("1", .failure)]))
        let fixed = entry(builds: build([("2", .success)]))
        XCTAssertEqual(kinds(running, failed), [.buildFailed])
        XCTAssertEqual(kinds(failed, failed), [], "The same result is reported once")
        XCTAssertEqual(kinds(failed, fixed), [.buildFinished])
        XCTAssertEqual(kinds(failed, running), [])
        XCTAssertEqual(kinds(entry(), failed), [], "Nothing to compare with yet")
        XCTAssertEqual(kinds(entry(builds: build([("1", .running)], branch: "other")), failed), [])
    }

    func testReviewAndCommentEvents() {
        XCTAssertEqual(kinds(entry(), entry([pull(1, by: "mia", reviewers: ["alex"])])), [.reviewRequested])
        XCTAssertEqual(kinds(entry([pull(1, by: "mia", reviewers: ["alex"])]), entry([pull(1, by: "mia", reviewers: ["alex"])])), [])
        XCTAssertEqual(kinds(entry([pull(1, by: "alex")]), entry([pull(1, by: "alex", comments: 2)])), [.comment])
        XCTAssertEqual(kinds(entry([pull(1, by: "mia")]), entry([pull(1, by: "mia", comments: 2)])), [], "Not involved")
        let before = entry([pull(1, by: "alex")], verdicts: [1: []])
        let event = FeedEvent.changes(from: before, to: entry([pull(1, by: "alex")], verdicts: [1: ["mia:approve"]]))
        XCTAssertEqual(event.map(\.title), ["mia hat genehmigt"])
    }

    func testIssueEvents() {
        let later = Date(timeIntervalSince1970: 2000), earlier = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(kinds(entry(), entry([], [issue(5, by: "mia", created: later)])), [.issue])
        XCTAssertEqual(kinds(entry(), entry([], [issue(5, by: "mia", created: earlier)])), [], "Reopened, not new")
        XCTAssertEqual(kinds(entry(), entry([], [issue(5, by: "alex", created: later)])), [], "My own")
        XCTAssertEqual(kinds(entry([], [issue(5, by: "alex", created: earlier)]), entry([], [issue(5, by: "alex", created: earlier, comments: 1)])), [.comment])
    }

    func testUnifiedDiffLineNumbers() throws {
        let file = UnifiedDiffParser.makeFile(oldPath: "a.txt", newPath: "a.txt", kind: .modified, isBinary: false,
                                              hunkText: "@@ -3,3 +3,4 @@\n context\n-old\n+new\n+more\n end\n")
        let lines = file.hunks.flatMap(\.lines)
        XCTAssertEqual(lines.map(\.newLineNumber), [3, nil, 4, 5, 6])
        XCTAssertEqual(lines.map(\.oldLineNumber), [3, 4, nil, nil, 5])
        XCTAssertEqual(file.additions, 2)
        XCTAssertEqual(file.deletions, 1)
    }

    func testServerDates() throws {
        let expected = Date(timeIntervalSince1970: 1_700_000_000)
        for text in ["2023-11-14T22:13:20Z", "2023-11-14T22:13:20.000Z", "2023-11-14T23:13:20+01:00", "2023-11-14T23:13:20.000+01:00", "2023-11-14T22:13:20.000000+00:00"] {
            XCTAssertEqual(try XCTUnwrap(JSONObject.parseDate(text), text).timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001, text)
        }
        XCTAssertNil(JSONObject.parseDate("yesterday"))
    }

    func testTextFileKeepsEncoding() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = Data([0x47, 0x72, 0xFC, 0xDF, 0x65])
        var file = TextFile()
        file.read(old)
        XCTAssertEqual(file.text, "Grüße")
        XCTAssertFalse(try file.save(to: url))
        file.text += "!"
        file.read(Data("other".utf8))
        XCTAssertEqual(file.text, "Grüße!")
        XCTAssertTrue(try file.save(to: url))
        XCTAssertEqual(try Data(contentsOf: url), old + Data("!".utf8))
        file.text += "🎉"
        XCTAssertTrue(try file.save(to: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Grüße!🎉")
        XCTAssertFalse(file.isDirty)
    }

    func testLineChanges() {
        XCTAssertEqual(LineChanges(old: "a\nb\nc", new: "a\r\nb\r\nc"), LineChanges())
        let changes = LineChanges(old: "a\nb\nc", new: "a\nx\ny\nc\nd")
        XCTAssertEqual(changes.addedLines, [2, 3, 5])
        XCTAssertEqual(changes.removed, 1)
        XCTAssertEqual(LineChanges(old: "", new: "a").addedLines, [1])
    }

    func testLineChangesInLargeRewrittenFiles() {
        let old = (0..<20_000).map { "old \($0)" }.joined(separator: "\n"), new = (0..<20_000).map { "new \($0)" }.joined(separator: "\n")
        let started = Date()
        let changes = LineChanges(old: old, new: new)
        XCTAssertEqual(changes.addedLines.count, 20_000)
        XCTAssertEqual(changes.removed, 20_000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
}
