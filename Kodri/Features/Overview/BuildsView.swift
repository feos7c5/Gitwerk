import SwiftUI

/// Alle Prüfungen eines Projekts. Antippen zeigt das Protokoll, fehlgeschlagene lassen sich neu starten.
struct BuildsView: View {
    let repositoryURL: URL
    @Environment(\.repositoryStore) private var store
    @State private var showStart = false
    @State private var notice: Banner?

    private var feed: ProjectFeed { .shared }
    private var repository: RepositorySummary? { store.repositories.first { $0.url == repositoryURL } }
    private var client: ForgeClient? {
        repository?.remoteURL.flatMap { ForgeRepo.parse(remoteURL: $0) }.map { ForgeClient(repo: $0) }
    }

    var body: some View {
        List {
            if let client, client.isAuthenticated {
                Section {
                    Button("Build starten", systemImage: "play.circle") { showStart = true }
                    NavigationLink {
                        BuildFilesView(client: client)
                    } label: {
                        Label("Dateien laden", systemImage: "arrow.down.circle")
                    }
                }
            }
            if let repository, let client, let status = feed.entry(for: repository)?.builds {
                Section(status.branch ?? "") {
                    CIOverviewRow(status: status)
                }
                let failed = status.checks.filter { $0.status == .failure }
                if !failed.isEmpty {
                    Section("Fehlgeschlagen") { rows(failed, client) }
                }
                let others = status.checks.filter { $0.status != .failure }
                if !others.isEmpty {
                    Section(failed.isEmpty ? String(localized: "Prüfungen") : String(localized: "Weitere")) { rows(others, client) }
                }
            }
        }
        .navigationTitle(repository?.name ?? "Builds")
        .navigationBarTitleDisplayMode(.inline)
        .banner($notice)
        .sheet(isPresented: $showStart) {
            if let client {
                StartBuildView(client: client, projectName: repository?.name ?? client.repo.name, preferredBranch: repository?.head.branchName) {
                    notice = Banner(message: String(localized: "Build gestartet"), isError: false)
                    Task {
                        try? await Task.sleep(for: .seconds(8))
                        await reload()
                    }
                }
            }
        }
        .refreshable { await reload() }
        .onReturnToApp { await reload() }
        .task {
            await reload()
            while !Task.isCancelled, let repository, feed.entry(for: repository)?.buildState?.isFinished == false {
                try? await Task.sleep(for: .seconds(10))
                await reload()
            }
        }
    }

    private func rows(_ checks: [ForgeCheck], _ client: ForgeClient) -> some View {
        ForEach(checks) { check in
            CheckLink(check: check, client: client)
        }
    }

    private func reload() async {
        if let repository { await feed.refreshBuilds([repository]) }
    }
}

/// Zeile einer Prüfung: mit Protokoll, wenn der Dienst eins anbietet, sonst nur der Link ins Web.
struct CheckLink: View {
    let check: ForgeCheck
    let client: ForgeClient

    var body: some View {
        if let job = client.jobID(check), client.isAuthenticated {
            NavigationLink {
                BuildLogView(check: check, job: job, client: client)
            } label: {
                CheckRow(check: check, showsLink: false)
            }
        } else {
            CheckRow(check: check)
        }
    }
}

/// Protokoll eines Builds. Springt bei einem Fehler gleich zur ersten Fehlerzeile.
struct BuildLogView: View {
    let check: ForgeCheck
    let job: String
    let client: ForgeClient

    @State private var lines: [LogLine] = []
    @State private var error: String?
    @State private var isLoading = true
    @State private var onlyErrors = false
    @State private var notice: Banner?

    struct LogLine: Identifiable {
        let id: Int
        let text: String
        let isError: Bool
    }

    private var visible: [LogLine] { onlyErrors ? lines.filter(\.isError) : lines }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(visible) { line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(line.id + 1)").foregroundStyle(.tertiary).frame(minWidth: 40, alignment: .trailing)
                            Text(line.text)
                                .foregroundStyle(line.isError ? Theme.deleted : Color.primary)
                                .fixedSize()
                        }
                        .font(.code)
                        .padding(.trailing, 12)
                        .background(line.isError ? Theme.deleted.opacity(0.1) : .clear)
                        .id(line.id)
                    }
                }
                .textSelection(.enabled)
                .padding(.vertical, 8)
                .frame(minWidth: contentWidth, alignment: .leading)
            }
            .onChange(of: lines.count) {
                if let first = lines.first(where: \.isError) { proxy.scrollTo(first.id, anchor: .topLeading) }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if let error {
                ContentUnavailableView("Kein Protokoll", systemImage: "doc.text", description: Text(error))
            } else if visible.isEmpty {
                ContentUnavailableView(onlyErrors ? String(localized: "Keine Fehlerzeilen") : String(localized: "Protokoll ist leer"), systemImage: "doc.text")
            }
        }
        .navigationTitle(check.name)
        .navigationBarTitleDisplayMode(.inline)
        .banner($notice)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Mehr", systemImage: "ellipsis") {
                    Toggle("Nur Fehler", systemImage: "exclamationmark.triangle", isOn: $onlyErrors)
                    Button("Neu starten", systemImage: "arrow.clockwise") { Task { await rerun() } }
                        .disabled(!check.status.isFinished)
                    ShareLink(String(localized: "Teilen"), item: lines.map(\.text).joined(separator: "\n"))
                    if let url = check.url { Link(destination: url) { Label("Im Browser", systemImage: "safari") } }
                }
            }
        }
        .task { await load() }
    }

    /// Die Liste lädt faul und kennt ihre Breite sonst nicht – lange Zeilen wären abgeschnitten.
    private var contentWidth: CGFloat {
        let font = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        let character = ("0" as NSString).size(withAttributes: [.font: font]).width
        return CGFloat(visible.reduce(0) { max($0, $1.text.count) }) * character + 80
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let text = try await client.log(job: job)
            lines = await Task.detached { Self.parse(text) }.value
            error = nil
        } catch {
            self.error = check.status.isFinished ? error.localizedDescription : String(localized: "Der Build läuft noch. Das Protokoll gibt es, sobald er fertig ist.")
        }
    }

    private func rerun() async {
        do {
            try await client.rerun(job: job)
            notice = Banner(message: String(localized: "Build neu gestartet."), isError: false)
        } catch {
            notice = Banner(message: error.localizedDescription, isError: true)
        }
    }

    /// Entfernt Farbcodes und Zeitstempel. Sehr lange Protokolle werden vorn gekürzt.
    nonisolated private static func parse(_ text: String) -> [LogLine] {
        let clean = text
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^\\d{4}-\\d{2}-\\d{2}T[0-9:.]+Z ", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
        let all = clean.components(separatedBy: "\n")
        let failure = try? NSRegularExpression(pattern: "##\\[error\\]|\\berror(:| [A-Z]{2}\\d|\\[)|\\bfatal:|\\bFAILED\\b|^ERROR", options: [])
        return all.enumerated().suffix(5000).map { index, raw in
            let line = String(raw.prefix(1000))
            let isError = failure?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            return LogLine(id: index, text: line.replacingOccurrences(of: "##[error]", with: ""), isError: isError)
        }
    }
}
