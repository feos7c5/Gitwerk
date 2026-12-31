import SwiftUI

/// Begriffe, einfach erklärt – für Menschen ohne Git-Vorwissen.
enum HelpTopic: String, CaseIterable, Identifiable {
    case repository, commit, stage, branch, remote, push, pull, fetch, merge, conflict
    case stash, tag, rebase, interactiveRebase, cherryPick, revert, reset, blame
    case token, ssh, submodule, lfs, forcePush
    case pullRequest, issue, ci, reflog, graph, timeTravel, signing, secrets, ai, offlineSync, backgroundFetch, preview
    case syncTarget, snapshot, integration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repository: "Repository"
        case .commit: "Commit"
        case .stage: "Stagen"
        case .branch: "Branch"
        case .remote: "Remote"
        case .push: "Push"
        case .pull: "Pull"
        case .fetch: "Fetch"
        case .merge: "Merge"
        case .conflict: "Konflikt"
        case .stash: "Stash"
        case .tag: "Tag"
        case .rebase: "Rebase"
        case .interactiveRebase: "Verlauf bearbeiten (interaktiver Rebase)"
        case .cherryPick: "Cherry-Pick"
        case .revert: "Revert"
        case .reset: "Reset"
        case .blame: "Blame"
        case .token: "Token & OAuth"
        case .ssh: "SSH-Schlüssel"
        case .submodule: "Submodul"
        case .lfs: "Git LFS"
        case .forcePush: "Force-Push"
        case .pullRequest: "Pull Request / Merge Request"
        case .issue: "Issue"
        case .ci: "CI (automatische Prüfungen)"
        case .reflog: "Rückgängig-Verlauf"
        case .graph: "Commit-Graph"
        case .timeTravel: "Zeitreise"
        case .signing: "Signierte Commits"
        case .secrets: "Geheimnis-Scanner"
        case .ai: "KI auf dem Gerät"
        case .offlineSync: "Offline teilen"
        case .backgroundFetch: "Mitteilungen"
        case .preview: "Website-Vorschau"
        case .syncTarget: "Sync-Ziel"
        case .snapshot: "Sicherungen"
        case .integration: "Widgets & Kurzbefehle"
        }
    }

    var symbol: String {
        switch self {
        case .repository: "externaldrive.connected.to.line.below"
        case .commit: "checkmark.circle"
        case .stage: "tray.and.arrow.down"
        case .branch: "arrow.triangle.branch"
        case .remote: "cloud"
        case .push: "arrow.up.circle"
        case .pull: "arrow.down.circle"
        case .fetch: "arrow.triangle.2.circlepath"
        case .merge: "arrow.triangle.merge"
        case .conflict: "exclamationmark.triangle"
        case .stash: "tray.full"
        case .tag: "tag"
        case .rebase: "arrow.triangle.branch"
        case .interactiveRebase: "list.bullet.indent"
        case .cherryPick: "arrow.right.doc.on.clipboard"
        case .revert: "arrow.uturn.backward"
        case .reset: "clock.arrow.circlepath"
        case .blame: "person.text.rectangle"
        case .token: "person.badge.key"
        case .ssh: "key.horizontal"
        case .submodule: "square.stack.3d.down.right"
        case .lfs: "shippingbox"
        case .forcePush: "exclamationmark.arrow.triangle.2.circlepath"
        case .pullRequest: "arrow.triangle.pull"
        case .issue: "smallcircle.filled.circle"
        case .ci: "gearshape.2"
        case .reflog: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .timeTravel: "slider.horizontal.below.rectangle"
        case .signing: "checkmark.seal"
        case .secrets: "exclamationmark.lock"
        case .ai: "sparkles"
        case .offlineSync: "airplayaudio"
        case .backgroundFetch: "bell.badge"
        case .preview: "safari"
        case .syncTarget: "point.3.connected.trianglepath.dotted"
        case .snapshot: "clock.badge.checkmark"
        case .integration: "rectangle.3.group"
        }
    }

    /// Ein bis zwei einfache Sätze.
    var short: String {
        switch self {
        case .repository: "Ein Projektordner, in dem Git sich jede gespeicherte Version merkt."
        case .commit: "Ein Speicherpunkt: Er hält fest, wie deine Dateien in diesem Moment aussehen – mit einer kurzen Beschreibung."
        case .stage: "Auswählen, welche Änderungen in den nächsten Commit kommen. Wie Sachen in einen Karton legen, bevor man ihn zuklebt."
        case .branch: "Eine eigene Arbeitslinie. Du kannst Neues ausprobieren, ohne die Hauptversion anzufassen."
        case .remote: "Die Kopie deines Repositorys auf einem Server, z. B. bei GitHub, GitLab oder Codeberg."
        case .push: "Deine neuen Commits zum Server hochladen, damit andere sie sehen."
        case .pull: "Neue Commits vom Server holen und in deine Version einbauen."
        case .fetch: "Nur nachsehen, was es auf dem Server Neues gibt – ohne etwas an deinen Dateien zu ändern."
        case .merge: "Zwei Arbeitslinien zusammenführen, z. B. einen fertigen Branch in die Hauptversion."
        case .conflict: "Zwei Änderungen betreffen dieselbe Stelle. Git weiß nicht, welche gelten soll – du entscheidest."
        case .stash: "Änderungen kurz beiseitelegen, um später damit weiterzumachen."
        case .tag: "Ein fester Name für einen bestimmten Commit, z. B. „v1.0“ für eine Veröffentlichung."
        case .rebase: "Deine Commits auf den neuesten Stand eines anderen Branches setzen – als hättest du dort angefangen."
        case .interactiveRebase: "Den Verlauf aufräumen: Commits umsortieren, Beschreibungen ändern, zusammenfassen oder entfernen."
        case .cherryPick: "Einen einzelnen Commit aus einem anderen Branch übernehmen."
        case .revert: "Einen Commit rückgängig machen, indem ein neuer Commit mit den Gegenänderungen entsteht."
        case .reset: "Den Branch auf einen früheren Commit zurücksetzen."
        case .blame: "Zeigt für jede Zeile, wer sie zuletzt geändert hat und wann."
        case .token: "Am einfachsten meldest du dich im Browser an und tippst auf „Autorisieren“. Alternativ geht ein Zugangsschlüssel vom Anbieter."
        case .ssh: "Ein digitaler Schlüssel statt Passwort. Den öffentlichen Teil hinterlegst du einmal beim Server."
        case .submodule: "Ein Repository innerhalb eines anderen Repositorys, z. B. eine eingebundene Bibliothek."
        case .lfs: "Große Dateien wie Videos oder Grafiken werden separat gespeichert, damit das Repository klein bleibt."
        case .forcePush: "Überschreibt den Stand auf dem Server mit deinem. Nur nötig, wenn du den Verlauf geändert hast."
        case .pullRequest: "Ein Vorschlag, Änderungen aus einem Branch in einen anderen zu übernehmen. Andere können ihn ansehen, kommentieren und freigeben."
        case .issue: "Eine Aufgabe, ein Fehlerbericht oder eine Idee rund um das Projekt."
        case .ci: "Der Server prüft jeden Commit automatisch – zum Beispiel, ob alles baut und die Tests durchlaufen."
        case .reflog: "Kodri merkt sich jede Aktion. Du kannst zu jedem früheren Stand zurückspringen."
        case .graph: "Zeigt alle Branches als Linien – und wie sie sich trennen und wieder zusammenkommen."
        case .timeTravel: "Mit einem Schieberegler durch alle Versionen einer Datei blättern."
        case .signing: "Ein digitales Siegel beweist, dass ein Commit wirklich von dir stammt."
        case .secrets: "Warnt dich, bevor Passwörter oder Zugangsschlüssel aus Versehen auf den Server gelangen."
        case .ai: "Apple Intelligence schreibt Commit-Nachrichten, erklärt Änderungen und hilft bei Konflikten – direkt auf dem Gerät."
        case .offlineSync: "Repositories ohne Internet weitergeben: per AirDrop oder direkt an ein Gerät in der Nähe."
        case .backgroundFetch: "Kodri schaut regelmäßig nach, ob es auf dem Server etwas Neues gibt, und sagt dir Bescheid."
        case .preview: "Websites und Markdown-Dateien direkt in der App ansehen."
        case .syncTarget: "Der Ort, mit dem ein Projekt abgeglichen wird: ein Dienst wie GitHub, ein eigener Server oder ein Ordner."
        case .snapshot: "Kodri hebt offene Änderungen auf, bevor etwas schiefgehen kann."
        case .integration: "Kodri auf dem Home-Bildschirm, im Kontrollzentrum, in Kurzbefehlen und in der Dateien-App."
        }
    }

    /// So geht es in Kodri.
    var details: String {
        switch self {
        case .repository:
            "Du kannst ein Repository vom Server klonen oder ein neues anlegen. In Kodri heißt es einfach Projekt. Die Dateien findest du auch in der Dateien-App unter „Kodri“."
        case .commit:
            "Gute Beschreibungen sind kurz und sagen, was sich geändert hat, z. B. „Tippfehler auf der Startseite behoben“. Commits bleiben auf deinem Gerät, bis ein Push sie hochlädt."
        case .stage:
            "Unter „Änderungen“ eine Datei nach rechts wischen. Einzelne Zeilen gehen auch: Datei öffnen → „Zeilen wählen“. Oder beim Commit „Alle Änderungen stagen“ einschalten."
        case .branch:
            "Die Hauptlinie heißt meist „main“. Für neue Ideen legst du einen Branch an und führst ihn später per Merge zurück. Wechseln kannst du oben über den Projektnamen."
        case .remote:
            "Meist heißt der Server „origin“. In Kodri verwaltest du ihn als Sync-Ziel."
        case .push:
            "Der Pfeil nach oben erscheint oben rechts, sobald Commits warten. Hat inzwischen jemand anderes etwas hochgeladen, kommt zuerst ein Pull."
        case .pull:
            "Der Pfeil nach unten erscheint oben rechts, sobald es Neues gibt. Ob per Merge oder Rebase, legst du in den Einstellungen fest."
        case .fetch:
            "Ungefährlich: Es aktualisiert nur die Anzeige. Mit dem Widget oder im Kontrollzentrum geht es für alle Projekte auf einmal."
        case .merge:
            "Unter „Branches“ einen Branch lange drücken und mergen. Gibt es dabei Konflikte, hilft dir Kodri beim Lösen."
        case .conflict:
            "Es geht nichts verloren. Unter „Änderungen“ → „Konflikte lösen“ wählst du für jede Stelle eine Fassung oder beide."
        case .stash:
            "Praktisch, wenn du schnell den Branch wechseln willst: „Änderungen“ → Aktionen → „Änderungen stashen“. Später dort wieder anwenden."
        case .tag:
            "Tags findest du unter „Branches“. Ein Push überträgt sie nicht automatisch, ein neues Release schon."
        case .rebase:
            "Das ergibt einen geraden Verlauf ohne Merge-Commit. Schon hochgeladene Commits brauchen danach einen Force-Push."
        case .interactiveRebase:
            "Im Verlauf einen Commit lange drücken → „Ab hier bearbeiten“. Links wählst du, was mit jedem Commit passiert, die Reihenfolge änderst du durch Ziehen. „Rebase rückgängig“ im Verlauf stellt alles wieder her."
        case .cherryPick:
            "Im Verlauf einen Commit lange drücken → „Cherry-Pick“."
        case .revert:
            "Sicherer als Reset, weil der Verlauf erhalten bleibt. Richtig für alles, was schon hochgeladen ist."
        case .reset:
            "„Soft“ und „Mixed“ behalten deine Änderungen, „Hard“ verwirft sie. Im Zweifel lieber Revert."
        case .blame:
            "Datei öffnen → „…“ → „Blame“. Ein Tipp auf eine Zeile zeigt den Commit dazu."
        case .token:
            "Bei „Zugangsschlüssel“ öffnet Kodri die passende Seite beim Anbieter. Du fügst den Schlüssel nur noch ein. Er liegt sicher im Schlüsselbund. Bitbucket braucht ein „API token with scopes“."
        case .ssh:
            "Nur nötig für Adressen wie git@github.com:name/projekt.git. Schlüssel erzeugen, den öffentlichen Teil kopieren und beim Anbieter unter „SSH Keys“ einfügen. Importieren geht auch: Ed25519, ECDSA und RSA, mit oder ohne Passphrase."
        case .submodule:
            "Kodri lädt Submodule beim Klonen mit. Aktualisieren kannst du sie unter „Remotes & Submodule“."
        case .lfs:
            "Unter „Remotes & Submodule“ legst du fest, welche Dateitypen so gespeichert werden, z. B. *.psd. Laden und Hochladen passiert dann automatisch."
        case .forcePush:
            "Wer schon mit den alten Commits arbeitet, bekommt Probleme. Nutze Force-Push nur auf eigenen Branches."
        case .pullRequest:
            "Unter „Team“ kannst du ihn ansehen, kommentieren, genehmigen und mergen. GitLab nennt ihn Merge Request."
        case .issue:
            "Unter „Team“ → „Issues“ liest, schreibst und schließt du sie. Bitbucket bietet keine Issues mehr an."
        case .ci:
            "Unter „Team“ → „CI“ siehst du alle Prüfungen, startest Builds und lädst ihre Dateien. „Live verfolgen“ zeigt den Fortschritt auf dem Sperrbildschirm."
        case .reflog:
            "Hilft nach einem missglückten Merge, Rebase oder Reset: „…“ → „Rückgängig-Verlauf“. Offene Änderungen werden vorher als Stash gesichert."
        case .graph:
            "Im Verlauf oben auf „Graph“ tippen. Einen Branch auf einen anderen ziehen startet Merge oder Rebase, einen Commit auf den obersten Eintrag ziehen den Cherry-Pick."
        case .timeTravel:
            "Datei öffnen → „…“ → „Zeitreise“. Jede Version lässt sich wiederherstellen."
        case .signing:
            "Trage den öffentlichen SSH-Schlüssel beim Anbieter zusätzlich als Signaturschlüssel ein, dann steht bei deinen Commits „Verified“."
        case .secrets:
            "Kodri sucht vor jedem Commit und Push nach Zugangsschlüsseln, privaten Schlüsseln und Passwörtern. Das ist von Anfang an eingeschaltet."
        case .ai:
            "Deine Daten verlassen das Gerät nicht. Du brauchst ein Gerät mit Apple Intelligence. Vorschläge immer kurz prüfen."
        case .offlineSync:
            "„…“ → Projekt → „Offline teilen“. Gibt es das Projekt auf dem anderen Gerät schon, führt Kodri beide Stände zusammen."
        case .backgroundFetch:
            "Über Reviews, Kommentare, Builds, Issues und neue Commits. Wann Kodri nachsehen darf, entscheidet iOS, eine Meldung kann also später kommen. Auf der Apple Watch erscheint sie von selbst."
        case .preview:
            "HTML- oder Markdown-Datei öffnen → „…“ → „Live-Vorschau“. Sie aktualisiert sich beim Speichern."
        case .syncTarget:
            "Der Sync-Knopf oben rechts nutzt das Haupt-Ziel. Weitere Ziele sichert Kodri bei jedem Push mit, zum Beispiel ein Ordner auf dem NAS, in iCloud Drive oder auf einem USB-Stick."
        case .snapshot:
            "Vor jedem riskanten Schritt und beim Verlassen der App. Die letzten 40 bleiben erhalten, nur auf diesem Gerät. Zu finden unter „…“ → „Sicherungen“."
        case .integration:
            "Widgets gibt es für Projekte, Aktivität und Pull Requests. Kurzbefehle können fetchen, pullen, pushen, committen und Dateien lesen oder schreiben. In der Dateien-App ist Kodri ein eigener Speicherort."
        }
    }

    /// Wörter, die in Texten auf dieses Thema verlinken (Deutsch und Englisch).
    var linkWords: [String] {
        switch self {
        case .repository: ["Repository", "Repositorys", "repository"]
        case .commit: ["Commit", "Commits", "committen", "commit", "commits"]
        case .stage: ["stagen", "stage"]
        case .branch: ["Branch", "Branches", "branch", "branches"]
        case .remote: []
        case .push: ["Push", "push"]
        case .pull: ["Pull", "pull"]
        case .fetch: ["Fetch", "fetch"]
        case .merge: ["Merge", "mergen", "merge"]
        case .conflict: ["Konflikt", "Konflikte", "conflict", "conflicts"]
        case .stash: ["Stash", "stash"]
        case .tag: ["Tags", "tags"]
        case .rebase: ["Rebase", "rebase"]
        case .cherryPick: ["Cherry-Pick", "cherry-pick"]
        case .revert: ["Revert", "revert"]
        case .reset: ["Reset", "reset"]
        case .token: ["Zugangsschlüssel", "access token"]
        case .ssh: ["SSH-Schlüssel", "SSH key", "SSH keys"]
        case .submodule: ["Submodule", "submodules"]
        case .forcePush: ["Force-Push", "force push"]
        case .pullRequest: ["Pull Request", "Pull Requests", "pull request", "pull requests"]
        case .issue: ["Issues", "issues"]
        case .syncTarget: ["Sync-Ziel", "sync target"]
        case .interactiveRebase, .blame, .lfs, .ci, .reflog, .graph, .timeTravel, .signing, .secrets, .ai, .offlineSync, .backgroundFetch,
             .preview, .snapshot, .integration: []
        }
    }

    /// Alltagswörter, unter denen man das Thema sucht.
    var searchWords: String {
        switch self {
        case .repository: "projekt ordner project folder klonen clone"
        case .commit: "speichern save sichern version"
        case .stage: "auswählen vormerken select add"
        case .branch: "zweig abzweigung wechseln switch"
        case .remote: "server origin"
        case .push: "hochladen upload senden send"
        case .pull: "herunterladen holen download aktualisieren update"
        case .fetch: "nachsehen prüfen check neu"
        case .merge: "zusammenführen verbinden combine"
        case .conflict: "problem streit fehler error"
        case .stash: "beiseite parken park"
        case .tag, .syncTarget: "version release backup sicherung nas icloud synchronisieren sync"
        case .rebase, .interactiveRebase: "aufräumen umsortieren squash zusammenfassen reorder clean"
        case .cherryPick: "übernehmen einzeln copy"
        case .revert, .reset, .reflog, .snapshot: "rückgängig undo zurück wiederherstellen restore gelöscht verloren lost fehler"
        case .blame: "wer autor who author zeile line"
        case .token: "anmelden login passwort password konto account schlüssel key oauth github gitlab bitbucket codeberg enterprise"
        case .ssh: "schlüssel key anmelden login"
        case .submodule, .lfs: "bibliothek library groß large video"
        case .forcePush: "überschreiben overwrite"
        case .pullRequest: "review prüfen merge request pr mr genehmigen approve"
        case .issue: "fehler bug aufgabe task"
        case .ci: "build test pipeline workflow actions download datei"
        case .graph: "linien baum tree lines"
        case .timeTravel: "alte version verlauf history old"
        case .signing: "verified unterschrift signature face id"
        case .secrets: "passwort password token leak"
        case .ai: "ki intelligence vorschlag suggest"
        case .offlineSync: "airdrop teilen share nähe nearby"
        case .backgroundFetch: "benachrichtigung notification push meldung watch"
        case .preview: "html markdown web"
        case .integration: "widget siri shortcut dateien files kontrollzentrum control"
        }
    }

    /// Stelle in der App, um die es geht.
    var target: HelpTarget? {
        switch self {
        case .repository: .clone
        case .commit, .stage, .stash, .conflict: .project(.changes)
        case .branch, .merge, .tag, .rebase: .project(.branches)
        case .interactiveRebase, .cherryPick, .revert, .reset, .graph, .reflog: .project(.history)
        case .blame, .timeTravel, .preview: .project(.files)
        case .pullRequest, .issue, .ci: .project(.team)
        case .token: .accounts
        case .ssh: .sshKeys
        case .signing, .secrets: .security
        case .backgroundFetch: .notifications
        case .remote, .syncTarget: .syncTargets
        case .offlineSync: .share
        case .push, .pull, .fetch, .submodule, .lfs, .forcePush, .ai, .snapshot, .integration: nil
        }
    }

    var related: [HelpTopic] {
        switch self {
        case .repository: [.commit, .branch, .syncTarget]
        case .commit: [.stage, .push, .revert]
        case .stage: [.commit, .stash]
        case .branch: [.merge, .rebase, .pullRequest]
        case .remote: [.syncTarget, .push, .pull]
        case .push: [.pull, .commit, .forcePush]
        case .pull: [.fetch, .push, .conflict]
        case .fetch: [.pull, .backgroundFetch]
        case .merge: [.conflict, .rebase, .branch]
        case .conflict: [.merge, .rebase, .reflog]
        case .stash: [.stage, .snapshot]
        case .tag: [.commit, .push]
        case .rebase: [.merge, .interactiveRebase, .forcePush]
        case .interactiveRebase: [.rebase, .reflog]
        case .cherryPick: [.commit, .branch]
        case .revert: [.reset, .reflog]
        case .reset: [.revert, .reflog, .snapshot]
        case .blame: [.timeTravel, .commit]
        case .token: [.ssh, .syncTarget]
        case .ssh: [.token, .signing]
        case .submodule: [.repository, .lfs]
        case .lfs: [.submodule]
        case .forcePush: [.push, .rebase]
        case .pullRequest: [.branch, .ci, .issue]
        case .issue: [.pullRequest]
        case .ci: [.pullRequest, .backgroundFetch]
        case .reflog: [.snapshot, .revert]
        case .graph: [.branch, .merge]
        case .timeTravel: [.blame, .revert]
        case .signing: [.ssh, .secrets]
        case .secrets: [.signing]
        case .ai: [.commit, .conflict]
        case .offlineSync: [.syncTarget]
        case .backgroundFetch: [.fetch, .integration]
        case .preview: [.timeTravel]
        case .syncTarget: [.remote, .push, .offlineSync]
        case .snapshot: [.reflog, .stash]
        case .integration: [.backgroundFetch, .fetch]
        }
    }
}

/// Stelle in der App, zu der die Hilfe springt.
enum HelpTarget: Hashable {
    case clone, newProject, accounts, sshKeys, security, notifications, receive
    case project(RepositorySection)
    /// Öffnet im gewählten Projekt gleich das passende Blatt.
    case commit, syncTargets, share

    /// Bereich im Projekt; `nil`: Es braucht kein Projekt.
    var section: RepositorySection? {
        switch self {
        case .project(let section): section
        case .commit: .changes
        case .syncTargets, .share: .files
        case .clone, .newProject, .accounts, .sshKeys, .security, .notifications, .receive: nil
        }
    }
}

/// Was Kodri selbst feststellen kann. Solche Schritte haken sich von allein ab.
enum HelpCheck {
    case account, project, identity, sshKey, signing, confirmPush, scanner
}

struct HelpStep {
    let text: String
    var target: HelpTarget?
    var check: HelpCheck?

    init(_ text: String, _ target: HelpTarget? = nil, check: HelpCheck? = nil) {
        self.text = text
        self.target = target
        self.check = check
    }
}

/// Schritt-für-Schritt-Anleitungen für die häufigsten Aufgaben.
struct HelpGuide: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var searchWords = ""
    let steps: [HelpStep]
    var related: [String] = []

    static func guide(_ id: String) -> HelpGuide? { all.first { $0.id == id } }

    /// Neu berechnet, damit die Texte immer zur eingestellten Sprache passen.
    static var all: [HelpGuide] { [
        HelpGuide(id: "clone", title: "Ein Projekt vom Server holen", symbol: "arrow.down.circle", searchWords: "klonen clone download laden", steps: [
            HelpStep("Für private Projekte einmal dein Konto verbinden.", .accounts, check: .account),
            HelpStep("Die Adresse des Projekts einfügen. Bei GitHub steht sie hinter dem grünen Knopf „Code“.", .clone),
            HelpStep("„Klonen“ tippen. Danach liegt das Projekt auf deinem Gerät.", check: .project),
        ], related: ["save", "account"]),
        HelpGuide(id: "save", title: "Änderungen speichern und hochladen", symbol: "arrow.up.circle", searchWords: "commit push upload save", steps: [
            HelpStep("Dateien bearbeiten. Kodri speichert von selbst.", .project(.files)),
            HelpStep("Unter „Änderungen“ ansehen, was sich geändert hat.", .project(.changes)),
            HelpStep("Einen Commit anlegen und kurz beschreiben, was neu ist.", .commit),
            HelpStep("„Danach pushen“ einschalten, dann landet alles gleich auf dem Server."),
        ], related: ["undo", "branch"]),
        HelpGuide(id: "account", title: "Ein Konto verbinden", symbol: "person.badge.key",
                  searchWords: "github gitlab bitbucket codeberg enterprise gitea forgejo anmelden login token", steps: [
            HelpStep("Den Anbieter antippen.", .accounts),
            HelpStep("Im Browser anmelden oder einen Zugangsschlüssel erstellen und einfügen.", .accounts, check: .account),
            HelpStep("Name und E-Mail für deine Commits prüfen. Kodri füllt sie automatisch aus.", .accounts, check: .identity),
        ], related: ["clone", "secure"]),
        HelpGuide(id: "branch", title: "Etwas Neues ausprobieren", symbol: "arrow.triangle.branch", searchWords: "branch zweig experiment try", steps: [
            HelpStep("Unter „Branches“ mit „+“ einen Branch anlegen, z. B. „neue-startseite“.", .project(.branches)),
            HelpStep("Arbeiten und committen wie gewohnt.", .commit),
            HelpStep("Fertig? Zurück zu „main“ wechseln, den neuen Branch lange drücken und mergen.", .project(.branches)),
        ], related: ["pullrequest", "conflict"]),
        HelpGuide(id: "conflict", title: "Einen Konflikt lösen", symbol: "exclamationmark.triangle", searchWords: "merge fehler problem", steps: [
            HelpStep("Unter „Änderungen“ auf „Konflikt lösen“ tippen.", .project(.changes)),
            HelpStep("Für jede Stelle eine Fassung wählen oder beide."),
            HelpStep("Die Dateien als gelöst markieren."),
            HelpStep("Einen Commit anlegen. Bei einem Rebase stattdessen „Fortsetzen“ oder „Weiter“ tippen.", .project(.changes)),
        ], related: ["undo", "cleanup"]),
        HelpGuide(id: "undo", title: "Einen Fehler rückgängig machen", symbol: "arrow.uturn.backward", searchWords: "undo zurück restore wiederherstellen verloren", steps: [
            HelpStep("Noch kein Commit? Unter „Änderungen“ die Datei nach links wischen → „Verwerfen“.", .project(.changes)),
            HelpStep("Schon ein Commit? Im Verlauf lange drücken → „Revert“.", .project(.history)),
            HelpStep("Eine alte Version einer Datei? Datei öffnen → „…“ → „Zeitreise“.", .project(.files)),
            HelpStep("Alles durcheinander? Im Projekt „…“ → „Rückgängig-Verlauf“ oder „Sicherungen“.", .project(.history)),
        ], related: ["conflict", "cleanup"]),
        HelpGuide(id: "cleanup", title: "Den Verlauf aufräumen", symbol: "list.bullet.indent", searchWords: "rebase squash zusammenfassen umsortieren", steps: [
            HelpStep("Im Verlauf den ältesten Commit lange drücken, den du ändern willst → „Ab hier bearbeiten“.", .project(.history)),
            HelpStep("Links antippen, was mit jedem Commit passieren soll. Die Reihenfolge änderst du durch Ziehen."),
            HelpStep("„Ausführen“ tippen. Gefällt es dir nicht, stellt „Rebase rückgängig“ im Verlauf alles wieder her."),
        ], related: ["undo", "conflict"]),
        HelpGuide(id: "pullrequest", title: "Einen Pull Request erstellen", symbol: "arrow.triangle.pull", searchWords: "merge request review team", steps: [
            HelpStep("Ein Konto verbinden.", .accounts, check: .account),
            HelpStep("Einen Branch anlegen und dort committen.", .project(.branches)),
            HelpStep("Unter „Team“ einen neuen Pull Request erstellen. Den Branch lädt Kodri vorher hoch.", .project(.team)),
            HelpStep("Sind alle Prüfungen grün, den Pull Request öffnen und mergen.", .project(.team)),
        ], related: ["branch", "build"]),
        HelpGuide(id: "build", title: "Einen Build starten und laden", symbol: "play.circle", searchWords: "ci workflow pipeline actions ipa download", steps: [
            HelpStep("Unter „Team“ → „CI“ auf „Build starten“ tippen.", .project(.team)),
            HelpStep("Fortschritt auf dem Sperrbildschirm verfolgen. Kodri meldet sich, wenn der Build fertig ist.", .notifications),
            HelpStep("Mit „Dateien laden“ das Ergebnis auf dein Gerät holen.", .project(.team)),
        ], related: ["pullrequest"]),
        HelpGuide(id: "backup", title: "Ein Projekt zusätzlich sichern", symbol: "checkmark.shield", searchWords: "backup nas icloud sync ziel usb", steps: [
            HelpStep("Im Projekt ein zweites Sync-Ziel hinzufügen, z. B. einen Ordner in iCloud Drive oder auf dem NAS.", .syncTargets),
            HelpStep("„Bei jedem Push mitsichern“ eingeschaltet lassen."),
            HelpStep("Fertig. Jeder Push landet ab jetzt auch dort."),
        ], related: ["share", "save"]),
        HelpGuide(id: "share", title: "Ohne Internet weitergeben", symbol: "airplayaudio", searchWords: "airdrop offline nearby teilen", steps: [
            HelpStep("Auf dem anderen Gerät: Projekte → „+“ → „Aus der Nähe empfangen“.", .receive),
            HelpStep("Hier das Projekt offline teilen und das andere Gerät antippen.", .share),
            HelpStep("Dort „Annehmen“ tippen."),
        ], related: ["backup"]),
        HelpGuide(id: "secure", title: "Sicherheit einrichten", symbol: "lock.shield", searchWords: "face id signieren schlüssel secure enclave", steps: [
            HelpStep("Einen SSH-Schlüssel im Sicherheitschip erzeugen und beim Anbieter eintragen.", .sshKeys, check: .sshKey),
            HelpStep("Commits signieren.", .security, check: .signing),
            HelpStep("Push mit Face ID bestätigen.", .security, check: .confirmPush),
            HelpStep("Vor Commit und Push nach Passwörtern suchen.", .security, check: .scanner),
        ], related: ["account"]),
    ] }
}
