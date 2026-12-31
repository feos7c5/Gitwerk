import Foundation

/// Wandelt Antworten von Bitbucket Cloud in die gemeinsamen Modelle um.
enum Bitbucket {
    static var noIssues: GitError { GitError(String(localized: "Bitbucket bietet keine Issues mehr an.")) }

    /// Benutzernamen gibt Bitbucket nicht mehr heraus; angezeigt wird der Spitzname.
    static func name(_ user: JSONObject) -> String {
        user.optionalString("nickname") ?? user.optionalString("display_name") ?? String(localized: "Unbekannt")
    }

    static func pull(_ json: JSONObject) -> ForgePullRequest {
        let state: ForgeItemState = switch json.string("state") {
        case "OPEN", "DRAFT", "QUEUED": .open
        case "MERGED": .merged
        default: .closed
        }
        let source = json.object("source"), destination = json.object("destination")
        let from = source.object("repository").string("full_name"), to = destination.object("repository").string("full_name")
        let body = json.optionalString("description") ?? json.object("summary").string("raw")
        return ForgePullRequest(number: json.int("id"), title: json.string("title"), body: body, author: name(json.object("author")),
                                state: state, isDraft: json.bool("draft"), sourceBranch: source.object("branch").string("name"),
                                targetBranch: destination.object("branch").string("name"),
                                headSHA: source.object("commit").optionalString("hash"), createdAt: json.date("created_on"),
                                updatedAt: json.date("updated_on"), webURL: json.object("links").object("html").url("href"),
                                commentCount: json.int("comment_count"), isFromFork: !to.isEmpty && from != to,
                                reviewers: json.array("reviewers").map(name))
    }

    static func reviews(_ pull: JSONObject) -> [ForgeReview] {
        pull.array("participants").compactMap { entry in
            let verdict: ReviewVerdict
            switch entry.string("state") {
            case "approved": verdict = .approve
            case "changes_requested": verdict = .requestChanges
            default: return nil
            }
            return ForgeReview(author: name(entry.object("user")), verdict: verdict, date: entry.date("participated_on"))
        }
        .sorted { $0.author < $1.author }
    }

    static func comment(_ json: JSONObject) -> ForgeComment {
        ForgeComment(id: String(json.int("id")), author: name(json.object("user")), body: json.object("content").string("raw"),
                     createdAt: json.date("created_on"))
    }

    /// Kommentare ohne Bezug zu einer Codezeile.
    static func conversation(_ entries: [JSONObject]) -> [ForgeComment] {
        entries.filter { !$0.bool("deleted") && $0.object("inline").values.isEmpty }.map(comment)
    }

    /// Kommentare an Codezeilen. Antworten nennen nur den Kommentar, auf den sie sich beziehen.
    static func threads(_ entries: [JSONObject]) -> [ReviewThread] {
        var threads: [ReviewThread] = []
        var position: [Int: Int] = [:]
        for entry in entries.sorted(by: { $0.int("id") < $1.int("id") }) {
            let inline = entry.object("inline")
            guard !inline.values.isEmpty else { continue }
            if let index = position[entry.object("parent").int("id")] {
                position[entry.int("id")] = index
                if !entry.bool("deleted") { threads[index].comments.append(comment(entry)) }
                continue
            }
            let new = inline.int("to"), old = inline.int("from")
            let line = new > 0 ? new : old
            let start = inline.int(new > 0 ? "start_to" : "start_from")
            position[entry.int("id")] = threads.count
            threads.append(ReviewThread(id: String(entry.int("id")), path: inline.string("path"), line: line > 0 && !inline.bool("outdated") ? line : nil,
                                        isOld: new == 0, isResolved: !entry.object("resolution").values.isEmpty,
                                        comments: entry.bool("deleted") ? [] : [comment(entry)], startLine: start > 0 ? start : nil))
        }
        return threads.filter { !$0.comments.isEmpty }
    }

    /// Status eines Laufs oder Schritts: `state.name`, bei fertigen zusätzlich `state.result.name`.
    static func status(_ state: JSONObject) -> CheckStatus {
        switch state.string("name") {
        case "PENDING", "READY", "HALTED": return .pending
        case "IN_PROGRESS", "RUNNING": return state.object("stage").string("name") == "PAUSED" ? .neutral : .running
        default:
            return switch state.object("result").string("name") {
            case "SUCCESSFUL": .success
            case "FAILED", "ERROR", "EXPIRED": .failure
            case "STOPPED": .cancelled
            case "NOT_RUN": .skipped
            default: .pending
            }
        }
    }

    static func step(_ json: JSONObject, pipeline: JSONObject, repository: String) -> ForgeCheck {
        let title = json.string("name")
        return ForgeCheck(id: "step-\(pipeline.string("uuid"))|\(json.string("uuid"))", name: title.isEmpty ? String(localized: "Schritt") : title,
                          status: status(json.object("state")),
                          url: URL(string: "https://bitbucket.org/\(repository)/pipelines/results/\(pipeline.int("build_number"))"),
                          startedAt: json.date("started_on"), finishedAt: json.date("completed_on"))
    }

    /// Meldung eines anderen Build-Dienstes zu einem Commit.
    static func commitStatus(_ json: JSONObject) -> ForgeCheck {
        let status: CheckStatus = switch json.string("state") {
        case "SUCCESSFUL": .success
        case "FAILED": .failure
        case "STOPPED": .cancelled
        default: .running
        }
        let title = json.string("name")
        return ForgeCheck(id: "status-\(json.string("key"))", name: title.isEmpty ? json.string("key") : title, status: status,
                          url: json.url("url"), startedAt: json.date("created_on"), finishedAt: status.isFinished ? json.date("updated_on") : nil)
    }
}
