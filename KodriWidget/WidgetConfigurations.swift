import AppIntents
import SwiftUI
import WidgetKit

// Alles, was unter „Widget bearbeiten“ einstellbar ist.

// MARK: - Projekt auswählen

/// Woher die Daten kommen: alles, ein Account oder ein Projekt – in einer gemeinsamen Liste.
struct WidgetSourceEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account oder Projekt"
    static let defaultQuery = WidgetSourceQuery()
    /// Schrägstriche am Anfang kommen in Projektnamen nicht vor.
    static let all = WidgetSourceEntity(id: "/all", detail: "")
    private static let accountPrefix = "/account/"

    let id: String
    var detail: String

    init(id: String, detail: String) {
        self.id = id
        self.detail = detail
    }

    init(_ account: WidgetSnapshot.Account) {
        self.init(id: Self.accountPrefix + account.id, detail: account.service)
    }

    var projectName: String? { id.hasPrefix("/") ? nil : id }
    var accountID: String? { id.hasPrefix(Self.accountPrefix) ? String(id.dropFirst(Self.accountPrefix.count)) : nil }

    var displayRepresentation: DisplayRepresentation {
        if let projectName {
            return DisplayRepresentation(title: "\(projectName)", subtitle: "\(detail)", image: .init(systemName: "folder"))
        }
        if let accountID {
            let name = accountID.split(separator: "/").last.map(String.init) ?? accountID
            return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: .init(systemName: "person.crop.circle"))
        }
        return DisplayRepresentation(title: "Alles", subtitle: "Alle Accounts und Projekte", image: .init(systemName: "square.stack.3d.up"))
    }
}

struct WidgetSourceQuery: EntityQuery {
    /// Auch Einträge liefern, die gerade fehlen – sonst vergisst das Widget seine Auswahl.
    func entities(for identifiers: [String]) async throws -> [WidgetSourceEntity] {
        let details = ProjectDetails.load()
        return identifiers.map { id in
            let account = details.accounts.map { WidgetSourceEntity($0) }.first { $0.id == id }
            return account ?? WidgetSourceEntity(id: id, detail: details[id] ?? "")
        }
    }

    func suggestedEntities() async throws -> [WidgetSourceEntity] {
        let details = ProjectDetails.load()
        return [.all] + details.accounts.map { WidgetSourceEntity($0) } + details.names.map { WidgetSourceEntity(id: $0, detail: details[$0] ?? "") }
    }

    func defaultResult() async -> WidgetSourceEntity? { .all }
}

/// Auswahl „Alle Accounts“ oder einer davon.
struct WidgetAccountEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = WidgetAccountQuery()
    static let all = WidgetAccountEntity(id: "/all", detail: "")

    let id: String
    var detail: String

    /// `nil` steht für alle Accounts.
    var accountID: String? { id == Self.all.id ? nil : id }

    var displayRepresentation: DisplayRepresentation {
        guard let accountID else {
            return DisplayRepresentation(title: "Alle Accounts", image: .init(systemName: "person.2.crop.square.stack"))
        }
        let name = accountID.split(separator: "/").last.map(String.init) ?? accountID
        return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: .init(systemName: "person.crop.circle"))
    }
}

struct WidgetAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetAccountEntity] {
        let accounts = ProjectDetails.load().accounts
        return identifiers.map { id in WidgetAccountEntity(id: id, detail: accounts.first { $0.id == id }?.service ?? "") }
    }

    func suggestedEntities() async throws -> [WidgetAccountEntity] {
        [.all] + ProjectDetails.load().accounts.map { WidgetAccountEntity(id: $0.id, detail: $0.service) }
    }

    func defaultResult() async -> WidgetAccountEntity? { .all }
}

/// Auswahl „Zuletzt bearbeitet“ (wechselt von selbst) oder ein festes Projekt.
struct WidgetSingleProjectEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Projekt"
    static let defaultQuery = WidgetSingleProjectQuery()
    static let recent = WidgetSingleProjectEntity(id: "/recent", detail: "")

    let id: String
    var detail: String

    /// `nil` steht für das zuletzt bearbeitete Projekt.
    var projectName: String? { id == Self.recent.id ? nil : id }

    var displayRepresentation: DisplayRepresentation {
        guard let projectName else {
            return DisplayRepresentation(title: "Zuletzt bearbeitet", subtitle: "Wechselt automatisch", image: .init(systemName: "clock.arrow.circlepath"))
        }
        return DisplayRepresentation(title: "\(projectName)", subtitle: "\(detail)", image: .init(systemName: "folder"))
    }
}

struct WidgetSingleProjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetSingleProjectEntity] {
        let details = ProjectDetails.load()
        return identifiers.map { WidgetSingleProjectEntity(id: $0, detail: details[$0] ?? "") }
    }

    func suggestedEntities() async throws -> [WidgetSingleProjectEntity] {
        let details = ProjectDetails.load()
        return [.recent] + details.names.map { WidgetSingleProjectEntity(id: $0, detail: details[$0] ?? "") }
    }

    func defaultResult() async -> WidgetSingleProjectEntity? { .recent }
}

/// Zweite Zeile in der Auswahl: Branch und offene Änderungen.
private struct ProjectDetails {
    let names: [String]
    let accounts: [WidgetSnapshot.Account]
    private let details: [String: String]

    static func load() -> ProjectDetails {
        guard case .ready(let snapshot) = WidgetSnapshot.load() else { return ProjectDetails(names: [], accounts: [], details: [:]) }
        let repositories = snapshot.repositories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let details = repositories.map { repository -> (String, String) in
            let changes = repository.changes == 0 ? nil : repository.changes == 1 ? String(localized: "1 Änderung") : String(localized: "\(repository.changes) Änderungen")
            return (repository.name, [repository.branch, changes].compactMap { $0 }.joined(separator: " · "))
        }
        return ProjectDetails(names: repositories.map(\.name), accounts: snapshot.accounts ?? [],
                              details: Dictionary(details, uniquingKeysWith: { first, _ in first }))
    }

    subscript(name: String) -> String? { details[name] }
}

extension WidgetSnapshot {
    /// Das gewählte Projekt, die Projekte des gewählten Accounts oder alle.
    func projects(_ source: WidgetSourceEntity?) -> [Repository] {
        if let name = source?.projectName { return repositories.filter { $0.name == name } }
        if let id = source?.accountID { return repositories.filter { $0.account == id } }
        return repositories
    }

    func account(_ source: WidgetSourceEntity?) -> Account? {
        source?.accountID.flatMap { id in accounts?.first { $0.id == id } }
    }

    /// Überschrift passend zur Auswahl.
    func title(_ source: WidgetSourceEntity?, all: String) -> String {
        source?.projectName ?? account(source)?.name ?? all
    }

    /// Das gewählte Projekt oder das, an dem zuletzt gearbeitet wurde.
    func project(_ choice: WidgetSingleProjectEntity?) -> Repository? {
        if let name = choice?.projectName { return repositories.first { $0.name == name } }
        return repositories.max { $0.lastCommit < $1.lastCommit }
    }
}

private extension WidgetSnapshot.Repository {
    var lastCommit: Date { commits.first?.date ?? .distantPast }
    var needsAttention: Bool { changes + ahead + behind > 0 }
}

// MARK: - Projekte

enum ProjectFilter: String, AppEnum {
    case all, open, chosen

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Anzeigen"
    static let caseDisplayRepresentations: [ProjectFilter: DisplayRepresentation] = [
        .all: DisplayRepresentation(title: "Alle Projekte", image: .init(systemName: "square.stack.3d.up")),
        .open: DisplayRepresentation(title: "Nur mit offener Arbeit", image: .init(systemName: "pencil")),
        .chosen: DisplayRepresentation(title: "Eigene Auswahl", image: .init(systemName: "checklist")),
    ]
}

enum ProjectOrder: String, AppEnum {
    case attention, recent, name

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Reihenfolge"
    static let caseDisplayRepresentations: [ProjectOrder: DisplayRepresentation] = [
        .attention: DisplayRepresentation(title: "Offenes zuerst", image: .init(systemName: "exclamationmark.circle")),
        .recent: DisplayRepresentation(title: "Zuletzt bearbeitet", image: .init(systemName: "clock")),
        .name: DisplayRepresentation(title: "Name", image: .init(systemName: "textformat")),
    ]
}

/// Projekt in „Eigene Auswahl“ – ohne den Eintrag „Alle Projekte“.
struct WidgetListedProjectEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Projekt"
    static let defaultQuery = WidgetListedProjectQuery()

    let id: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)", subtitle: "\(detail)", image: .init(systemName: "folder"))
    }
}

struct WidgetListedProjectQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetListedProjectEntity] {
        let details = ProjectDetails.load()
        return identifiers.map { WidgetListedProjectEntity(id: $0, detail: details[$0] ?? "") }
    }

    func suggestedEntities() async throws -> [WidgetListedProjectEntity] {
        let details = ProjectDetails.load()
        return details.names.map { WidgetListedProjectEntity(id: $0, detail: details[$0] ?? "") }
    }
}

struct OverviewConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Projekte"

    @Parameter(title: "Account") var account: WidgetAccountEntity?
    @Parameter(title: "Anzeigen", default: .all) var filter: ProjectFilter
    @Parameter(title: "Projekte") var projects: [WidgetListedProjectEntity]?
    @Parameter(title: "Reihenfolge", default: .attention) var order: ProjectOrder

    /// Die Projektliste erscheint nur bei „Eigene Auswahl“.
    static var parameterSummary: some ParameterSummary {
        When(\.$filter, .equalTo, .chosen) {
            Summary {
                \.$filter
                \.$projects
                \.$order
            }
        } otherwise: {
            Summary {
                \.$account
                \.$filter
                \.$order
            }
        }
    }

    func apply(to snapshot: WidgetSnapshot) -> WidgetSnapshot {
        var result = snapshot
        if filter != .chosen, let id = account?.accountID { result.repositories.removeAll { $0.account != id } }
        switch filter {
        case .all: break
        case .open: result.repositories.removeAll { !$0.needsAttention }
        case .chosen:
            let names = Set((projects ?? []).map(\.id))
            result.repositories.removeAll { !names.contains($0.name) }
        }
        result.repositories.sort { first, second in
            switch order {
            case .attention where first.needsAttention != second.needsAttention: return first.needsAttention
            case .attention, .recent: return first.lastCommit > second.lastCommit
            case .name: return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        }
        return result
    }

    var emptyMessage: WidgetMessage {
        filter == .chosen
            ? WidgetMessage(symbol: "checklist", title: String(localized: "Nichts ausgewählt"), detail: String(localized: "Halte das Widget gedrückt und wähle Projekte aus."))
            : filter == .all
            ? WidgetMessage(symbol: "square.stack.3d.up", title: String(localized: "Keine Projekte"), detail: String(localized: "Zu diesem Account gibt es hier kein Projekt."))
            : WidgetMessage(symbol: "checkmark.circle", title: String(localized: "Alles erledigt"), detail: String(localized: "Kein Projekt hat offene Arbeit."))
    }
}

// MARK: - Ein Projekt

enum TapTarget: String, AppEnum {
    case automatic, files, changes, history, team

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Antippen öffnet"
    static let caseDisplayRepresentations: [TapTarget: DisplayRepresentation] = [
        .automatic: DisplayRepresentation(title: "Automatisch", image: .init(systemName: "sparkles")),
        .files: DisplayRepresentation(title: "Dateien", image: .init(systemName: "folder")),
        .changes: DisplayRepresentation(title: "Änderungen", image: .init(systemName: "plusminus.circle")),
        .history: DisplayRepresentation(title: "Verlauf", image: .init(systemName: "clock.arrow.circlepath")),
        .team: DisplayRepresentation(title: "Team", image: .init(systemName: "person.2")),
    ]

    /// Automatisch: Änderungen, wenn es welche gibt.
    func section(for repository: WidgetSnapshot.Repository) -> String? {
        self == .automatic ? (repository.changes > 0 ? "changes" : nil) : rawValue
    }
}

struct RepositoryConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Projekt"

    @Parameter(title: "Projekt") var project: WidgetSingleProjectEntity?
    @Parameter(title: "Antippen öffnet", default: .automatic) var target: TapTarget
}

// MARK: - Aktivität, Statistik, Commits, Team, Sperrbildschirm

struct ActivityConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Aktivität"

    @Parameter(title: "Account oder Projekt") var source: WidgetSourceEntity?
    @Parameter(title: "Nur meine Commits", default: true) var onlyMine: Bool
}

struct CommitsConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Letzte Commits"

    @Parameter(title: "Account oder Projekt") var source: WidgetSourceEntity?
}

enum TeamScope: String, AppEnum {
    case all, pulls, issues

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Anzeigen"
    static let caseDisplayRepresentations: [TeamScope: DisplayRepresentation] = [
        .all: DisplayRepresentation(title: "Alles", image: .init(systemName: "tray.full")),
        .pulls: DisplayRepresentation(title: "Pull Requests", image: .init(systemName: "arrow.triangle.pull")),
        .issues: DisplayRepresentation(title: "Issues", image: .init(systemName: "smallcircle.filled.circle")),
    ]
}

struct TeamConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Pull Requests und Issues"

    @Parameter(title: "Account oder Projekt") var source: WidgetSourceEntity?
    @Parameter(title: "Anzeigen", default: .all) var scope: TeamScope
}

enum LockScreenContent: String, AppEnum {
    case changes, streak, week

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Anzeigen"
    static let caseDisplayRepresentations: [LockScreenContent: DisplayRepresentation] = [
        .changes: DisplayRepresentation(title: "Offene Änderungen", image: .init(systemName: "plusminus.circle")),
        .streak: DisplayRepresentation(title: "Tage in Folge", image: .init(systemName: "flame")),
        .week: DisplayRepresentation(title: "Commits in 7 Tagen", image: .init(systemName: "chart.bar")),
    ]
}

struct LockScreenConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Sperrbildschirm"

    @Parameter(title: "Anzeigen", default: .changes) var content: LockScreenContent
    @Parameter(title: "Account oder Projekt") var source: WidgetSourceEntity?
}
