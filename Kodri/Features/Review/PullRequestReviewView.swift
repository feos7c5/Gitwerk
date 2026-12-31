import SwiftUI

/// Code-Review: alle Dateien untereinander, Zeile antippen zum Kommentieren, am Ende gesammelt abschicken.
struct PullRequestReviewView: View {
    @State private var session: ReviewSession
    /// Datei, die beim Öffnen sichtbar sein soll.
    let focus: String?

    @State private var collapsed: Set<String> = []
    @State private var didFocus = false
    @State private var target: String?
    @State private var showFiles = false
    @State private var showSubmit = false
    @State private var composing: Composition?

    /// Was der Kommentar-Editor gerade bearbeitet.
    struct Composition: Identifiable {
        enum Mode {
            case new(ReviewAnchor), edit(ReviewDraft), reply(ReviewThread)
        }
        let id = UUID()
        let mode: Mode
        let line: DiffLine?
        let fileName: String
    }

    init(client: ForgeClient, pull: ForgePullRequest, focus: String? = nil) {
        _session = State(initialValue: ReviewSession(client: client, pull: pull))
        self.focus = focus
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                if proxy.size.width >= 900 {
                    ReviewFileList(session: session) { target = $0 }
                        .frame(width: 290)
                    Divider()
                }
                diffs(width: proxy.size.width >= 900 ? proxy.size.width - 291 : proxy.size.width)
            }
            .toolbar { toolbar(showsFileButton: proxy.size.width < 900) }
        }
        .navigationTitle(progress)
        .navigationBarTitleDisplayMode(.inline)
        .banner(Binding(get: { session.notice }, set: { session.notice = $0 }))
        .overlay { overlay }
        .task { await session.load() }
        .sheet(isPresented: $showFiles) {
            NavigationStack {
                ReviewFileList(session: session) { path in
                    showFiles = false
                    target = path
                }
                .navigationTitle("Dateien")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSubmit) {
            SubmitReviewView(session: session) { session.notice = Banner(message: String(localized: "Review abgeschickt"), isError: false) }
        }
        .sheet(item: $composing) { composition in
            ReviewComposer(session: session, composition: composition)
        }
    }

    private var progress: String {
        session.files.isEmpty ? "Review" : String(localized: "\(session.viewedCount) von \(session.files.count) angesehen")
    }

    @ToolbarContentBuilder
    private func toolbar(showsFileButton: Bool) -> some ToolbarContent {
        if showsFileButton {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Dateien", systemImage: "list.bullet.indent") { showFiles = true }
                    .disabled(session.files.isEmpty)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Review abschicken", systemImage: "paperplane") { showSubmit = true }
                .badge(session.drafts.count)
                .disabled(session.files.isEmpty || !session.client.isAuthenticated)
        }
    }

    @ViewBuilder
    private var overlay: some View {
        if session.isLoading {
            ProgressView()
        } else if let error = session.error, session.files.isEmpty {
            ContentUnavailableView("Nicht geladen", systemImage: "wifi.exclamationmark", description: Text(error))
        } else if session.files.isEmpty {
            ContentUnavailableView("Keine Änderungen", systemImage: "equal.circle")
        }
    }

    private func diffs(width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(session.files) { file in
                        Section {
                            if !isCollapsed(file) {
                                ReviewFileBody(file: file, session: session, width: width) { composing = $0 }
                            }
                        } header: {
                            header(file)
                        }
                        .id(file.newPath)
                    }
                }
                .padding(.bottom, 40)
            }
            .refreshable { await session.load() }
            .onChange(of: target) { _, path in
                guard let path else { return }
                collapsed.remove(path)
                withAnimation { proxy.scrollTo(path, anchor: .top) }
                target = nil
            }
            .onChange(of: session.files.isEmpty) { _, isEmpty in
                guard !isEmpty, !didFocus else { return }
                didFocus = true
                // Schon angesehene Dateien eingeklappt zeigen, außer der gewählten.
                collapsed = Set(session.files.filter { session.isViewed($0) && $0.newPath != focus }.map(\.newPath))
                if let focus { Task { proxy.scrollTo(focus, anchor: .top) } }
            }
        }
    }

    private func isCollapsed(_ file: FileDiff) -> Bool { collapsed.contains(file.newPath) }

    private func header(_ file: FileDiff) -> some View {
        let isViewed = session.isViewed(file)
        let name = (file.newPath as NSString).lastPathComponent
        let folder = (file.newPath as NSString).deletingLastPathComponent
        return HStack(spacing: 10) {
            Button {
                if isCollapsed(file) { collapsed.remove(file.newPath) } else { collapsed.insert(file.newPath) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isCollapsed(file) ? 0 : 90))
                        .foregroundStyle(.secondary)
                    StatusBadge(kind: file.kind)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        if !folder.isEmpty {
                            Text(folder).font(.rowMeta).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        }
                    }
                    Spacer(minLength: 4)
                    DiffCount(file: file)
                }
                .contentShape(.rect)
            }
            Button {
                session.setViewed(file, !isViewed)
                withAnimation {
                    if isViewed { collapsed.remove(file.newPath) } else { collapsed.insert(file.newPath) }
                }
            } label: {
                Image(systemName: isViewed ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isViewed ? Theme.added : Color.secondary)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Angesehen")
            .accessibilityAddTraits(isViewed ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Dateiliste mit Fortschritt; Antippen springt zur Datei.
private struct ReviewFileList: View {
    let session: ReviewSession
    let onSelect: (String) -> Void

    var body: some View {
        List(session.files) { file in
            Button { onSelect(file.newPath) } label: {
                HStack(spacing: 10) {
                    Image(systemName: session.isViewed(file) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(session.isViewed(file) ? Theme.added : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((file.newPath as NSString).lastPathComponent).lineLimit(1)
                        Text((file.newPath as NSString).deletingLastPathComponent)
                            .font(.rowMeta).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    Spacer(minLength: 4)
                    if hasConversation(file) {
                        Image(systemName: "bubble.left.fill").font(.rowDetail).foregroundStyle(.secondary)
                    }
                    DiffCount(file: file)
                }
            }
        }
        .listStyle(.plain)
    }

    private func hasConversation(_ file: FileDiff) -> Bool {
        session.threads.contains { $0.path == file.newPath } || session.drafts.contains { $0.anchor.path == file.newPath }
    }
}
