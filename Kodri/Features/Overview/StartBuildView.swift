import SwiftUI

/// Build von Hand starten: Workflow, Branch und Eingaben wählen.
struct StartBuildView: View {
    let client: ForgeClient
    let projectName: String
    let preferredBranch: String?
    let onStarted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var workflows: [WorkflowFile] = []
    @State private var branches: [String] = []
    @State private var workflowID = ""
    @State private var branch = ""
    @State private var values: [String: String] = [:]
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var error: String?

    private var workflow: WorkflowFile? { workflows.first { $0.id == workflowID } }
    private var hasPipeline: Bool { client.repo.kind.hasSinglePipeline }

    private var canStart: Bool {
        guard !branch.isEmpty, hasPipeline || workflow != nil else { return false }
        return workflow?.inputs.allSatisfy { !$0.isRequired || !(values[$0.name] ?? "").isEmpty } ?? true
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isLoading, hasPipeline || !workflows.isEmpty {
                    Section {
                        if workflows.count > 1 {
                            Picker("Workflow", selection: $workflowID) {
                                ForEach(workflows) { Text($0.name).tag($0.id) }
                            }
                        } else if let workflow {
                            LabeledContent("Workflow", value: workflow.name)
                        }
                        Picker("Branch", selection: $branch) {
                            ForEach(branches, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    if let workflow, !workflow.inputs.isEmpty {
                        Section("Eingaben") { ForEach(workflow.inputs) { field($0) } }
                    }
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").font(.note).foregroundStyle(Theme.deleted) }
                }
            }
            .overlay {
                if isLoading {
                    ProgressView()
                } else if !hasPipeline, workflows.isEmpty, error == nil {
                    ContentUnavailableView("Nichts zum Starten", systemImage: "play.slash",
                                           description: Text("Der Workflow braucht den Auslöser „workflow_dispatch“."))
                }
            }
            .navigationTitle("Build starten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isStarting { ProgressView() } else { Button("Starten") { Task { await start() } }.disabled(!canStart) }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isStarting)
        .task { await load() }
        .onChange(of: workflowID) { fillDefaults() }
    }

    @ViewBuilder
    private func field(_ input: WorkflowFile.Input) -> some View {
        let value = Binding(get: { values[input.name] ?? "" }, set: { values[input.name] = $0 })
        let title = input.description.isEmpty ? input.name : input.description
        switch input.type {
        case "boolean":
            Toggle(title, isOn: Binding(get: { value.wrappedValue == "true" }, set: { value.wrappedValue = $0 ? "true" : "false" }))
        case "choice":
            Picker(title, selection: value) {
                ForEach(input.options, id: \.self) { Text($0).tag($0) }
            }
        default:
            LabeledContent(title) {
                TextField(input.isRequired ? String(localized: "Nötig") : "Optional", text: value)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            async let names = client.branchNames()
            workflows = try await client.startableWorkflows()
            branches = try await names
            let fallback = try? await client.defaultBranch()
            branch = [preferredBranch, fallback].compactMap { $0 }.first { branches.contains($0) } ?? branches.first ?? ""
            workflowID = workflows.first?.id ?? ""
            fillDefaults()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func fillDefaults() {
        values = [:]
        for input in workflow?.inputs ?? [] {
            values[input.name] = input.defaultValue.isEmpty ? (input.type == "boolean" ? "false" : input.options.first ?? "") : input.defaultValue
        }
    }

    private func start() async {
        isStarting = true
        error = nil
        defer { isStarting = false }
        do {
            try await client.startBuild(workflow, branch: branch, inputs: values.filter { !$0.value.isEmpty })
            _ = await Notifier.requestAuthorization()
            // Der neue Lauf taucht erst nach ein paar Sekunden in der Liste auf.
            CIWatcher.watch(repo: client.repo, sha: branch, repositoryName: projectName, delay: 20)
            onStarted()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Dateien aus Releases und Builds laden, zum Beispiel eine App.
struct BuildFilesView: View {
    let client: ForgeClient
    @Environment(\.scenePhase) private var scenePhase
    @State private var files: [BuildFile] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        List {
            section("Releases", files.filter(\.isRelease))
            section(String(localized: "Aus Builds"), files.filter { !$0.isRelease })
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if files.isEmpty {
                ContentUnavailableView("Keine Dateien", systemImage: "shippingbox", description: error.map { Text($0) })
            }
        }
        .navigationTitle("Dateien")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) { if scenePhase == .active { await load() } }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [BuildFile]) -> some View {
        if !items.isEmpty {
            Section(title) { ForEach(items, id: \.self) { BuildFileRow(file: $0, client: client) { await load() } } }
        }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            files = try await client.buildFiles()
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

/// Antippen lädt, danach lässt sich die Datei sichern oder an eine andere App geben.
private struct BuildFileRow: View {
    let file: BuildFile
    let client: ForgeClient
    /// Holt die Liste neu, wenn es die Datei auf dem Server nicht mehr gibt.
    let onOutdated: () async -> Void
    @State private var progress: Double?
    @State private var location: URL?
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    private var detail: String {
        [file.origin.isEmpty ? nil : file.origin, file.size.map { Int64($0).formatted(.byteCount(style: .file)) }, file.date?.relativeDescription]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: FileIcon.systemImage(for: file.name, isDirectory: false)).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Text(error ?? detail).font(.rowDetail).foregroundStyle(error == nil ? Color.secondary : Theme.deleted).lineLimit(2)
                if let progress { ProgressView(value: progress) }
            }
            Spacer(minLength: 4)
            if let location {
                ShareLink(item: location) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless)
            } else if progress != nil {
                Button("Abbrechen", systemImage: "xmark") { task?.cancel() }.labelStyle(.iconOnly).buttonStyle(.borderless)
            } else {
                Button("Laden", systemImage: "arrow.down.circle", action: start).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        }
    }

    private func start() {
        error = nil
        progress = 0
        task = Task {
            defer { progress = nil }
            do {
                location = try await client.download(file) { value in Task { @MainActor in if progress != nil { progress = value } } }
            } catch is CancellationError {
            } catch let failure as URLError where failure.code == .cancelled {
            } catch let failure as ForgeError where failure.status == 404 {
                error = failure.localizedDescription
                await onOutdated()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
