import Foundation
import libgit2

/// Fehler aus der Git-Schicht mit verständlicher deutscher Beschreibung.
struct GitError: LocalizedError, Equatable {
    enum Kind: Equatable {
        case general
        case authentication
        case notFound
        case conflict
        case nonFastForward
        case unbornBranch
        case nothingToCommit
        case uncommitted
        case cancelled
        case noUpstream
        case mergeConflicts
    }

    let kind: Kind
    let message: String

    var errorDescription: String? { message }

    init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    init(_ message: String) {
        self.init(.general, message)
    }

    /// Baut einen Fehler aus dem zuletzt von libgit2 gemeldeten Fehler.
    static func fromLibgit2(code: Int32, context: String) -> GitError {
        var detail = ""
        if let last = git_error_last(), let raw = last.pointee.message {
            detail = String(cString: raw)
        }

        switch code {
        case GIT_EAUTH.rawValue:
            return GitError(.authentication, String(localized: "Anmeldung fehlgeschlagen. Bitte Benutzername und Token in den Einstellungen prüfen."))
        case GIT_ENOTFOUND.rawValue:
            return GitError(.notFound, String(localized: "\(context): nicht gefunden. \(detail)"))
        case GIT_ECONFLICT.rawValue:
            return GitError(.conflict, String(localized: "\(context): Lokale Änderungen würden überschrieben. Bitte zuerst committen oder stashen."))
        case GIT_ENONFASTFORWARD.rawValue:
            return GitError(.nonFastForward, String(localized: "Push abgelehnt: Das Remote enthält neuere Commits. Bitte zuerst pullen."))
        case GIT_EUNBORNBRANCH.rawValue:
            return GitError(.unbornBranch, String(localized: "Der aktuelle Branch hat noch keine Commits."))
        case GIT_EUNCOMMITTED.rawValue:
            return GitError(.uncommitted, String(localized: "\(context): Es gibt nicht committete Änderungen."))
        case GIT_EMERGECONFLICT.rawValue:
            return GitError(.mergeConflicts, String(localized: "\(context): Es bestehen Merge-Konflikte."))
        case GIT_EUSER.rawValue:
            return GitError(.cancelled, String(localized: "Vorgang abgebrochen."))
        default:
            let text = detail.isEmpty ? String(localized: "Unbekannter Fehler (\(code))") : detail
            return GitError(.general, "\(context): \(text)")
        }
    }
}

/// Prüft einen libgit2-Rückgabewert und wirft bei Fehlern.
@discardableResult
func gitCheck(_ code: Int32, _ context: @autoclosure () -> String) throws -> Int32 {
    if code < 0 {
        throw GitError.fromLibgit2(code: code, context: context())
    }
    return code
}
