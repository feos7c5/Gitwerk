import XCTest
@testable import KodriCore

final class BitbucketTests: XCTestCase {
    private func json(_ text: String) throws -> JSONObject {
        JSONObject(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]))
    }

    func testPullRequest() throws {
        let entry = try json("""
            {"id": 12, "title": "Add login", "description": "Text", "state": "OPEN", "draft": true, "comment_count": 3,
             "author": {"display_name": "Emma Paris", "nickname": "emma", "uuid": "{1}"},
             "source": {"branch": {"name": "feature/login"}, "commit": {"hash": "abc123"}, "repository": {"full_name": "team/app"}},
             "destination": {"branch": {"name": "main"}, "repository": {"full_name": "team/app"}},
             "created_on": "2026-12-01T10:00:00.123456+00:00", "updated_on": "2026-12-02T10:00:00+00:00",
             "links": {"html": {"href": "https://bitbucket.org/team/app/pull-requests/12"}},
             "reviewers": [{"nickname": "max"}],
             "participants": [{"user": {"nickname": "max"}, "state": "approved"}, {"user": {"nickname": "lea"}, "state": "changes_requested"},
                              {"user": {"nickname": "tom"}, "state": null}]}
            """)
        let pull = Bitbucket.pull(entry)
        XCTAssertEqual(pull.number, 12)
        XCTAssertEqual(pull.author, "emma")
        XCTAssertEqual(pull.state, .open)
        XCTAssertTrue(pull.isDraft)
        XCTAssertEqual(pull.sourceBranch, "feature/login")
        XCTAssertEqual(pull.targetBranch, "main")
        XCTAssertEqual(pull.headSHA, "abc123")
        XCTAssertFalse(pull.isFromFork)
        XCTAssertEqual(pull.reviewers, ["max"])
        XCTAssertNotNil(pull.createdAt)
        XCTAssertNotNil(pull.updatedAt)
        XCTAssertEqual(Bitbucket.reviews(entry).map(\.author), ["lea", "max"])
        XCTAssertEqual(Bitbucket.reviews(entry).map(\.verdict), [.requestChanges, .approve])
        XCTAssertEqual(Bitbucket.pull(try json(#"{"state": "DECLINED"}"#)).state, .closed)
        XCTAssertEqual(Bitbucket.pull(try json(#"{"state": "MERGED"}"#)).state, .merged)
    }

    func testCommentsAndThreads() throws {
        let entries = try json("""
            {"values": [
              {"id": 3, "content": {"raw": "reply to reply"}, "user": {"nickname": "b"}, "parent": {"id": 2}, "inline": {"path": "a.swift", "to": 7}},
              {"id": 1, "content": {"raw": "root"}, "user": {"nickname": "a"}, "inline": {"path": "a.swift", "to": 7, "start_to": 5}, "resolution": {"type": "x"}},
              {"id": 2, "content": {"raw": "reply"}, "user": {"nickname": "b"}, "parent": {"id": 1}, "inline": {"path": "a.swift", "to": 7}},
              {"id": 4, "content": {"raw": "general"}, "user": {"nickname": "c"}},
              {"id": 5, "content": {"raw": ""}, "deleted": true, "user": {"nickname": "c"}},
              {"id": 6, "content": {"raw": "old side"}, "user": {"nickname": "c"}, "inline": {"path": "b.swift", "from": 9, "to": null}}
            ]}
            """).array("values")
        XCTAssertEqual(Bitbucket.conversation(entries).map(\.body), ["general"])
        let threads = Bitbucket.threads(entries)
        XCTAssertEqual(threads.count, 2)
        XCTAssertEqual(threads[0].comments.map(\.body), ["root", "reply", "reply to reply"])
        XCTAssertEqual(threads[0].line, 7)
        XCTAssertEqual(threads[0].startLine, 5)
        XCTAssertTrue(threads[0].isResolved)
        XCTAssertTrue(threads[1].isOld)
        XCTAssertEqual(threads[1].line, 9)
    }

    func testBuildStates() throws {
        func status(_ text: String) throws -> CheckStatus { Bitbucket.status(try json(text)) }
        XCTAssertEqual(try status(#"{"name": "PENDING"}"#), .pending)
        XCTAssertEqual(try status(#"{"name": "IN_PROGRESS", "stage": {"name": "RUNNING"}}"#), .running)
        XCTAssertEqual(try status(#"{"name": "IN_PROGRESS", "stage": {"name": "PAUSED"}}"#), .neutral)
        XCTAssertEqual(try status(#"{"name": "COMPLETED", "result": {"name": "SUCCESSFUL"}}"#), .success)
        XCTAssertEqual(try status(#"{"name": "COMPLETED", "result": {"name": "FAILED"}}"#), .failure)
        XCTAssertEqual(try status(#"{"name": "COMPLETED", "result": {"name": "STOPPED"}}"#), .cancelled)
        let step = Bitbucket.step(try json(#"{"uuid": "{s}", "name": "Test", "state": {"name": "PENDING"}}"#),
                                  pipeline: try json(#"{"uuid": "{p}", "build_number": 4}"#), repository: "team/app")
        XCTAssertEqual(step.id, "step-{p}|{s}")
        XCTAssertEqual(step.url?.absoluteString, "https://bitbucket.org/team/app/pipelines/results/4")
    }

    func testServers() throws {
        let bitbucket = try XCTUnwrap(ForgeRepo.parse(remoteURL: "git@bitbucket.org:team/app.git"))
        XCTAssertEqual(bitbucket.kind, .bitbucket)
        XCTAssertEqual(bitbucket.apiBase.absoluteString, "https://api.bitbucket.org/2.0")
        XCTAssertEqual(ForgeRepo.parse(remoteURL: "https://github.com/a/b.git")?.apiBase.absoluteString, "https://api.github.com")
        XCTAssertEqual(ForgeRepo.parse(remoteURL: "https://acme.ghe.com/a/b.git")?.apiBase.absoluteString, "https://api.acme.ghe.com")
        XCTAssertEqual(ForgeRepo.parse(remoteURL: "https://git.acme.com/a/b.git", override: .github)?.apiBase.absoluteString, "https://git.acme.com/api/v3")
        XCTAssertNil(ForgeRepo.parse(remoteURL: "https://git.acme.com/a/b.git"))
    }
}
