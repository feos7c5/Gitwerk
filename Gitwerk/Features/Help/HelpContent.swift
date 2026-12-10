import SwiftUI

/// Begriffe, einfach erklärt – für Menschen ohne Git-Vorwissen.
enum HelpTopic: String, CaseIterable, Identifiable {
    case repository, commit, stage, branch, remote, push, pull, fetch, merge, conflict
    case stash, tag, rebase, interactiveRebase, cherryPick, revert, reset, blame
    case token, ssh, submodule, lfs, forcePush
    case pullRequest, issue, ci, reflog, graph, timeTravel, signing, secrets, ai, offlineSync, backgroundFetch, preview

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
        case .backgroundFetch: "Hintergrund-Aktualisierung"
        case .preview: "Website-Vorschau"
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
        case .reflog: "Gitwerk merkt sich jede Aktion. Du kannst zu jedem früheren Stand zurückspringen."
        case .graph: "Zeigt alle Branches als Linien – und wie sie sich trennen und wieder zusammenkommen."
        case .timeTravel: "Mit einem Schieberegler durch alle Versionen einer Datei blättern."
        case .signing: "Ein digitales Siegel beweist, dass ein Commit wirklich von dir stammt."
        case .secrets: "Warnt dich, bevor Passwörter oder Zugangsschlüssel aus Versehen auf den Server gelangen."
        case .ai: "Apple Intelligence schreibt Commit-Nachrichten, erklärt Änderungen und hilft bei Konflikten – direkt auf dem Gerät."
        case .offlineSync: "Repositories ohne Internet weitergeben: per AirDrop oder direkt an ein Gerät in der Nähe."
        case .backgroundFetch: "Gitwerk schaut regelmäßig nach, ob es auf dem Server etwas Neues gibt, und sagt dir Bescheid."
        case .preview: "Websites und Markdown-Dateien direkt in der App ansehen – die Vorschau aktualisiert sich beim Speichern."
        }
    }

    /// Ausführlichere Erklärung mit Tipps.
    var details: String {
        switch self {
        case .repository:
            "Alles, was du in Gitwerk machst, passiert in einem Repository. Du kannst eines von einem Server klonen (herunterladen) oder ein neues anlegen. Die Dateien findest du auch in der Dateien-App unter „Gitwerk“."
        case .commit:
            "Ein Commit ist wie ein Foto deines Projekts. Gute Beschreibungen sind kurz und sagen, was sich geändert hat, z. B. „Tippfehler auf der Startseite behoben“. Commits bleiben zunächst nur auf deinem Gerät – erst ein Push lädt sie hoch."
        case .stage:
            "Unter „Änderungen“ siehst du alle geänderten Dateien. Wische nach rechts zum Stagen. Du kannst sogar einzelne Zeilen auswählen: Diff öffnen → „Zeilen wählen“. Beim Commit kannst du auch einfach „Alle Änderungen stagen“ einschalten."
        case .branch:
            "Die Hauptlinie heißt meist „main“. Für neue Ideen legst du einen Branch an, arbeitest dort und führst ihn später per Merge zurück. Wechseln geht unter „Branches“ mit einem Tipp."
        case .remote:
            "Meist heißt der Server „origin“. Damit Push und Pull funktionieren, brauchst du je nach Anbieter einen Zugang (OAuth, Token oder SSH-Schlüssel) – siehe Einstellungen."
        case .push:
            "Oben rechts im Repository auf den Pfeil nach oben tippen. Wurde der Server inzwischen von jemand anderem geändert, musst du zuerst pullen."
        case .pull:
            "Oben rechts auf den Pfeil nach unten tippen. Gitwerk holt die neuen Commits und führt sie mit deinen zusammen. In den Einstellungen kannst du wählen, ob das per Merge oder Rebase passiert."
        case .fetch:
            "Fetch ist ungefährlich: Es aktualisiert nur die Anzeige, was auf dem Server liegt (z. B. neue Branches). Im Kontrollzentrum gibt es „Alle fetchen“ für alle Repositories auf einmal."
        case .merge:
            "Unter „Branches“ einen Branch lange drücken → „Mergen“. Klappt alles automatisch, entsteht ein Merge-Commit. Sonst hilft dir Gitwerk beim Lösen der Konflikte."
        case .conflict:
            "Keine Panik – es geht nichts verloren. Öffne die Datei unter „Konflikte“, wähle pro Stelle „Unsere“, „Ihre“ oder „Beide“ und tippe auf „Speichern & als gelöst markieren“. Danach committen bzw. „Weiter“ tippen."
        case .stash:
            "Praktisch, wenn du schnell den Branch wechseln musst. Unter „Änderungen“ → Aktionen → „Änderungen stashen“. Später unter „Stashes“ wieder anwenden."
        case .tag:
            "Tags findest du unter „Branches“. Sie werden beim normalen Push nicht automatisch mit hochgeladen."
        case .rebase:
            "Statt eines Merge-Commits werden deine Commits neu oben drauf gesetzt. Das ergibt einen geraden Verlauf. Bereits hochgeladene Commits danach nur mit Force-Push aktualisieren."
        case .interactiveRebase:
            "Im Verlauf einen Commit lange drücken → „Ab hier interaktiv bearbeiten“. Für jeden Commit wählst du: Behalten, Nachricht ändern, Zusammenfassen, Einfließen lassen oder Entfernen. Reihenfolge per Ziehen ändern. Bei Konflikten pausiert Gitwerk und erklärt die nächsten Schritte. Mit „Rebase rückgängig“ im Verlauf stellst du den alten Stand wieder her."
        case .cherryPick:
            "Im Verlauf einen Commit lange drücken → „Cherry-Pick“. Der Commit wird auf deinen aktuellen Branch übertragen."
        case .revert:
            "Sicherer als Reset, weil der Verlauf erhalten bleibt. Gut geeignet für bereits hochgeladene Commits."
        case .reset:
            "„Soft“ und „Mixed“ behalten deine Änderungen, „Hard“ verwirft sie. Im Zweifel lieber Revert verwenden."
        case .blame:
            "In einer Datei oben rechts auf „…“ → „Blame“. Tippe auf einen Block, um den zugehörigen Commit zu sehen."
        case .token:
            "Einstellungen → Konten → Dienst wählen → „Im Browser anmelden“ und dort „Autorisieren“ tippen – fertig. Alternativ geht es mit einem Zugangsschlüssel: Gitwerk öffnet die passende Seite beim Anbieter, du fügst den Schlüssel ein. Alles wird sicher in der Keychain gespeichert, und dein Name für Commits wird automatisch übernommen."
        case .ssh:
            "Einstellungen → Konten → SSH-Schlüssel → „Neuen Schlüssel erzeugen“. Dann „Öffentlichen Schlüssel kopieren“ und beim Anbieter unter „SSH Keys“ einfügen. Vorhandene Schlüssel kannst du importieren – auch mit Passphrase."
        case .submodule:
            "Gitwerk lädt Submodule beim Klonen automatisch mit. Unter „Remotes, Submodule & LFS“ kannst du sie aktualisieren und einzeln öffnen."
        case .lfs:
            "Unter „Remotes, Submodule & LFS“ legst du fest, welche Dateitypen (z. B. *.psd) per LFS verwaltet werden. Der Rest passiert automatisch."
        case .forcePush:
            "Achtung: Wer schon mit den alten Commits arbeitet, bekommt Probleme. Nutze Force-Push nur auf eigenen Branches."
        case .pullRequest:
            "Im Repository unten „Team“ wählen. Dort siehst du alle Pull Requests (bei GitLab „Merge Requests“), kannst Änderungen ansehen, kommentieren, genehmigen und mergen. Mit „✨“ fasst die KI einen Pull Request zusammen. Funktioniert mit GitHub, GitLab, Codeberg, Forgejo und Gitea – auch mit eigenen Servern."
        case .issue:
            "Unter „Team“ → „Issues“ liest, kommentierst, schließt und erstellst du Issues. Zum Schreiben brauchst du ein verbundenes Konto (Einstellungen → Konten)."
        case .ci:
            "Unter „Team“ → „CI“ siehst du den Status des letzten Commits. „Live verfolgen“ zeigt den Fortschritt auf dem Sperrbildschirm und in der Dynamic Island und meldet sich, wenn alles fertig ist. Ist etwas fehlgeschlagen, erklärt die KI mögliche Ursachen."
        case .reflog:
            "Im Verlauf oben links auf die Uhr tippen. „Letzte Aktion rückgängig“ hilft nach einem missglückten Merge, Rebase oder Reset. Nicht committete Änderungen werden vorher automatisch als Stash gesichert – es geht nichts verloren."
        case .graph:
            "Im Verlauf oben links auf „Graph“ tippen. Ziehe einen Branch auf einen anderen, um zu mergen oder zu rebasen. Ziehe einen Commit auf den obersten Eintrag, um ihn per Cherry-Pick zu übernehmen."
        case .timeTravel:
            "Eine Datei öffnen → „…“ → „Zeitreise“. Neue Zeilen sind grün markiert. Mit ▶︎ läuft die Geschichte der Datei wie ein Film ab. Jede Version lässt sich wiederherstellen."
        case .signing:
            "Einstellungen → Sicherheit → „Commits signieren“. Den Schlüssel beim Anbieter zusätzlich als Signaturschlüssel hinterlegen – dann steht bei deinen Commits „Verified“. Mit einem Secure-Enclave-Schlüssel verlässt der geheime Teil nie den Sicherheitschip deines Geräts."
        case .secrets:
            "Vor jedem Commit und Push sucht Gitwerk nach typischen Zugangsschlüsseln (GitHub, GitLab, AWS, Slack, Stripe, Google …), privaten Schlüsseln und Passwörtern. Lässt sich unter Einstellungen → Sicherheit abschalten."
        case .ai:
            "Die KI läuft vollständig auf deinem Gerät – deine Daten verlassen es nicht. Du brauchst ein Gerät mit Apple Intelligence. Vorschläge immer kurz prüfen, bevor du sie übernimmst."
        case .offlineSync:
            "Im Repository „…“ → „Offline teilen“. Als Datei geht es per AirDrop, Nachrichten oder USB-Stick. „An Gerät in der Nähe“ sendet direkt – das andere Gerät tippt dazu unter Repositories auf „+“ → „Von Gerät in der Nähe empfangen“. Gibt es das Repository dort schon, erscheinen die empfangenen Branches als eigener Remote und können gemergt werden."
        case .backgroundFetch:
            "Einstellungen → Git → „Im Hintergrund nach Neuem suchen“. Wann genau das passiert, entscheidet iOS – meist mehrmals am Tag. Ein Tipp auf die Mitteilung öffnet das Repository."
        case .preview:
            "Eine HTML- oder Markdown-Datei öffnen → „…“ → „Live-Vorschau“, oder im Repository „…“ → „Website-Vorschau“. Gitwerk startet dafür einen kleinen Webserver nur auf deinem Gerät. Mermaid-Diagramme in Markdown werden gezeichnet (dafür ist Internet nötig)."
        }
    }
}

/// Schritt-für-Schritt-Anleitungen für die häufigsten Aufgaben.
struct HelpGuide: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let steps: [String]

    static let all: [HelpGuide] = [
        HelpGuide(id: "clone", title: "Ein Projekt vom Server holen", symbol: "arrow.down.circle", steps: [
            "Tippe in „Repositories“ oben rechts auf „+“ → „Repository klonen“.",
            "Füge die Adresse des Projekts ein (z. B. von GitHub über den grünen „Code“-Knopf kopiert).",
            "Bei privaten Projekten: einmal anmelden (OAuth, Token oder SSH-Schlüssel).",
            "Auf „Klonen“ tippen – der Fortschritt erscheint auch auf dem Sperrbildschirm.",
        ]),
        HelpGuide(id: "save", title: "Änderungen speichern und hochladen", symbol: "arrow.up.circle", steps: [
            "Dateien im Bereich „Dateien“ bearbeiten – Gitwerk speichert automatisch.",
            "Zu „Änderungen“ wechseln und unten auf „Commit“ tippen.",
            "Kurz beschreiben, was du geändert hast. „Alle Änderungen stagen“ einschalten.",
            "„Danach pushen“ einschalten und auf „Commit“ tippen – fertig.",
        ]),
        HelpGuide(id: "account", title: "Mit GitHub, GitLab oder Codeberg verbinden", symbol: "person.badge.key", steps: [
            "Einstellungen → Konten öffnen und den Dienst antippen (GitHub, GitLab, Codeberg oder eigener Server).",
            "„Im Browser anmelden“ tippen und beim Anbieter „Autorisieren“ bestätigen. Name und E-Mail für Commits werden automatisch übernommen.",
            "Kein Browser-Login möglich (z. B. eigener Server)? Dann „Mit Zugangsschlüssel“ – Gitwerk öffnet die richtige Seite.",
            "Nur für Adressen wie git@…: Einstellungen → Konten → SSH-Schlüssel.",
        ]),
        HelpGuide(id: "branch", title: "Etwas Neues ausprobieren (Branch)", symbol: "arrow.triangle.branch", steps: [
            "Zu „Branches“ wechseln und oben links auf „+“ tippen.",
            "Einen Namen eingeben, z. B. „neue-startseite“, und „Anlegen & auschecken“ wählen.",
            "Arbeiten und committen wie gewohnt.",
            "Fertig? Zurück zu „main“ wechseln, den neuen Branch lange drücken → „Mergen“.",
        ]),
        HelpGuide(id: "conflict", title: "Einen Konflikt lösen", symbol: "exclamationmark.triangle", steps: [
            "Unter „Änderungen“ erscheint der Abschnitt „Konflikte“. Tippe auf eine Datei.",
            "Für jede markierte Stelle „Unsere“, „Ihre“ oder „Beide“ wählen.",
            "„Speichern & als gelöst markieren“ tippen.",
            "Wenn alle Konflikte gelöst sind: committen – oder beim Rebase „Weiter“ tippen.",
        ]),
        HelpGuide(id: "cleanup", title: "Verlauf aufräumen", symbol: "list.bullet.indent", steps: [
            "Im „Verlauf“ den ältesten Commit lange drücken, den du ändern willst.",
            "„Ab hier interaktiv bearbeiten“ wählen.",
            "Pro Commit festlegen, was passieren soll, und bei Bedarf die Reihenfolge ziehen.",
            "„Ausführen“ tippen. Hat sich etwas falsch angefühlt? „Rebase rückgängig“ im Verlauf stellt alles wieder her.",
        ]),
        HelpGuide(id: "undo", title: "Einen Fehler rückgängig machen", symbol: "arrow.uturn.backward", steps: [
            "Noch nicht committet? Unter „Änderungen“ die Datei nach links wischen → „Verwerfen“.",
            "Schon committet? Im Verlauf den Commit lange drücken → „Revert“ und dann committen.",
            "Eine alte Version einer Datei? Datei öffnen → „…“ → „Zeitreise“ → Version wiederherstellen.",
            "Irgendetwas ist schiefgegangen? Verlauf → Uhr-Symbol → „Letzte Aktion rückgängig“.",
        ]),
        HelpGuide(id: "pullrequest", title: "Einen Pull Request erstellen und mergen", symbol: "arrow.triangle.pull", steps: [
            "Einen Branch anlegen, Änderungen committen.",
            "Im Repository unten „Team“ wählen → „Neuer Pull Request“.",
            "Zielbranch wählen, Titel eingeben – oder mit „✨ Text vorschlagen lassen“ von der KI schreiben lassen.",
            "„Erstellen“ tippen. Gitwerk pusht den Branch vorher automatisch.",
            "Wenn alle Prüfungen grün sind: Pull Request öffnen → „Mergen“.",
        ]),
        HelpGuide(id: "share", title: "Ohne Internet weitergeben", symbol: "airplayaudio", steps: [
            "Auf dem Empfänger-Gerät: Repositories → „+“ → „Von Gerät in der Nähe empfangen“.",
            "Auf deinem Gerät: Repository öffnen → „…“ → „Offline teilen“.",
            "Das andere Gerät in der Liste antippen. Dort „Annehmen“ tippen.",
            "Alternativ „Als Datei verpacken“ und per AirDrop senden.",
        ]),
        HelpGuide(id: "secure", title: "Maximale Sicherheit einrichten", symbol: "lock.shield", steps: [
            "Einstellungen → Konten → SSH-Schlüssel → „Secure Enclave (Face ID)“ erzeugen und beim Anbieter eintragen.",
            "Einstellungen → Sicherheit → „Commits signieren“ einschalten und denselben Schlüssel als Signaturschlüssel hinterlegen.",
            "„Push mit Face ID bestätigen“ einschalten.",
            "Der Geheimnis-Scanner ist bereits aktiv und warnt vor versehentlich eingecheckten Passwörtern.",
        ]),
    ]
}
