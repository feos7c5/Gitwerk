import SwiftUI

extension EnvironmentValues {
    /// Schließt das Blatt, in dem die Hilfe steckt. Leer, wenn sie eine normale Seite ist.
    @Entry var closeHelp: (() -> Void)?
    /// Projekt, aus dem heraus die Hilfe geöffnet wurde.
    @Entry var helpProject: URL?
    /// Springt zu einer Stelle in der App.
    @Entry fileprivate var openHelpTarget: (HelpTarget) -> Void = { _ in }
}

/// Hilfe-Übersicht: Anleitungen und Begriffe, durchsuchbar.
struct HelpView: View {
    @State private var query = ""
    @AppStorage(HelpProgress.key) private var progress = ""

    private func matches(_ texts: String...) -> Bool {
        // Jedes Wort muss irgendwo vorkommen, die Reihenfolge ist egal.
        query.split(separator: " ").allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }

    private var topics: [HelpTopic] {
        query.isEmpty ? HelpTopic.allCases : HelpTopic.allCases.filter { matches($0.title, $0.short, $0.searchWords) }
    }

    private var guides: [HelpGuide] {
        query.isEmpty ? HelpGuide.all : HelpGuide.all.filter { matches($0.title, $0.searchWords, $0.steps.map(\.text).joined(separator: " ")) }
    }

    var body: some View {
        List {
            if query.isEmpty { introSection }
            if !guides.isEmpty {
                Section("Anleitungen") { ForEach(guides) { GuideRow(guide: $0, progress: progress) } }
            }
            if !topics.isEmpty {
                Section("Begriffe") {
                    ForEach(topics) { topic in
                        NavigationLink { HelpTopicView(topic: topic) } label: { Label(topic.title, systemImage: topic.symbol) }
                    }
                }
            }
        }
        .overlay { if guides.isEmpty && topics.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Begriff oder Frage")
        .navigationTitle("Hilfe")
        .helpNavigation()
    }

    private var introSection: some View {
        Section("Git in 30 Sekunden") {
            HelpText("Du änderst Dateien in deinem Projekt.")
            HelpText("Mit einem Commit legst du einen Speicherpunkt an.")
            HelpText("Mit Push lädst du ihn hoch, mit Pull holst du die Arbeit der anderen.")
        }
    }
}

private struct GuideRow: View {
    let guide: HelpGuide
    let progress: String

    var body: some View {
        let done = HelpProgress(progress).count(in: guide, facts: HelpCheck.current)
        NavigationLink {
            HelpGuideView(guide: guide)
        } label: {
            LabeledContent {
                if done == guide.steps.count {
                    Image(systemName: "checkmark").accessibilityLabel("Erledigt")
                } else if done > 0 {
                    Text("\(done)/\(guide.steps.count)").monospacedDigit()
                }
            } label: {
                Label(guide.title, systemImage: guide.symbol)
            }
        }
    }
}

// MARK: - Anleitung

/// Eine Anleitung: Schritte abhaken und direkt an die richtige Stelle springen.
struct HelpGuideView: View {
    let guide: HelpGuide
    @AppStorage(HelpProgress.key) private var stored = ""

    var body: some View {
        let progress = HelpProgress(stored)
        let known = HelpCheck.current
        let next = guide.steps.indices.first { !progress.isDone($0, in: guide, facts: known) }
        List {
            Section {
                ForEach(guide.steps.indices, id: \.self) { index in
                    stepRow(index, isDone: progress.isDone(index, in: guide, facts: known), isNext: index == next)
                }
            }
            if progress.hasEntries(guide) {
                Section { Button("Von vorn beginnen", systemImage: "arrow.counterclockwise") { stored = progress.cleared(guide).text } }
            }
            if !guide.related.isEmpty {
                Section("Passt dazu") {
                    ForEach(guide.related.compactMap(HelpGuide.guide)) { GuideRow(guide: $0, progress: stored) }
                }
            }
        }
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
        .helpNavigation()
    }

    private func stepRow(_ index: Int, isDone: Bool, isNext: Bool) -> some View {
        let step = guide.steps[index]
        let isAutomatic = step.check.map(HelpCheck.current.contains) ?? false
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                stored = HelpProgress(stored).toggled(index, in: guide).text
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "\(index + 1).circle")
                    .font(.title3)
                    .foregroundStyle(isDone ? Theme.added : isNext ? Color.primary : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(isAutomatic)
            .accessibilityLabel(isDone ? String(localized: "Schritt \(index + 1), erledigt") : String(localized: "Schritt \(index + 1)"))
            VStack(alignment: .leading, spacing: 10) {
                HelpText(step.text)
                    .foregroundStyle(isDone ? Color.secondary : Color.primary)
                if let target = step.target { HelpTargetButton(target: target) }
            }
        }
    }
}

// MARK: - Begriff

struct HelpTopicView: View {
    let topic: HelpTopic

    var body: some View {
        List {
            Section {
                HelpText(topic.short, excluding: topic)
                HelpText(topic.details, excluding: topic)
                    .foregroundStyle(.secondary)
                if let target = topic.target { HelpTargetButton(target: target) }
            }
            Section("Passt dazu") {
                ForEach(topic.related) { other in
                    NavigationLink { HelpTopicView(topic: other) } label: { Label(other.title, systemImage: other.symbol) }
                }
            }
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .helpNavigation()
    }
}

/// Text, in dem bekannte Begriffe unterstrichen sind und zu ihrer Erklärung führen.
struct HelpText: View {
    let text: String
    var excluded: HelpTopic?

    init(_ text: LocalizedStringResource) { self.text = String(localized: text) }

    @_disfavoredOverload
    init(_ text: String, excluding topic: HelpTopic? = nil) {
        self.text = text
        excluded = topic
    }

    var body: some View { Text(HelpLinks.linked(text, excluding: excluded)) }
}

// MARK: - Springen

private struct HelpTargetButton: View {
    let target: HelpTarget
    @Environment(\.openHelpTarget) private var open

    var body: some View {
        Button { open(target) } label: { Text("Öffnen").font(.note) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
    }
}

/// Kurze Rückfrage, in welchem Projekt es weitergehen soll.
private struct ProjectChooser: View {
    let onSelect: (URL) -> Void
    @Environment(\.repositoryStore) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.repositories) { project in
                Button(project.name) {
                    dismiss()
                    onSelect(project.url)
                }
            }
            .navigationTitle("Projekt wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", role: .cancel) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Links zu Begriffen und Sprünge in die App. Einstellungen öffnen sich gleich in der Hilfe,
/// für alles andere geht es ins Projekt.
private struct HelpNavigation: ViewModifier {
    @Environment(\.repositoryStore) private var store
    @Environment(\.closeHelp) private var close
    @Environment(\.helpProject) private var project
    @State private var linked: HelpTopic?
    @State private var page: Page?
    @State private var sheet: SheetKind?
    /// Wartet auf die Wahl eines Projekts.
    @State private var pending: HelpTarget?

    private enum Page: Hashable { case accounts, sshKeys, security, notifications }

    private enum SheetKind: String, Identifiable {
        case clone, create, receive, chooseProject
        var id: String { rawValue }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.openHelpTarget, open)
            .environment(\.openURL, OpenURLAction { url in
                guard let topic = HelpLinks.topic(for: url) else { return .systemAction }
                linked = topic
                return .handled
            })
            .navigationDestination(item: $linked) { HelpTopicView(topic: $0) }
            .navigationDestination(item: $page) { page in
                switch page {
                case .accounts: AccountsView()
                case .sshKeys: SSHKeysView()
                case .security: SecuritySettingsView()
                case .notifications: NotificationSettingsView()
                }
            }
            .sheet(item: $sheet) { kind in
                switch kind {
                case .clone: CloneRepositoryView { finish($0) }
                case .create: NewRepositoryView { finish($0) }
                case .receive: ReceiveNearbyView()
                case .chooseProject: ProjectChooser { url in if let pending { show(pending, in: url) } }
                }
            }
    }

    private func open(_ target: HelpTarget) {
        switch target {
        case .accounts: page = .accounts
        case .sshKeys: page = .sshKeys
        case .security: page = .security
        case .notifications: page = .notifications
        case .clone: sheet = .clone
        case .newProject: sheet = .create
        case .receive: sheet = .receive
        case .project, .commit, .syncTargets, .share:
            if let project {
                show(target, in: project)
            } else if store.repositories.isEmpty {
                sheet = .clone
            } else if store.repositories.count == 1 {
                show(target, in: store.repositories[0].url)
            } else {
                pending = target
                sheet = .chooseProject
            }
        }
    }

    private func show(_ target: HelpTarget, in url: URL) {
        guard let section = target.section else { return }
        let action: RepositoryStore.ProjectAction? = switch target {
        case .commit: .commit
        case .syncTargets: .syncTargets
        case .share: .share
        default: nil
        }
        close?()
        store.pendingSection = .init(url: url, section: section, action: action)
        store.pendingOpen = url
    }

    private func finish(_ url: URL) {
        close?()
        store.pendingOpen = url
    }
}

private extension View {
    func helpNavigation() -> some View { modifier(HelpNavigation()) }
}

/// Hilfe als Blatt von unten, mit „Fertig“.
struct HelpSheet<Content: View>: View {
    var project: URL?
    var isLarge = false
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fertig", role: .close) { dismiss() } }
                }
        }
        .environment(\.closeHelp, { dismiss() })
        .environment(\.helpProject, project)
        .presentationDetents(isLarge ? [.large] : [.medium, .large])
    }
}

/// Kleiner „?“-Knopf, der das passende Thema gleich an Ort und Stelle öffnet.
struct HelpButton: View {
    let topic: HelpTopic
    /// Statt des Begriffs eine Anleitung zeigen.
    var guide: String?
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "questionmark.circle")
                .accessibilityLabel("Was bedeutet \(topic.title)?")
        }
        // Steht auch in Listenzeilen – nur der Knopf selbst soll reagieren, nicht die ganze Zeile.
        .buttonStyle(.borderless)
        .sheet(isPresented: $isPresented) {
            HelpSheet {
                if let guide = guide.flatMap(HelpGuide.guide) { HelpGuideView(guide: guide) } else { HelpTopicView(topic: topic) }
            }
        }
    }
}
