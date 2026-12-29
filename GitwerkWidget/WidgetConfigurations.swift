import AppIntents
import SwiftUI
import WidgetKit

// Alles, was unter „Widget bearbeiten“ einstellbar ist.

// MARK: - Projekt auswählen

/// Auswahl „Alle Projekte“ oder eines davon.
struct WidgetRepositoryEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Projekt"
    static let defaultQuery = WidgetRepositoryQuery()
    /// Schrägstriche kommen in Projektnamen nicht vor.
    static let all = WidgetRepositoryEntity(id: "/all", detail: "")

    let id: String
    var detail: String

    /// `nil` steht für alle Projekte.
    var projectName: String? { id == Self.all.id ? nil : id }

    var displayRepresentation: DisplayRepresentation {
        guard let projectName else {
            return DisplayRepresentation(title: "Alle Projekte", image: .init(systemName: "square.stack.3d.up"))
        }
        return DisplayRepresentation(title: "\(projectName)", subtitle: "\(detail)", image: .init(systemName: "folder"))
    }
}

struct WidgetRepositoryQuery: EntityQuery {
    /// Auch Projekte liefern, die gerade fehlen – sonst vergisst das Widget seine Auswahl.
    func entities(for identifiers: [String]) async throws -> [WidgetRepositoryEntity] {
        let details = ProjectDetails.load()
        return identifiers.map { WidgetRepositoryEntity(id: $0, detail: details[$0] ?? "") }
    }

    func suggestedEntities() async throws -> [WidgetRepositoryEntity] {
        let details = ProjectDetails.load()
        return [.all] + details.names.map { WidgetRepositoryEntity(id: $0, detail: details[$0] ?? "") }
    }

    func defaultResult() async -> WidgetRepositoryEntity? { .all }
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
    private let details: [String: String]

    static func load() -> ProjectDetails {
        guard case .ready(let snapshot) = WidgetSnapshot.load() else { return ProjectDetails(names: [], details: [:]) }
        let repositories = snapshot.repositories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let details = repositories.map { repository -> (String, String) in
            let changes = repository.changes == 0 ? nil : repository.changes == 1 ? "1 Änderung" : "\(repository.changes) Änderungen"
            return (repository.name, [repository.branch, changes].compactMap { $0 }.joined(separator: " · "))
        }
        return ProjectDetails(names: repositories.map(\.name), details: Dictionary(details, uniquingKeysWith: { first, _ in first }))
    }

    subscript(name: String) -> String? { details[name] }
}

extension WidgetSnapshot {
    /// Das gewählte Projekt oder alle.
    func projects(_ choice: WidgetRepositoryEntity?) -> [Repository] {
        guard let name = choice?.projectName, let match = repositories.first(where: { $0.name == name }) else { return repositories }
        return [match]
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
                \.$filter
                \.$order
            }
        }
    }

    func apply(to snapshot: WidgetSnapshot) -> WidgetSnapshot {
        var result = snapshot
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
            ? WidgetMessage(symbol: "checklist", title: "Nichts ausgewählt", detail: "Halte das Widget gedrückt und wähle Projekte aus.")
            : WidgetMessage(symbol: "checkmark.circle", title: "Alles erledigt", detail: "Kein Projekt hat offene Arbeit.")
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

    @Parameter(title: "Projekt") var project: WidgetRepositoryEntity?
    @Parameter(title: "Nur meine Commits", default: true) var onlyMine: Bool
}

struct CommitsConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Letzte Commits"

    @Parameter(title: "Projekt") var project: WidgetRepositoryEntity?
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

    @Parameter(title: "Projekt") var project: WidgetRepositoryEntity?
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
    @Parameter(title: "Projekt") var project: WidgetRepositoryEntity?
}
